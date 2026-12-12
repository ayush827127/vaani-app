import '../../../core/utils/formatters.dart';
import '../../../core/utils/network_error.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/services/voice_capture.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/constants.dart';
import '../../../core/services/voice_recognition_service.dart';
import '../../../core/di/injector.dart';
import '../../../shared/models/item.dart';
import '../../inventory/repositories/item_repository.dart';
import '../services/voice_action_parser.dart';
import '../services/action_executor.dart';
import '../widgets/voice_sheet_view.dart';
import 'billing_screen.dart';
import '../../../l10n/l10n_extensions.dart';

class VoiceBillingScreen extends ConsumerStatefulWidget {
  const VoiceBillingScreen({super.key});

  @override
  ConsumerState<VoiceBillingScreen> createState() => _VoiceBillingScreenState();
}

class _VoiceBillingScreenState extends ConsumerState<VoiceBillingScreen>
    with SingleTickerProviderStateMixin {
  final _voice = VoiceRecognitionService.instance;
  VoiceCapture? _capture;
  bool _isListening = false;
  bool _finishing = false;
  bool _speechAvailable = false;
  String _recognizedText = '';
  int _shopId = 1;
  List<Item> _allItems = [];
  VoiceActionParser? _voiceParser;
  VoiceFailure _voiceSetupFailure = VoiceFailure.service;
  List<VoiceAction> _parsedActions = [];
  late AnimationController _pulseCtrl;
  late Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 1.0, end: 1.2)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    _initSpeech();
  }

  Future<void> _initSpeech() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _shopId = prefs.getInt(AppConstants.keyShopId) ?? 1);

    // Initialize the voice parser once (proxied through our backend).
    final backendBaseUrl = dotenv.env['BACKEND_API_BASE_URL'] ?? '';
    final shopToken = prefs.getString(AppConstants.keyShopBackendToken);
    if (backendBaseUrl.isNotEmpty && shopToken != null && shopToken.isNotEmpty) {
      _voiceParser = VoiceActionParser(backendBaseUrl, shopToken);
    } else if (backendBaseUrl.isNotEmpty) {
      _voiceSetupFailure = VoiceFailure.signIn;
    }

    // Load the full item catalog for the parser to match against
    final items = await getIt<ItemRepository>().getAllItems(_shopId);
    if (mounted) setState(() => _allItems = items);

    if (!mounted) return;
    // Permission + STT init happen at most once per app session — see
    // VoiceRecognitionService's doc comment.
    final available = await _voice.ensureReady(
      context,
      onError: (_) {},
      onStatus: (_) {},
    );
    if (mounted) setState(() => _speechAvailable = available);
  }

  Future<void> _toggleListening() async {
    if (_finishing) return;
    if (_capture != null) {
      await _finishListening();
      return;
    }
    final capture = _voice.capture(
      context,
      onWords: (words) {
        if (mounted) setState(() => _recognizedText = words);
      },
      onEnded: _finishListening,
      localeId: Localizations.localeOf(context).languageCode == 'hi' ? 'hi_IN' : 'en_IN',
      pauseFor: const Duration(seconds: 2),
    );
    if (capture == null) return;
    _capture = capture;
    setState(() {
      _isListening = true;
      _recognizedText = '';
      _parsedActions = [];
    });
    var ready = false;
    try {
      ready = await capture.start();
    } catch (_) {
      // Keep the legacy screen usable if the native mic cannot start.
    }
    if (!ready && mounted && _capture == capture && !_finishing) {
      _capture = null;
      await capture.cancel();
      if (mounted) setState(() => _isListening = false);
    }
  }

  Future<void> _finishListening() async {
    final capture = _capture;
    if (capture == null || _finishing) return;
    setState(() {
      _isListening = false;
      _finishing = true;
    });
    final transcript = await capture.finish();
    if (!mounted) return;
    _capture = null;
    setState(() => _recognizedText = transcript);
    if (transcript.isNotEmpty) await _parseVoiceInput(transcript);
    if (mounted) setState(() => _finishing = false);
  }

  Future<void> _parseVoiceInput(String input) async {
    if (_voiceParser == null || _allItems.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_voiceParser == null
              ? voiceFailureMessage(context.l10n, _voiceSetupFailure)
              : context.l10n.voiceNotUnderstoodBody),
          backgroundColor: context.colors.danger,
        ));
      }
      return;
    }

    final ctx = BillingContext(
      items: _allItems,
      customers: const [],
      cartItems: ref.read(cartProvider),
      paymentMode: 'upi',
      discountType: 'none',
      discountValue: 0,
    );

    VoiceParseResult result;
    try {
      result = await _voiceParser!.parse(input, ctx);
    } catch (e, st) {
      debugPrint('[VoiceScreen] parse() threw: $e\n$st');
      // A mid-conversation connection drop lands here (parse() calls the AI
      // backend) — friendlyNetworkError turns that into "check your
      // connection" instead of a raw SocketException/TimeoutException the
      // shopkeeper has no way to act on.
      result = VoiceParseResult(
        actions: [],
        failureReason: '[unexpected] ${friendlyNetworkError(e)}',
      );
    }

    if (!mounted) return;

    if (!result.succeeded) {
      final reason = result.failureReason ?? '[no-actions] No actions.';
      debugPrint('[VoiceScreen] parse failed: $reason');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(voiceFailureMessage(context.l10n, classifyVoiceFailure(reason))),
        backgroundColor: context.colors.danger,
        duration: const Duration(seconds: 4),
      ));
      return;
    }

    setState(() => _parsedActions = result.actions);
  }

  void _applyActions() {
    final itemsById = {
      for (final p in _allItems) if (p.id != null) p.id!: p
    };
    final executor = ActionExecutor(ref: ref, itemsById: itemsById);
    final execResult = executor.execute(_parsedActions);

    final cartActions = execResult.messages.length;
    final successColor = context.colors.success;
    context.pop();

    if (cartActions > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(execResult.messages.join(' · ')),
        backgroundColor: successColor,
        duration: const Duration(seconds: 3),
      ));
    }
    if (execResult.errors.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(execResult.errors.join(', ')),
        backgroundColor: context.colors.danger,
        duration: const Duration(seconds: 3),
      ));
    }
  }

  @override
  void dispose() {
    _capture?.cancel();
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.voiceBillingTitle),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Mic button
                GestureDetector(
                  onTap: _speechAvailable ? _toggleListening : null,
                  child: AnimatedBuilder(
                    animation: _pulseAnim,
                    builder: (_, child) => Transform.scale(
                      scale: _isListening ? _pulseAnim.value : 1.0,
                      child: child,
                    ),
                    child: Container(
                      width: 140,
                      height: 140,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: _isListening
                              ? [AppColors.error, const Color(0xFF991B1B)]
                              : [AppColors.primaryLight, AppColors.primary],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (_isListening ? AppColors.error : AppColors.primary)
                                .withValues(alpha: 0.4),
                            blurRadius: 30,
                            spreadRadius: 5,
                          ),
                        ],
                      ),
                      child: Icon(
                        _isListening ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 64,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  _isListening
                      ? l10n.listeningEllipsis
                      : (_speechAvailable ? l10n.tapToSpeak : l10n.micUnavailable),
                  style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary),
                ),
                const SizedBox(height: 32),
                // Suggestion chips
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    '"do Coke, teen Maggi"',
                    '"char Parle G"',
                    '"2 aata, ek namak"',
                  ]
                      .map((s) => Chip(
                            label: Text(s,
                                style: TextStyle(fontSize: 12, color: c.textSecondary)),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 24),
                if (_recognizedText.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: c.surfaceBorder),
                    ),
                    child: Column(
                      children: [
                        Text(l10n.recognizedText,
                            style: TextStyle(fontSize: 12, color: c.textSecondary)),
                        const SizedBox(height: 8),
                        Text(
                          _recognizedText,
                          style: TextStyle(
                              fontSize: 16,
                              color: c.textPrimary,
                              fontWeight: FontWeight.w500),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          // Results panel
          if (_parsedActions.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
                border: Border(top: BorderSide(color: c.surfaceBorder)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_parsedActions.where((a) => a is! UnknownItemAction && a is! UnknownAction).length} action(s) ready',
                    style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.textPrimary),
                  ),
                  const SizedBox(height: 12),
                  ..._parsedActions.map(
                    (action) {
                      final isError = action is UnknownItemAction ||
                          action is UnknownAction;
                      final label = switch (action) {
                        SetQuantityAction() =>
                          '${action.itemName} × ${action.quantity}',
                        IncreaseQuantityAction() =>
                          '+${action.delta} ${action.itemName}',
                        DecreaseQuantityAction() =>
                          '−${action.delta} ${action.itemName}',
                        RemoveItemAction() => 'Remove ${action.itemName}',
                        ClearCartAction() => 'Clear cart',
                        UpdatePriceAction() =>
                          '${action.itemName} → ${AppFormatters.formatCurrency(action.price)}',
                        DiscountAction() =>
                          'Discount: ${action.discountType == "percent" ? "${action.value}%" : "₹${action.value}"}',
                        TaxAction() =>
                          'Tax: ${action.taxType == "percent" ? "${action.value}%" : "₹${action.value}"}',
                        PaymentModeAction() =>
                          'Payment: ${action.mode.toUpperCase()}',
                        SelectCustomerAction() =>
                          'Customer: ${action.customerName}',
                        CustomerNotFoundAction() =>
                          'Add customer: ${action.name}',
                        UnknownItemAction() =>
                          'Not found: "${action.rawName}"',
                        UnknownAction() => 'Unknown: ${action.message}',
                      };
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Icon(
                              isError
                                  ? Icons.cancel_rounded
                                  : Icons.check_circle_rounded,
                              size: 20,
                              color: isError ? c.danger : c.success,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(label,
                                  style: TextStyle(
                                      color:
                                          isError ? c.danger : c.textPrimary,
                                      fontSize: 14)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: _parsedActions.any((a) =>
                            a is! UnknownItemAction && a is! UnknownAction)
                        ? _applyActions
                        : null,
                    child: const Text('Apply to Cart'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

