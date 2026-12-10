import '../../../core/utils/formatters.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/constants.dart';
import '../../../core/db/database_helper.dart';
import '../../../core/di/injector.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../auth/repositories/shop_repository.dart';

class AIManagerScreen extends StatefulWidget {
  const AIManagerScreen({super.key});

  @override
  State<AIManagerScreen> createState() => _AIManagerScreenState();
}

class _AIManagerScreenState extends State<AIManagerScreen> {
  final _messageCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<_ChatMessage> _messages = [];
  bool _isTyping = false;
  int _shopId = 1;

  List<(String, String)> _suggestions(AppLocalizations l10n) => [
    (l10n.aiSuggestionTopSeller, 'what sold most'),
    (l10n.aiSuggestionRestock, 'restock'),
    (l10n.aiSuggestionProfit, 'profit today'),
    (l10n.aiSuggestionBillCount, 'bill count'),
    (l10n.aiSuggestionBestCustomer, 'best customer'),
    (l10n.aiSuggestionWeekSales, 'this week'),
  ];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    _shopId = prefs.getInt(AppConstants.keyShopId) ?? 1;
    final shop = await getIt<ShopRepository>().getShop();
    if (!mounted) return;
    final firstName = (shop?.ownerName ?? '').split(' ').first.trim();
    setState(() {
      _messages.add(_ChatMessage(
        text: firstName.isEmpty ? context.l10n.aiReady : context.l10n.aiGreeting(firstName),
        isAI: true,
      ));
    });
  }

  Future<void> _sendMessage(String text, {String? intent}) async {
    if (text.trim().isEmpty || _isTyping) return;
    final l10n = context.l10n;
    final normalized = text.trim().toLowerCase();
    final matched = _suggestions(l10n)
        .where((suggestion) => suggestion.$1.toLowerCase() == normalized)
        .firstOrNull;
    _messageCtrl.clear();

    setState(() {
      _messages.add(_ChatMessage(text: text, isAI: false));
      _isTyping = true;
    });
    _scrollToBottom();

    await Future.delayed(const Duration(milliseconds: 500));
    String response;
    try {
      response = await _processQuery(intent ?? matched?.$2 ?? normalized, l10n);
    } catch (_) {
      response = l10n.errGeneric;
    }

    if (!mounted) return;
    setState(() {
      _messages.add(_ChatMessage(text: response, isAI: true));
      _isTyping = false;
    });
    _scrollToBottom();
  }

  Future<String> _processQuery(String query, AppLocalizations l10n) async {
    final db = await DatabaseHelper.instance.database;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final thisMonth = '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}';

    // TOP_PRODUCT_TODAY
    if (_matchesIntent(query, ['what sold most', 'best item', 'top item', 'best seller', 'top item'])) {
      final result = await db.rawQuery('''
        SELECT p.name, SUM(ii.quantity - COALESCE(ii.returned_quantity, 0)) as qty FROM invoice_items ii
        JOIN items p ON p.id = ii.item_id
        JOIN invoices i ON i.id = ii.invoice_id
        WHERE i.shop_id = ? AND DATE(i.created_at) = ? AND i.deleted_at IS NULL AND i.status != 'cancelled'
        GROUP BY p.id ORDER BY qty DESC LIMIT 1
      ''', [_shopId, today]);
      if (result.isEmpty) return l10n.aiNoSales;
      return l10n.aiTopSellerResult("${result.first['name']}", "${result.first['qty']}");
    }

    // SALES_TODAY
    if (_matchesIntent(query, ['today sales', 'how much today', 'kitna bikaa', 'aaj ki sale', 'daily sales'])) {
      final result = await db.rawQuery('''
        SELECT COALESCE(SUM(grand_total), 0) as total, COUNT(*) as bills
        FROM invoices WHERE shop_id = ? AND DATE(created_at) = ? AND deleted_at IS NULL AND status != 'cancelled'
      ''', [_shopId, today]);
      final total = (result.first['total'] as num).toDouble();
      final bills = result.first['bills'] as int;
      return l10n.aiSalesTodayResult(AppFormatters.formatCurrency(total), bills);
    }

    // PROFIT_TODAY
    if (_matchesIntent(query, ['profit today', 'aaj ka profit', 'earnings', 'how much profit', 'net profit'])) {
      final result = await db.rawQuery('''
        SELECT
          COALESCE((SELECT SUM(grand_total) FROM invoices
                    WHERE shop_id = ? AND DATE(created_at) = ? AND deleted_at IS NULL AND status != 'cancelled'), 0)
          - COALESCE((SELECT SUM((ii.quantity - COALESCE(ii.returned_quantity, 0)) * ii.cost_price)
                      FROM invoice_items ii JOIN invoices i ON i.id = ii.invoice_id
                      WHERE i.shop_id = ? AND DATE(i.created_at) = ? AND i.deleted_at IS NULL AND i.status != 'cancelled'), 0)
          as profit
      ''', [_shopId, today, _shopId, today]);
      final profit = (result.first['profit'] as num).toDouble();
      return l10n.aiProfitResult(AppFormatters.formatCurrency(profit));
    }

    // SALES_WEEK
    if (_matchesIntent(query, ['this week', 'weekly', 'week mein', 'week sales', 'weekly sales'])) {
      final result = await db.rawQuery('''
        SELECT COALESCE(SUM(grand_total), 0) as total, COUNT(*) as bills
        FROM invoices WHERE shop_id = ? AND created_at >= DATE('now', '-7 days')
          AND deleted_at IS NULL AND status != 'cancelled'
      ''', [_shopId]);
      final total = (result.first['total'] as num).toDouble();
      final bills = result.first['bills'] as int;
      final avg = bills > 0 ? total / 7 : 0;
      return l10n.aiWeekResult(AppFormatters.formatCurrency(total), bills, AppFormatters.formatCurrency(avg.toDouble()));
    }

    // SALES_MONTH
    if (_matchesIntent(query, ['this month', 'monthly', 'mahine mein', 'month sales'])) {
      final result = await db.rawQuery('''
        SELECT COALESCE(SUM(grand_total), 0) as total, COUNT(*) as bills
        FROM invoices WHERE shop_id = ? AND strftime('%Y-%m', created_at) = ?
          AND deleted_at IS NULL AND status != 'cancelled'
      ''', [_shopId, thisMonth]);
      final total = (result.first['total'] as num).toDouble();
      final bills = result.first['bills'] as int;
      return l10n.aiMonthResult(AppFormatters.formatCurrency(total), bills);
    }

    // RESTOCK_NEEDED
    if (_matchesIntent(query, ['restock', 'kya mangaana', 'low stock', 'order what', 'what to order', 'refill'])) {
      final result = await db.rawQuery('''
        SELECT name, stock_quantity, reorder_level FROM items
        WHERE shop_id = ? AND is_active = 1 AND stock_quantity <= reorder_level
        ORDER BY stock_quantity ASC LIMIT 5
      ''', [_shopId]);
      if (result.isEmpty) return l10n.aiStockSufficient;
      final list = result.map((r) => '• ${r['name']} (${r['stock_quantity']})').join('\n');
      return l10n.aiRestockResult(list);
    }

    // TOP_CUSTOMER
    if (_matchesIntent(query, ['best customer', 'top customer', 'highest spend', 'regular customer', 'vip customer'])) {
      final result = await db.rawQuery('''
        SELECT name, total_purchases FROM customers WHERE shop_id = ?
        ORDER BY total_purchases DESC LIMIT 3
      ''', [_shopId]);
      if (result.isEmpty) return l10n.noCustomersYet;
      final list = result.asMap().entries.map((e) => '${e.key + 1}. ${e.value['name']} (${AppFormatters.formatCurrency((e.value['total_purchases'] as num).toDouble())})').join('\n');
      return l10n.aiCustomerResult(list);
    }

    // BILLS_COUNT
    if (_matchesIntent(query, ['how many bills', 'kitne bill', 'bill count', 'bills today', 'invoice count'])) {
      final result = await db.rawQuery('''
        SELECT COUNT(*) as cnt FROM invoices WHERE DATE(created_at) = ? AND shop_id = ?
      ''', [today, _shopId]);
      final count = result.first['cnt'] as int;
      return l10n.aiBillResult(count);
    }

    // INVENTORY_STATUS
    if (_matchesIntent(query, ['inventory', 'stock status', 'items', 'how many items', 'total items'])) {
      final result = await db.rawQuery('''
        SELECT COUNT(*) as total,
          SUM(CASE WHEN stock_quantity > reorder_level THEN 1 ELSE 0 END) as in_stock,
          SUM(CASE WHEN stock_quantity <= reorder_level AND stock_quantity > 0 THEN 1 ELSE 0 END) as low,
          SUM(CASE WHEN stock_quantity = 0 THEN 1 ELSE 0 END) as out
        FROM items WHERE shop_id = ? AND is_active = 1
      ''', [_shopId]);
      if (result.isEmpty) return l10n.aiNoItems;
      final r = result.first;
      return l10n.aiInventoryResult("${r['in_stock'] ?? 0}", "${r['low'] ?? 0}", "${r['out'] ?? 0}", "${r['total']}");
    }

    return l10n.aiUnknownQuery;
  }

  bool _matchesIntent(String query, List<String> keywords) {
    return keywords.any((k) => query.contains(k));
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _messageCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          // Pop back to wherever this was opened from — a real back-stack
          // entry now exists whenever this was reached via push() (Home's
          // Quick Actions, the drawer, ...); go('/home') is only the
          // fallback for the rare case there's nothing left to pop (e.g.
          // this was somehow the first screen after a deep link).
          onPressed: () => context.canPop() ? context.pop() : context.go('/home'),
        ),
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [AppColors.primaryLight, AppColors.primary]),
                shape: BoxShape.circle,
              ),
              child: const Center(child: Text('V', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16))),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.aiManager)),
          ],
        ),
      ),
      body: Column(
        children: [
          // Messages
          Expanded(
            child: ListView.builder(
              controller: _scrollCtrl,
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length + (_isTyping ? 1 : 0),
              itemBuilder: (_, i) {
                if (i == _messages.length) return const _TypingIndicator();
                return _MessageBubble(message: _messages[i]);
              },
            ),
          ),
          // Suggestions
          if (_messages.length <= 2)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.25),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (label, intent) in _suggestions(l10n))
                      ActionChip(
                        label: Text(label),
                        onPressed: _isTyping ? null : () => _sendMessage(label, intent: intent),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          // Input
          Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            decoration: BoxDecoration(
              color: context.colors.surface,
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 8)],
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageCtrl,
                    style: TextStyle(color: context.colors.textPrimary),
                    decoration: InputDecoration(
                      hintText: l10n.askAnythingHint,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onSubmitted: _sendMessage,
                  ),
                ),
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: [AppColors.primaryLight, AppColors.primary]),
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: const Icon(Icons.send_rounded, size: 20, color: Colors.white),
                    onPressed: () => _sendMessage(_messageCtrl.text),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatMessage {
  final String text;
  final bool isAI;
  final DateTime time;
  _ChatMessage({required this.text, required this.isAI}) : time = DateTime.now();
}

class _MessageBubble extends StatelessWidget {
  final _ChatMessage message;
  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Align(
      alignment: message.isAI ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        decoration: BoxDecoration(
          color: message.isAI ? c.surface : AppColors.primary,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(message.isAI ? 4 : 16),
            bottomRight: Radius.circular(message.isAI ? 16 : 4),
          ),
          border: message.isAI ? Border.all(color: c.surfaceBorder) : null,
        ),
        child: Text(
          message.text,
          style: TextStyle(
            color: message.isAI ? c.textPrimary : Colors.white,
            fontSize: 14,
            height: 1.5,
          ),
        ),
      ),
    );
  }
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator();

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000))..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16), topRight: Radius.circular(16), bottomRight: Radius.circular(16), bottomLeft: Radius.circular(4),
          ),
          border: Border.all(color: c.surfaceBorder),
        ),
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, __) => Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (i) {
              final delay = i * 0.3;
              final v = ((_ctrl.value - delay) % 1.0).clamp(0.0, 1.0);
              final scale = (v < 0.5 ? v * 2 : (1 - v) * 2).clamp(0.5, 1.0);
              return Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight.withValues(alpha: scale),
                  shape: BoxShape.circle,
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
