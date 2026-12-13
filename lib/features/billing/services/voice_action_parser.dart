import '../../../core/services/voice_trace.dart';
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../shared/models/item.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/cart_item.dart';

// ── VoiceAction sealed hierarchy ──────────────────────────────────────────────

sealed class VoiceAction {
  const VoiceAction();
}

final class SetQuantityAction extends VoiceAction {
  final int itemId;
  final String itemName;
  final int quantity;
  final bool inventoryWarning;
  const SetQuantityAction({
    required this.itemId,
    required this.itemName,
    required this.quantity,
    this.inventoryWarning = false,
  });
}

final class IncreaseQuantityAction extends VoiceAction {
  final int itemId;
  final String itemName;
  final int delta;
  const IncreaseQuantityAction({
    required this.itemId,
    required this.itemName,
    required this.delta,
  });
}

final class DecreaseQuantityAction extends VoiceAction {
  final int itemId;
  final String itemName;
  final int delta;
  const DecreaseQuantityAction({
    required this.itemId,
    required this.itemName,
    required this.delta,
  });
}

final class RemoveItemAction extends VoiceAction {
  final int itemId;
  final String itemName;
  const RemoveItemAction({required this.itemId, required this.itemName});
}

final class ClearCartAction extends VoiceAction {
  const ClearCartAction();
}

final class UpdatePriceAction extends VoiceAction {
  final int itemId;
  final String itemName;
  final double price;
  const UpdatePriceAction({
    required this.itemId,
    required this.itemName,
    required this.price,
  });
}

final class DiscountAction extends VoiceAction {
  final String discountType; // 'percent' | 'flat'
  final double value;
  const DiscountAction({required this.discountType, required this.value});
}

final class TaxAction extends VoiceAction {
  final String taxType; // 'percent' | 'flat'
  final double value;
  const TaxAction({required this.taxType, required this.value});
}

final class PaymentModeAction extends VoiceAction {
  final String mode; // 'cash' | 'upi' | 'card' | 'credit'
  const PaymentModeAction({required this.mode});
}

final class SelectCustomerAction extends VoiceAction {
  final int customerId;
  final String customerName;
  const SelectCustomerAction({
    required this.customerId,
    required this.customerName,
  });
}

final class CustomerNotFoundAction extends VoiceAction {
  final String name;
  final String? phone;
  const CustomerNotFoundAction({required this.name, this.phone});
}

final class UnknownItemAction extends VoiceAction {
  final String rawName;
  const UnknownItemAction({required this.rawName});
}

final class UnknownAction extends VoiceAction {
  final String message;
  const UnknownAction({required this.message});
}

// ── BillingContext ─────────────────────────────────────────────────────────────

class BillingContext {
  final List<Item> items;
  final List<Customer> customers;
  final List<CartItem> cartItems;
  final String paymentMode;
  final String discountType;
  final double discountValue;
  final String taxType;
  final double taxValue;
  final String? customerName;

  const BillingContext({
    required this.items,
    required this.customers,
    required this.cartItems,
    required this.paymentMode,
    required this.discountType,
    required this.discountValue,
    this.taxType = 'none',
    this.taxValue = 0,
    this.customerName,
  });
}

// ── VoiceParseResult ───────────────────────────────────────────────────────────

class VoiceParseResult {
  final List<VoiceAction> actions;
  final String? failureReason;

  final bool requiresConfirmation;
  const VoiceParseResult({
    required this.actions, this.failureReason, this.requiresConfirmation = false,
  });

  bool get succeeded => failureReason == null && actions.isNotEmpty;
}

// ── VoiceActionParser ──────────────────────────────────────────────────────────

class VoiceActionParser {

  final String _backendBaseUrl;
  final String _shopToken;
  final http.Client _client;

  /// [backendBaseUrl] is `BACKEND_API_BASE_URL` and [shopToken] is the cached
  /// shop backend token — the LLM call is proxied through our own backend so
  /// the provider API key never ships inside the app.
  VoiceActionParser(this._backendBaseUrl, this._shopToken, {http.Client? client})
      : _client = client ?? http.Client();

  /// A response that doesn't start with `{`/`[` never came from our Express
  /// app — every one of our routes, success or error, answers JSON. Seeing
  /// `<!DOCTYPE html>...` means something in front of the app answered
  /// instead: most likely Render's own gateway serving its default error/
  /// "deploying" page while the origin is unreachable or still starting.
  /// Just as retry-worthy as an explicit 5xx.
  bool _looksLikeJson(String body) {
    final t = body.trimLeft();
    return t.startsWith('{') || t.startsWith('[');
  }

  /// The backend (Render free tier) and its database (Neon free tier) both
  /// idle-sleep after a few minutes and can take up to ~50s to fully wake.
  /// The very first request after a lull can come back as a transient 5xx
  /// (or a non-JSON gateway page — see [_looksLikeJson]) while the service
  /// is still spinning up, even though it's healthy moments later. Poll the
  /// cheap `/health` route until it answers real JSON (or we give up)
  /// rather than guessing a fixed retry delay, then retry the real
  /// (expensive, Groq-backed) call once.
  Future<void> _waitForBackendHealth() async {
    final deadline = DateTime.now().add(const Duration(seconds: 50));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final r = await _client
            .get(Uri.parse('$_backendBaseUrl/health'))
            .timeout(const Duration(seconds: 5));
        if (r.statusCode == 200 && _looksLikeJson(r.body)) return;
      } catch (_) {
        // still asleep/waking — keep polling until the deadline
      }
      await Future.delayed(const Duration(seconds: 3));
    }
  }

  Future<http.Response> _postWithRetry(String endpoint, String prompt, VoiceTrace? trace) async {
    Future<http.Response> attempt() => _client
        .post(
          Uri.parse(endpoint),
          headers: {
            'Authorization': 'Bearer $_shopToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'prompt': prompt}),
        )
        .timeout(const Duration(seconds: 25));

    trace?.event('http_post');
    var sw = Stopwatch()..start();
    var response = await attempt();
    trace?.event('http_response status=${response.statusCode} elapsed_ms=${sw.elapsedMilliseconds}');

    if (response.statusCode >= 500 || !_looksLikeJson(response.body)) {
      trace?.event('http_transport_retry status=${response.statusCode}');
      await _waitForBackendHealth();
      sw = Stopwatch()..start();
      response = await attempt();
      trace?.event('http_retry_response status=${response.statusCode} elapsed_ms=${sw.elapsedMilliseconds}');
    }

    return response;
  }

  Future<VoiceParseResult> parse(
    String transcript,
    BillingContext context, {
    VoiceTrace? trace,
  }) async {

    if (transcript.trim().isEmpty) {
      return const VoiceParseResult(
        actions: [],
        failureReason: '[empty-transcript] STT returned no text.',
      );
    }
    if (context.items.isEmpty) {
      return const VoiceParseResult(
        actions: [],
        failureReason: '[empty-catalog] No items in catalog — add items first.',
      );
    }

    final prompt = _buildPrompt(transcript, context);

    final endpoint = '$_backendBaseUrl/api/shop/voice/parse';
    String rawText;
    try {
      final response = await _postWithRetry(endpoint, prompt, trace);

      if (response.statusCode != 200) {
        String hint = '';
        if (response.statusCode == 401) hint = 'Shop not linked to backend yet.';
        if (response.statusCode == 429) hint = 'Rate limit exceeded.';
        if (response.statusCode == 504) hint = 'Voice AI timed out.';
        return VoiceParseResult(
          actions: [],
          failureReason: '[http-${response.statusCode}] $hint ${response.body}',
        );
      }

      final envelope = jsonDecode(response.body) as Map<String, dynamic>;
      rawText = (envelope['data']?['text'] as String?)?.trim() ?? '';
    } on TimeoutException {
      return const VoiceParseResult(
        actions: [],
        failureReason: '[voice-timeout] Voice AI did not respond within 25 seconds.',
      );
    } catch (e) {
      return VoiceParseResult(
        actions: [],
        failureReason: '[voice-api] ${e.runtimeType}: $e',
      );
    }

    if (rawText.isEmpty) {
      return const VoiceParseResult(
        actions: [],
        failureReason: '[groq-empty] Groq returned an empty response.',
      );
    }

    // Strip markdown fences
    var text = rawText;
    if (text.startsWith('```')) {
      text = text
          .replaceAll(RegExp(r'^```\w*\n?'), '')
          .replaceAll(RegExp(r'\n?```$'), '')
          .trim();
    }

    List<dynamic> jsonList;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! List) {
        return VoiceParseResult(
          actions: [],
          failureReason:
              '[json-not-array] AI returned ${decoded.runtimeType} instead of a JSON array.',
        );
      }
      jsonList = decoded;
    } catch (e) {
      return VoiceParseResult(
        actions: [],
        failureReason: '[json-parse] AI returned invalid JSON: $e',
      );
    }

    if (jsonList.isEmpty) {
      return const VoiceParseResult(
        actions: [],
        failureReason: '[no-actions] AI returned no actions.',
      );
    }

    final actions = <VoiceAction>[];
    var requiresConfirmation = false;
    for (final value in jsonList) {
      if (value is! Map<String, dynamic>) {
        requiresConfirmation = true;
        continue;
      }
      final action = _parseAction(value, context);
      if (action == null) {
        requiresConfirmation = true;
        continue;
      }
      actions.add(action);
      if (!_isCertainProductAction(action, value, context)) {
        requiresConfirmation = true;
      }
    }


    if (actions.isEmpty) {
      return const VoiceParseResult(
        actions: [],
        failureReason: '[no-valid-actions] No valid actions could be parsed.',
      );
    }

    return VoiceParseResult(actions: actions, requiresConfirmation: requiresConfirmation);
  }

  VoiceAction? _parseAction(Map<String, dynamic> item, BillingContext ctx) {
    final type = item['action']?.toString() ?? '';

    switch (type) {
      case 'set_quantity':
      case 'increase_quantity':
      case 'decrease_quantity':
      case 'remove_item':
        final itemName = item['item']?.toString() ?? '';
        final matchedItem = _findItem(itemName, ctx.items);
        if (matchedItem == null) {
          return UnknownItemAction(rawName: itemName);
        }
        if (type == 'remove_item') {
          return RemoveItemAction(itemId: matchedItem.id!, itemName: matchedItem.name);
        }
        final rawQuantity = item['quantity'] ?? item['delta'];
        if (rawQuantity is double && !rawQuantity.isFinite) return null;
        final qty = _parseInt(rawQuantity);
        if (type == 'set_quantity') {
          final hasWarning =
              matchedItem.stockQuantity > 0 && qty > matchedItem.stockQuantity;
          return SetQuantityAction(
            itemId: matchedItem.id!,
            itemName: matchedItem.name,
            quantity: qty.clamp(1, 9999),
            inventoryWarning: hasWarning,
          );
        }
        if (type == 'increase_quantity') {
          return IncreaseQuantityAction(
            itemId: matchedItem.id!,
            itemName: matchedItem.name,
            delta: qty.clamp(1, 9999),
          );
        }
        // decrease_quantity
        return DecreaseQuantityAction(
          itemId: matchedItem.id!,
          itemName: matchedItem.name,
          delta: qty.clamp(1, 9999),
        );

      case 'clear_cart':
        return const ClearCartAction();

      case 'update_price':
        final itemName = item['item']?.toString() ?? '';
        final matchedItem = _findItem(itemName, ctx.items);
        if (matchedItem == null) return UnknownItemAction(rawName: itemName);
        final price = _parseDouble(item['price']);
        if (!price.isFinite || price <= 0) return null;
        return UpdatePriceAction(
          itemId: matchedItem.id!,
          itemName: matchedItem.name,
          price: price,
        );

      case 'discount':
        final discountType = item['discount_type']?.toString() ?? 'percent';
        final value = _parseDouble(item['value']);
        return DiscountAction(
          discountType: discountType == 'flat' ? 'flat' : 'percent',
          value: value,
        );

      case 'tax':
        final taxType = item['tax_type']?.toString() ?? 'percent';
        final taxValue = _parseDouble(item['value']);
        return TaxAction(
          taxType: taxType == 'flat' ? 'flat' : 'percent',
          value: taxValue,
        );

      case 'payment_mode':
        final mode = _normalizePaymentMode(item['mode']?.toString() ?? '');
        return PaymentModeAction(mode: mode);

      case 'select_customer':
      case 'customer_not_found':
        final nameOrPhone = item['name']?.toString() ?? '';
        final phone = item['phone']?.toString() ?? '';
        if (type == 'select_customer') {
          Customer? customer;
          if (phone.isNotEmpty) {
            customer = ctx.customers
                .where((c) => c.phone == phone)
                .firstOrNull;
          }
          customer ??= _findCustomer(nameOrPhone, ctx.customers);
          if (customer != null) {
            return SelectCustomerAction(
              customerId: customer.id!,
              customerName: customer.name,
            );
          }
        }
        return CustomerNotFoundAction(
          name: nameOrPhone.isNotEmpty ? nameOrPhone : phone,
          phone: phone.isNotEmpty ? phone : null,
        );

      case 'unknown_item':
        return UnknownItemAction(
            rawName: item['item']?.toString() ?? '');

      default:
        return UnknownAction(
          message: item['message']?.toString() ?? 'Unknown: $type',
        );
    }
  }

  String _buildPrompt(String transcript, BillingContext ctx) {
    final itemCatalog = ctx.items.map((p) {
      final aliases = p.aliases.isNotEmpty ? p.aliases.join(', ') : '-';
      final stock =
          p.stockQuantity > 0 ? 'stock=${p.stockQuantity}' : 'stock=unlimited';
      return '  id=${p.id} name="${p.name}" aliases="$aliases" price=${p.sellingPrice} $stock';
    }).join('\n');

    final cartStr = ctx.cartItems.isEmpty
        ? '  (empty)'
        : ctx.cartItems
            .map((c) =>
                '  id=${c.item.id} name="${c.item.name}" qty=${c.quantity} price=${c.effectivePrice}')
            .join('\n');

    final customerStr = ctx.customers.isEmpty
        ? '  (none)'
        : ctx.customers
            .map((c) =>
                '  id=${c.id} name="${c.name}" phone="${c.phone ?? ""}"')
            .join('\n');

    return '''You are a smart billing assistant for an Indian kirana/retail store. Convert the shopkeeper's spoken command into a JSON array of billing actions.

SPOKEN COMMAND: "$transcript"

CURRENT CART:
$cartStr

PAYMENT MODE: ${ctx.paymentMode}
DISCOUNT: ${ctx.discountType == 'none' ? 'none' : '${ctx.discountValue} ${ctx.discountType}'}
TAX OVERRIDE: ${ctx.taxType == 'none' ? 'none (uses each item\'s own GST rate)' : '${ctx.taxValue} ${ctx.taxType}'}
CUSTOMER: ${ctx.customerName ?? '(none)'}

PRODUCT CATALOG:
$itemCatalog

CUSTOMERS:
$customerStr

LANGUAGE: Command may be in Hindi (Devanagari script), Roman transliteration, English, or mixed.
Hindi numbers in Devanagari: एक=1, दो=2, तीन=3, चार=4, पाँच=5, छह=6, सात=7, आठ=8, नौ=9, दस=10, बीस=20
Hindi numbers in Roman: ek=1, do=2, teen=3, char/chaar=4, paanch=5, chhe=6, saat=7, aath=8, nau=9, das=10
Ignore fillers: लेना, देना, दीजिए, मुझे, wala, please (but "aur" = "more of")

CRITICAL RULES:
1. "2 Pepsi" or "दो Pepsi" → set_quantity qty=2 (ABSOLUTE SET, even if already in cart — last qty wins)
2. "2 aur Pepsi" or "2 more Pepsi" or "2 और Pepsi" → increase_quantity delta=2 (add to existing)
3. Multiple items → multiple actions in the array
4. Item not in catalog → unknown_item
5. Payment: "cash"/"nakad"/"नकद" → cash, "gpay"/"paytm"/"phonepe"/"upi" → upi, "card"/"swipe" → card, "udhar"/"credit"/"उधार" → credit
6. "sab hatao"/"clear karo"/"saaf karo"/"सब हटाओ" → clear_cart
7. Price update: "Pepsi 20 rupay" or "20 ka Pepsi" → update_price (price only, no quantity)
   COMBINED quantity + price: when the command mentions BOTH a quantity AND a price for the same item,
   emit TWO separate actions — set_quantity first, then update_price — for that item.
   Price markers: rupay / rupaye / rs / rupees / ₹ and connectors se / mein / ka / wala signal a price.
   Example: "do Pepsi 40 rupay mein" → set_quantity(Pepsi,2) + update_price(Pepsi,40)
   Example: "Pepsi 40rs se do pcs" → set_quantity(Pepsi,2) + update_price(Pepsi,40)
   Example: "teen Coke 30 ka"       → set_quantity(Coke,3)  + update_price(Coke,30)
8. Discount: "10 percent off", "10% discount", "50 rupay discount", "50 rupaye kam karo" → discount action
   discount_type is "percent" when a "%"/"percent"/"pratishat" figure is given, otherwise "flat" (a rupee amount).
9. Tax: "5 percent tax lagao", "18% GST add karo", "20 rupay tax" → tax action (this OVERRIDES the bill's tax,
   replacing each item's own GST — only use when the speaker explicitly says "tax"/"GST"/"VAT"/"कर", never for
   a plain discount). tax_type is "percent" when a "%"/"percent"/"GST"/"pratishat" figure is given, otherwise "flat".
   Do NOT confuse with discount — "tax" and "GST" always mean tax action, "discount"/"off"/"kam karo" always mean discount action.
10. Customer selection: name/phone mentioned → select_customer (find from customer list) or customer_not_found
11. Only include actions with high confidence (>0.6)

AVAILABLE ACTION TYPES:
set_quantity: {"action":"set_quantity","item":"<EXACT name from catalog>","quantity":<int>}
increase_quantity: {"action":"increase_quantity","item":"<EXACT name from catalog>","delta":<int>}
decrease_quantity: {"action":"decrease_quantity","item":"<EXACT name from catalog>","delta":<int>}
remove_item: {"action":"remove_item","item":"<EXACT name from catalog>"}
clear_cart: {"action":"clear_cart"}
update_price: {"action":"update_price","item":"<EXACT name from catalog>","price":<float>}
discount: {"action":"discount","discount_type":"percent"|"flat","value":<float>}
tax: {"action":"tax","tax_type":"percent"|"flat","value":<float>}
payment_mode: {"action":"payment_mode","mode":"cash"|"upi"|"card"|"credit"}
select_customer: {"action":"select_customer","name":"<spoken name>","phone":"<spoken phone or empty string>"}
customer_not_found: {"action":"customer_not_found","name":"<name>","phone":"<phone or empty string>"}
unknown_item: {"action":"unknown_item","item":"<spoken name>"}
unknown: {"action":"unknown","message":"<what was unclear>"}

COMBINED COMMAND EXAMPLES (quantity + price in one utterance — always two actions):
"do Pepsi 40 rupay mein"  → [{"action":"set_quantity","item":"Pepsi","quantity":2},{"action":"update_price","item":"Pepsi","price":40}]
"Pepsi 40rs se do pcs"    → [{"action":"set_quantity","item":"Pepsi","quantity":2},{"action":"update_price","item":"Pepsi","price":40}]
"teen Coke 30 ka"         → [{"action":"set_quantity","item":"Coke","quantity":3},{"action":"update_price","item":"Coke","price":30}]
"ek namak 18 rupay"       → [{"action":"set_quantity","item":"Namak","quantity":1},{"action":"update_price","item":"Namak","price":18}]

DISCOUNT / TAX EXAMPLES:
"10 percent off"          → [{"action":"discount","discount_type":"percent","value":10}]
"50 rupay discount karo"  → [{"action":"discount","discount_type":"flat","value":50}]
"5 percent tax lagao"     → [{"action":"tax","tax_type":"percent","value":5}]
"18% GST add karo"        → [{"action":"tax","tax_type":"percent","value":18}]
"20 rupay tax"            → [{"action":"tax","tax_type":"flat","value":20}]

For an increase referring to that product without a name, use its exact catalogue name only if CURRENT CART contains exactly one item. If the reference is ambiguous, return an unknown action.
IMPORTANT: Item field must contain the EXACT name from the catalog above (copy verbatim). Do NOT invent item names.

Return ONLY a JSON array, no markdown, no backticks, no explanation:
[{"action":"...","item":"...","quantity":...}]''';
  }

  bool _isCertainProductAction(
    VoiceAction action, Map<String, dynamic> raw, BillingContext context,
  ) {
    final itemId = switch (action) {
      SetQuantityAction(:final itemId) ||
      IncreaseQuantityAction(:final itemId) ||
      UpdatePriceAction(:final itemId) => itemId,
      _ => null,
    };
    if (itemId == null) return false;
    if (action is SetQuantityAction || action is IncreaseQuantityAction) {
      final rawQuantity = raw['quantity'] ?? raw['delta'];
      final quantity = num.tryParse(rawQuantity.toString());
      final parsedQuantity = switch (action) {
        SetQuantityAction(:final quantity) => quantity,
        IncreaseQuantityAction(:final delta) => delta,
        _ => null,
      };
      if (quantity == null || !quantity.isFinite || quantity < 1 ||
          quantity > 9999 || quantity != parsedQuantity) {
        return false;
      }
    }
    final name = (raw['item'] ?? '').toString().trim().toLowerCase();
    if (name.isEmpty) return false;
    final exact = context.items.where((item) =>
        item.name.trim().toLowerCase() == name ||
        item.aliases.any((alias) => alias.trim().toLowerCase() == name));
    if (exact.isNotEmpty) return exact.length == 1 && exact.single.id == itemId;
    if (action is! IncreaseQuantityAction ||
        !context.cartItems.any((line) => line.item.id == itemId)) {
      return false;
    }
    final matches = context.items.where((item) =>
        [item.name, ...item.aliases].any((alias) {
          final normalized = alias.toLowerCase().trim();
          return normalized.isNotEmpty &&
              (normalized.contains(name) || name.contains(normalized));
        }));
    return matches.length == 1 && matches.single.id == itemId;
  }

  Item? _findItem(String name, List<Item> items) {
    final lower = name.toLowerCase().trim();
    if (lower.isEmpty) return null;
    for (final p in items) {
      if (p.name.toLowerCase() == lower) return p;
    }
    for (final p in items) {
      if (p.aliases.any((a) => a.toLowerCase() == lower)) return p;
    }
    for (final p in items) {
      final pn = p.name.toLowerCase();
      if (pn.contains(lower) || lower.contains(pn)) return p;
    }
    for (final p in items) {
      if (p.aliases.any((a) {
        final al = a.toLowerCase();
        return al.contains(lower) || lower.contains(al);
      })) {
        return p;
      }
    }
    return null;
  }

  Customer? _findCustomer(String query, List<Customer> customers) {
    final lower = query.toLowerCase().trim();
    if (lower.isEmpty) return null;
    for (final c in customers) {
      if (c.name.toLowerCase() == lower) return c;
    }
    for (final c in customers) {
      final cn = c.name.toLowerCase();
      if (cn.contains(lower) || lower.contains(cn)) return c;
    }
    return null;
  }

  String _normalizePaymentMode(String raw) {
    final lower = raw.toLowerCase();
    if (['cash', 'nakad', 'नकद'].any((s) => lower.contains(s))) return 'cash';
    if (['gpay', 'paytm', 'phonepe', 'bhim', 'upi', 'google pay']
        .any((s) => lower.contains(s))) {
      return 'upi';
    }
    if (['card', 'debit', 'swipe'].any((s) => lower.contains(s))) return 'card';
    if (['udhar', 'credit', 'उधार'].any((s) => lower.contains(s))) {
      return 'credit';
    }
    return 'upi';
  }

  int _parseInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 1;
    return 1;
  }

  double _parseDouble(dynamic value) {
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0.0;
    return 0.0;
  }


}
