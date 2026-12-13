import 'dart:math';

import '../../../core/utils/money.dart';
import '../../../core/utils/friendly_error.dart';
import '../utils/checkout_math.dart';
import '../utils/checkout_settings.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/di/injector.dart';
import '../../../shared/models/cart_item.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/widgets/customer_avatar.dart';
import '../../customers/repositories/customer_repository.dart';
import '../../subscription/providers/subscription_provider.dart';
import '../providers/billing_providers.dart';
import '../repositories/invoice_repository.dart';
import '../../../l10n/l10n_extensions.dart';

// ── Public entry-point ─────────────────────────────────────────────────────────

void showPaymentSheet({
  required BuildContext context,
  required int shopId,
  required List<CartItem> cartItems,
  required double subtotal,
  required double gstAmount,
  required double discountAmount,
  required double grandTotal,
  required String discountType,
  required double discountValue,
  String taxOverrideType = 'none',
  double taxOverrideValue = 0,
  required String initialPaymentMode,
  Customer? initialCustomer,
  ValueChanged<Customer>? onCustomerChanged,
  required VoidCallback onSuccess,
}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    isDismissible: true,
    enableDrag: true,
    builder: (_) => PaymentBottomSheet(
      shopId: shopId,
      cartItems: cartItems,
      subtotal: subtotal,
      gstAmount: gstAmount,
      discountAmount: discountAmount,
      grandTotal: grandTotal,
      discountType: discountType,
      discountValue: discountValue,
      taxOverrideType: taxOverrideType,
      taxOverrideValue: taxOverrideValue,
      initialPaymentMode: initialPaymentMode,
      initialCustomer: initialCustomer,
      onCustomerChanged: onCustomerChanged,
      onSuccess: onSuccess,
    ),
  );
}

// ── Widget ─────────────────────────────────────────────────────────────────────

class PaymentBottomSheet extends StatefulWidget {
  final int shopId;
  final List<CartItem> cartItems;
  final double subtotal;
  final double gstAmount;
  final double discountAmount;
  final double grandTotal;
  final String discountType;
  final double discountValue;
  final String taxOverrideType;
  final double taxOverrideValue;
  final String initialPaymentMode;
  final Customer? initialCustomer;
  final ValueChanged<Customer>? onCustomerChanged;
  final VoidCallback onSuccess;

  const PaymentBottomSheet({
    super.key,
    required this.shopId,
    required this.cartItems,
    required this.subtotal,
    required this.gstAmount,
    required this.discountAmount,
    required this.grandTotal,
    required this.discountType,
    required this.discountValue,
    this.taxOverrideType = 'none',
    this.taxOverrideValue = 0,
    required this.initialPaymentMode,
    this.initialCustomer,
    this.onCustomerChanged,
    required this.onSuccess,
  });

  @override
  State<PaymentBottomSheet> createState() => _PaymentBottomSheetState();
}

class _PaymentBottomSheetState extends State<PaymentBottomSheet>
    with SingleTickerProviderStateMixin {
  // Payment method: 'cash' | 'upi' | 'card' | 'mixed'
  late String _method;

  // Registered-customer received amount (editable)
  late final TextEditingController _receivedCtrl;

  // Mixed payment split fields
  final _cashCtrl = TextEditingController();
  final _upiCtrl = TextEditingController();
  final _cardCtrl = TextEditingController();

  // Walk-in partial-payment warning
  bool _walkInPartialWarning = false;

  // Whether to apply available advance balance to reduce this bill
  bool _applyAdvance = true;

  // Cash counter helper (display only - never recorded)
  final _tenderedCtrl = TextEditingController();
  bool _payAndPrintEnabled = false;

  // State
  bool _isProcessing = false;
  bool _success = false;
  Customer? _customer;

  // ── Computed ───────────────────────────────────────────────────────────────

  bool get _isWalkIn => _customer == null;

  // All money is derived in integer paise by CheckoutMath, so paying the
  // displayed amount always clears it to exactly zero - no float residue can
  // leave a phantom due or a false "partial" status.
  int get _grandP => Money.toPaise(widget.grandTotal);

  CheckoutMath get _math => CheckoutMath(
        grandTotal: widget.grandTotal,
        customerAdvance: _customer?.advanceBalance ?? 0,
        customerOutstanding: _customer?.totalOutstanding ?? 0,
        applyAdvance: _applyAdvance,
        isWalkIn: _isWalkIn,
        receivedTyped: _isWalkIn ? null : double.tryParse(_receivedCtrl.text.replaceAll(',', '')),
      );

  int get _advanceAppliedP => _math.advanceAppliedP;
  double get _advanceApplied => _math.advanceApplied;
  double get _previousDue => Money.round2(_customer?.totalOutstanding ?? 0);
  double get _totalPayable => _math.totalPayable;
  int get _receivedP => _math.receivedP;
  double get _receivedFromCustomer => Money.fromPaise(_math.receivedP);
  double get _pendingAmount => _math.pending;
  double get _outstandingReduced => _math.outstandingReduced;
  double get _newAdvanceFromOverpayment => Money.fromPaise(_math.newAdvanceFromOverpaymentP);
  String get _status => _math.status;
  double get _newOutstanding => _math.newOutstanding;
  double get _newAdvanceBalance => _math.newAdvance;

  // Mixed: running total of individual fields
  double get _mixedCash => max(0, double.tryParse(_cashCtrl.text) ?? 0);
  double get _mixedUpi => max(0, double.tryParse(_upiCtrl.text) ?? 0);
  double get _mixedCard => max(0, double.tryParse(_cardCtrl.text) ?? 0);
  double get _mixedTotal => _mixedCash + _mixedUpi + _mixedCard;
  // For mixed mode the target is what the customer needs to physically pay
  double get _mixedTarget => _isWalkIn ? widget.grandTotal : _receivedFromCustomer;
  bool get _mixedIsValid => Money.toPaise(_mixedTotal) == Money.toPaise(_mixedTarget);


  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _customer = widget.initialCustomer;
    _method = widget.initialPaymentMode;
    // Default to net amount due after any available advance
    final initialAdvanceP = widget.initialCustomer != null && _applyAdvance
        ? min(Money.toPaise(widget.initialCustomer!.advanceBalance), _grandP)
        : 0;
    _receivedCtrl = TextEditingController(
        text: Money.fromPaise(_grandP -
                initialAdvanceP +
                Money.toPaise(widget.initialCustomer?.totalOutstanding ?? 0))
            .toStringAsFixed(2));
    _receivedCtrl.addListener(() => setState(() {
          _walkInPartialWarning = false;
        }));
    CheckoutSettings.payAndPrintEnabled().then((v) {
      if (mounted && v != _payAndPrintEnabled) setState(() => _payAndPrintEnabled = v);
    });
  }

  // Recalculate suggested received amount when advance toggle or customer changes
  void _resetReceivedDefault() {
    _receivedCtrl.text = _totalPayable.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _receivedCtrl.dispose();
    _tenderedCtrl.dispose();
    _cashCtrl.dispose();
    _upiCtrl.dispose();
    _cardCtrl.dispose();
    super.dispose();
  }

  // ── Validation ─────────────────────────────────────────────────────────────

  bool _validate() {
    final l10n = context.l10n;
    if (widget.grandTotal <= 0) {
      _snack(l10n.invalidBillAmount);
      return false;
    }
    if (!_isWalkIn && _receivedFromCustomer < 0) {
      _snack(l10n.receivedAmountNegative);
      return false;
    }
    if (_method == 'mixed') {
      if (_mixedTotal <= 0) {
        _snack(l10n.enterPaymentSplitAmounts);
        return false;
      }
      if (!_mixedIsValid) {
        final diff = (_mixedTarget - _mixedTotal).abs();
        _snack(l10n.splitTotalMismatch(AppFormatters.formatCurrency(diff)));
        return false;
      }
    }
    return true;
  }

  // ── Customer picker ────────────────────────────────────────────────────────

  Future<void> _pickCustomer() async {
    final prefs = await SharedPreferences.getInstance();
    final shopId = prefs.getInt(AppConstants.keyShopId) ?? widget.shopId;
    final customers = await getIt<CustomerRepository>().getAllCustomers(shopId);
    if (!mounted) return;

    final selected = await showModalBottomSheet<Customer>(
      context: context,
      backgroundColor: context.colors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _CustomerPickerSheet(
        customers: customers,
        selectedCustomerId: _customer?.id,
      ),
    );

    if (mounted && selected != null) {
      setState(() {
        _customer = selected;
        _walkInPartialWarning = false;
        _applyAdvance = true;
      });
      _resetReceivedDefault();
      widget.onCustomerChanged?.call(selected);
    }
  }

  // ── Generate Bill ──────────────────────────────────────────────────────────

  /// [printAfter]: Pay & Print. The sale is committed first, in one database
  /// transaction, exactly as for Pay & Save; printing only starts after that
  /// and can never create, change or duplicate the saved sale.
  Future<void> _generateBill({bool printAfter = false}) async {
    // Without this, a fast double-tap could call this twice before the
    // button's own rebuild (disabledBackgroundColor/onPressed: null) takes
    // effect — the invoice_number UNIQUE constraint stops a duplicate row,
    // but the user just sees a confusing failure for what was actually a
    // successful first submission.
    if (_isProcessing || _success) return;
    if (!_validate()) return;

    // Walk-in partial payment guard
    if (_isWalkIn && _pendingAmount > 0) {
      setState(() => _walkInPartialWarning = true);
      return;
    }

    final container = ProviderScope.containerOf(context, listen: false);
    final isVoiceOrigin = container.read(cartVoiceOriginProvider);
    final status = container.read(subscriptionProvider);

    setState(() => _isProcessing = true);

    String invoiceNum;
    late final Invoice savedInvoice;
    try {
      final invoiceRepo = getIt<InvoiceRepository>();

      // Local, offline-first gate, read straight off the plan's own
      // invoiceMonthlyLimit (null = unlimited) rather than a hardcoded
      // number — counts voice- and manually-created invoices TOGETHER
      // against one combined monthly cap, regardless of which this one
      // is. See SubscriptionStatus.invoiceMonthlyLimit's doc comment for
      // why the backend independently enforces the same limit from its
      // own synced data (for the voice-parse path specifically — see
      // invoiceQuota.js) rather than trusting this check alone. A null
      // status (never checked in yet) fails open, same as every other
      // cached-status check in the app.
      final invoiceLimit = status?.invoiceMonthlyLimit;
      if (invoiceLimit != null) {
        final usedThisMonth = await invoiceRepo.countInvoicesThisMonth(widget.shopId);
        if (usedThisMonth >= invoiceLimit) {
          if (mounted) {
            setState(() => _isProcessing = false);
            _showInvoiceLimitReachedDialog(invoiceLimit);
          }
          return;
        }
      }

      invoiceNum = await invoiceRepo.getNextInvoiceNumber(widget.shopId);

      // receivedAmount on the invoice = advance applied + cash/UPI/card towards this bill
      final billCoveredP = min(_receivedP, _grandP - _advanceAppliedP);
      final billCoveredByCustomer = Money.fromPaise(billCoveredP);
      final invoiceReceived = Money.fromPaise(_advanceAppliedP + billCoveredP);

      final invoice = Invoice(
        invoiceNumber: invoiceNum,
        shopId: widget.shopId,
        customerId: _customer?.id,
        customerName: _customer?.name ?? AppConstants.defaultCustomerName,
        subtotal: widget.subtotal,
        discountType: widget.discountType,
        discountValue: widget.discountValue,
        discountAmount: widget.discountAmount,
        gstAmount: widget.gstAmount,
        grandTotal: widget.grandTotal,
        receivedAmount: _isWalkIn ? widget.grandTotal : invoiceReceived,
        pendingAmount: _pendingAmount,
        // Snapshot of what was already owed before this bill — the exact
        // figure shown as "Previous Due" a few lines above in this same
        // sheet — so the generated bill can show it too instead of only
        // ever surfacing it live during checkout.
        previousDue: _previousDue,
        paymentMode: _method,
        status: _status,
        isVoiceCreated: isVoiceOrigin,
        calcVersion: 1,
        taxOverrideType: widget.taxOverrideType,
        taxOverrideValue: widget.taxOverrideValue,
        createdAt: DateTime.now(),
      );

      // Ledger rows to record alongside the invoice — built here (amounts
      // only) since the invoiceId they need doesn't exist until
      // createInvoice() inserts the invoice inside its own transaction.
      final paymentTxns = <PendingPaymentTxn>[
        if (_advanceApplied > 0)
          PendingPaymentTxn(type: 'advance_used', amount: _advanceApplied, paymentMode: 'advance'),
        if (billCoveredByCustomer > 0)
          PendingPaymentTxn(type: 'bill_payment', amount: billCoveredByCustomer, paymentMode: _method),
        if (_outstandingReduced > 0)
          PendingPaymentTxn(type: 'outstanding_collection', amount: _outstandingReduced, paymentMode: _method),
        if (_newAdvanceFromOverpayment > 0)
          PendingPaymentTxn(type: 'advance_deposit', amount: _newAdvanceFromOverpayment, paymentMode: _method),
      ];

      // Invoice + items + stock deduction + customer balance + payment
      // ledger, all in one database transaction — either the whole sale
      // commits or none of it does.
      savedInvoice = invoice;
      await invoiceRepo.createInvoice(
        invoice: invoice,
        cartItems: widget.cartItems,
        customerId: _customer?.id,
        newOutstanding: _customer != null ? _newOutstanding : null,
        newAdvanceBalance: _customer != null ? _newAdvanceBalance : null,
        paymentTransactions: _customer != null ? paymentTxns : const [],
      );
    } on InsufficientStockException catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        _snack('${e.itemName}: only ${e.available} in stock, ${e.requested} requested');
      }
      return;
    } catch (e) {
      // Nothing committed — the whole attempt is one transaction, so it's
      // safe to say the sale did not go through.
      if (mounted) {
        setState(() => _isProcessing = false);
        debugPrint('[Checkout] createInvoice failed: $e');
        _snack(context.l10n.failedToGenerateBill(friendlyErrorMessage(context.l10n, e)));
      }
      return;
    }

    // The sale is already committed at this point — a failure from here on
    // (PDF generation, printing) must not be reported as "bill failed", or a
    // shopkeeper retrying in response would create a second, duplicate sale
    // for the same cart.
    final router = GoRouter.of(context);
    if (mounted) setState(() { _isProcessing = false; _success = true; });
    await Future.delayed(const Duration(milliseconds: 600));

    // Snapshot before onSuccess clears the cart.
    final cartSnapshot = List<CartItem>.of(widget.cartItems);
    final customerSnapshot = _customer;
    if (mounted) {
      Navigator.pop(context);
      widget.onSuccess();
    }

    // Show the saved invoice. The sale is already committed, so nothing
    // here can fail the bill; the invoice can always be reopened from Bills.
    router.push('/billing/invoice', extra: <String, dynamic>{
      'alreadySaved': true,
      'invoiceNumber': invoiceNum,
      'cart': cartSnapshot,
      'customer': customerSnapshot,
      'invoiceDate': savedInvoice.createdAt,
      'subtotal': widget.subtotal,
      'gstAmount': widget.gstAmount,
      'discountAmount': widget.discountAmount,
      'grandTotal': widget.grandTotal,
      'discountType': widget.discountType,
      'discountValue': widget.discountValue,
      'paymentMode': _method,
      'status': savedInvoice.status,
      'pendingAmount': savedInvoice.pendingAmount,
      'receivedAmount': savedInvoice.receivedAmount,
      'previousDue': savedInvoice.previousDue,
      'shopId': widget.shopId,
      // Pay & Print: the saved-invoice screen prints once on open and keeps a
      // retryable "Print pending" state if that fails.
      'printOnOpen': printAfter,
    });
  }

  /// One combined dialog for the one combined cap — previously there were
  /// two (voice-only, manual-only), back when each had its own separate
  /// limit. The message is identical regardless of which kind of invoice
  /// triggered it, since both now count against the same monthly total.
  void _showInvoiceLimitReachedDialog(int limit) {
    final c = context.colors;
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Monthly invoice limit reached', style: TextStyle(color: c.textPrimary)),
        content: Text(
          "You've used all $limit invoices available on the Basic plan this month.\n\n"
          'Upgrade to Pro for unlimited invoices.',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text('Not now', style: TextStyle(color: c.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogCtx);
              Navigator.pop(context); // close the payment sheet too
              context.push('/profile/subscription');
            },
            child: const Text('Upgrade to Pro'),
          ),
        ],
      ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: context.colors.danger,
      behavior: SnackBarBehavior.floating,
    ));
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final pad = MediaQuery.of(context).padding.bottom;
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1B3A) : AppColors.scaffoldLight,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(16, 10, 16, pad + 12),
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag handle
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: c.surfaceBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 6),

              // Header
              _buildHeader(),
              const SizedBox(height: 10),

              // Amount section
              _buildAmountSection(),
              const SizedBox(height: 10),

              // Payment method
              _buildMethodChips(),

              // Cash counter: exact cash + change to return
              if (_method == 'cash') ...[
                const SizedBox(height: 10),
                _buildCashSection(),
              ],

              // Mixed split fields
              if (_method == 'mixed') ...[
                const SizedBox(height: 10),
                _buildMixedFields(),
              ],

              // Walk-in partial warning
              if (_walkInPartialWarning) ...[
                const SizedBox(height: 10),
                _buildPartialWarning(),
              ],

              const SizedBox(height: 10),
              _buildGenerateButton(),
            ],
          ),
        ),
      ),
    );
  }

  // ── Cash counter (display only) ────────────────────────────────────────────

  Widget _buildCashSection() {
    final c = context.colors;
    final l10n = context.l10n;
    final payableP = _isWalkIn ? _grandP : _receivedP;
    if (payableP <= 0) return const SizedBox.shrink();
    final tendered = double.tryParse(_tenderedCtrl.text.replaceAll(',', ''));
    final cash = CashChange(
        payableP: payableP,
        tenderedP: tendered == null ? null : Money.toPaise(tendered));

    String? line;
    Color? lineColor;
    if (cash.hasTendered) {
      if (cash.isExact) {
        line = l10n.cashExactMatch;
        lineColor = c.success;
      } else if (cash.changeP > 0) {
        line = l10n.cashChangeDue(
            AppFormatters.formatCurrency(Money.fromPaise(cash.changeP)));
        lineColor = c.brand;
      } else {
        line = l10n.cashShortBy(
            AppFormatters.formatCurrency(Money.fromPaise(cash.shortP)));
        lineColor = c.danger;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48), foregroundColor: c.brand),
              onPressed: () => setState(() => _tenderedCtrl.text =
                  Money.fromPaise(payableP).toStringAsFixed(2)),
              icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
              label: Text(l10n.cashExact),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(
                  minWidth: 150, maxWidth: 220, minHeight: 48),
              child: TextField(
                controller: _tenderedCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))
                ],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.cashGivenLabel,
                  prefixText: '₹ ',
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
        if (line != null) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: Text(line,
                style: TextStyle(
                    color: lineColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w700)),
          ),
        ],
      ],
    );
  }

  // ── Section builders ───────────────────────────────────────────────────────

  Widget _buildHeader() {
    final c = context.colors;
    final l10n = context.l10n;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.payment,
                  style: TextStyle(
                      color: c.textHint, fontSize: 12, letterSpacing: 0.8)),
              const SizedBox(height: 2),
              Text(
                _isWalkIn ? l10n.walkInCustomer : _customer!.name,
                style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'Poppins'),
              ),
              if (!_isWalkIn && _customer!.phone != null)
                Text(
                  '+91 ${_customer!.phone}',
                  style: TextStyle(color: c.textSecondary, fontSize: 12),
                ),
            ],
          ),
        ),
        // Change customer button
        const SizedBox(width: 8),
        Flexible(
            child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: InkWell(
                  onTap: _pickCustomer,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    constraints:
                        const BoxConstraints(minHeight: 48, minWidth: 48),
                    alignment: Alignment.center,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: AppColors.primaryLight.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isWalkIn
                              ? Icons.person_add_rounded
                              : Icons.swap_horiz_rounded,
                          color: AppColors.primaryLight,
                          size: 14,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                            child: Text(
                          _isWalkIn ? l10n.addCustomer : l10n.change,
                          style: const TextStyle(
                              color: AppColors.primaryLight,
                              fontSize: 12,
                              fontWeight: FontWeight.w600),
                        )),
                      ],
                    ),
                  ),
                ))),
      ],
    );
  }

  // Only shown when the customer has advance credit on file: lets the
  // shopkeeper choose whether to spend it on this bill. (Extra money paid
  // now is NOT a separate field — see the Receive Amount result row.)
  Widget _buildAdvanceToggle() {
    final l10n = context.l10n;
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Semantics(
          checked: _applyAdvance,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              setState(() => _applyAdvance = !_applyAdvance);
              _resetReceivedDefault();
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: _applyAdvance
                    ? c.success.withValues(alpha: 0.12)
                    : c.divider.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: _applyAdvance
                        ? c.success.withValues(alpha: 0.35)
                        : c.surfaceBorder),
              ),
              child: Row(
                children: [
                  Icon(
                    _applyAdvance
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    color: _applyAdvance ? c.success : c.textHint,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.applyAdvance(AppFormatters.formatCurrency(
                          _advanceApplied > 0
                              ? _advanceApplied
                              : _customer!.advanceBalance)),
                      style: TextStyle(
                          color: _applyAdvance ? c.success : c.textHint,
                          fontSize: 13,
                          fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          )),
    );
  }

  Widget _buildAmountSection() {
    final c = context.colors;
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_isWalkIn) {
      // Walk-in: just show the big total
      return Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: AppColors.primaryLight.withValues(alpha: 0.2)),
            ),
            child: Column(
              children: [
                Text(l10n.totalAmount,
                    style: TextStyle(color: c.textSecondary, fontSize: 13)),
                const SizedBox(height: 2),
                Text(
                  AppFormatters.formatCurrency(widget.grandTotal),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppColors.primaryLight,
                      fontSize: 29,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'Poppins'),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // Registered customer: Current Bill + Previous Due, then one editable
    // Receive Amount and one result line under it.
    final received = _receivedFromCustomer;
    final diff = received - _totalPayable;
    final String resultLabel;
    final double resultValue;
    final Color resultColor;
    if (diff > 0.005) {
      resultLabel = l10n.advanceBalance;
      resultValue = diff;
      resultColor = c.success;
    } else if (diff < -0.005) {
      resultLabel = l10n.remainingDue;
      resultValue = -diff;
      resultColor = const Color(0xFFFF6B00);
    } else {
      resultLabel = l10n.remainingDue;
      resultValue = 0;
      resultColor = c.success;
    }

    return Column(
      children: [
        _AmountRow(
          label: l10n.currentBill,
          value: AppFormatters.formatCurrency(widget.grandTotal),
          valueColor: c.textPrimary,
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: l10n.previousDueInfo,
                triggerMode: TooltipTriggerMode.tap,
                showDuration: const Duration(seconds: 3),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Flexible(
                          child: Text(l10n.previousDue,
                              style: TextStyle(
                                  color: c.textSecondary, fontSize: 13))),
                      const SizedBox(width: 4),
                      Icon(Icons.info_outline_rounded,
                          size: 15, color: c.textSecondary),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
              AppFormatters.formatCurrency(_previousDue),
              textAlign: TextAlign.end,
              style: TextStyle(
                  color: _previousDue > 0
                      ? const Color(0xFFFF6B00)
                      : c.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600),
            )),
          ],
        ),

        // Existing advance credit (only when the customer has some).
        if (_customer!.advanceBalance > 0) ...[
          _buildAdvanceToggle(),
          if (_advanceApplied > 0) ...[
            const SizedBox(height: 10),
            _AmountRow(
              label: l10n.advanceApplied,
              value: '− ${AppFormatters.formatCurrency(_advanceApplied)}',
              valueColor: c.success,
            ),
          ],
        ],

        const SizedBox(height: 6),

        // Receive Amount (editable, pre-filled with Current Bill + Previous Due)
        Row(
          children: [
            Expanded(
              child: ExcludeSemantics(
                child: Text(l10n.receiveAmount,
                    style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                  label: l10n.receiveAmount,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: TextFormField(
                        controller: _receivedCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        textAlign: TextAlign.end,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                              RegExp(r'^\d*\.?\d{0,2}')),
                        ],
                        style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w700),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixText: '₹ ',
                          prefixStyle:
                              TextStyle(color: c.textSecondary, fontSize: 14),
                          filled: true,
                          fillColor: c.surface,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: isDark
                                ? BorderSide.none
                                : BorderSide(color: c.inputBorder),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(
                                color: AppColors.primaryLight
                                    .withValues(alpha: 0.6)),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 8),
                        ),
                        onChanged: (_) => setState(() {}),
                      ))),
            ),
          ],
        ),
        const SizedBox(height: 4),

        // One result line: Remaining Due / Advance Balance.
        _AmountRow(
          label: resultLabel,
          value: AppFormatters.formatCurrency(resultValue),
          valueColor: resultColor,
        ),
      ],
    );
  }

  Widget _buildMethodChips() {
    final c = context.colors;
    final l10n = context.l10n;
    final methods = [
      ('cash', l10n.cash, Icons.payments_rounded),
      ('upi', l10n.upi, Icons.phone_android_rounded),
      ('card', l10n.card, Icons.credit_card_rounded),
      ('mixed', l10n.mixed, Icons.shuffle_rounded),
    ];
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final big = MediaQuery.textScalerOf(context).scale(1.0) > 1.3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.paymentMethod,
            style: TextStyle(
                color: c.textSecondary, fontSize: 12, letterSpacing: 0.5)),
        const SizedBox(height: 4),
        LayoutBuilder(builder: (context, box) {
          final cols = big || box.maxWidth < 240 ? 2 : 4;
          const gap = 6.0;
          final w = (box.maxWidth - gap * (cols - 1)) / cols;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: methods.map((m) {
              final (id, label, icon) = m;
              final active = _method == id;
              return SizedBox(
                width: w,
                child: Semantics(
                  button: true,
                  selected: active,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() {
                      _method = id;
                      // Pre-fill mixed cash field with total for convenience
                      if (id == 'mixed' && _cashCtrl.text.isEmpty) {
                        _cashCtrl.text = _mixedTarget.toStringAsFixed(2);
                      }
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: const EdgeInsets.symmetric(
                          vertical: 4, horizontal: 2),
                      decoration: BoxDecoration(
                        color: active
                            ? c.brand
                            : (isDark ? const Color(0xFF2A2750) : c.divider),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: active ? c.brand : c.surfaceBorder),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(icon,
                              size: 16,
                              color: active ? Colors.white : c.textSecondary),
                          const SizedBox(height: 2),
                          Text(
                            label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: active ? Colors.white : c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          );
        }),
      ],
    );
  }

  Widget _buildMixedFields() {
    final c = context.colors;
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.surfaceBorder),
      ),
      child: Column(
        children: [
          _MixedRow(
              label: l10n.cash,
              ctrl: _cashCtrl,
              onChanged: () => setState(() {})),
          const SizedBox(height: 4),
          _MixedRow(
              label: l10n.upi,
              ctrl: _upiCtrl,
              onChanged: () => setState(() {})),
          const SizedBox(height: 4),
          _MixedRow(
              label: l10n.card,
              ctrl: _cardCtrl,
              onChanged: () => setState(() {})),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Divider(color: c.divider, height: 1),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l10n.total,
                  style: TextStyle(color: c.textSecondary, fontSize: 13)),
              Row(
                children: [
                  Text(
                    AppFormatters.formatCurrency(_mixedTotal),
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _mixedIsValid ? c.success : c.danger),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    _mixedIsValid
                        ? Icons.check_circle_rounded
                        : Icons.cancel_rounded,
                    color: _mixedIsValid ? c.success : c.danger,
                    size: 16,
                  ),
                ],
              ),
            ],
          ),
          if (!_mixedIsValid && _mixedTotal > 0) ...[
            const SizedBox(height: 4),
            Text(
              l10n.needMoreOrLess(
                  AppFormatters.formatCurrency(
                      (_mixedTarget - _mixedTotal).abs()),
                  _mixedTotal < _mixedTarget ? l10n.more : l10n.less),
              style: TextStyle(color: c.danger, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPartialWarning() {
    final c = context.colors;
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.danger.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, color: c.danger, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.partialPaymentRequiresCustomer,
                  style: TextStyle(
                      color: c.danger,
                      fontSize: 13,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _pickCustomer,
              icon: const Icon(Icons.person_add_rounded, size: 16),
              label: Text(l10n.selectCustomer),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryLight,
                minimumSize: const Size(48, 48),
                side: BorderSide(
                    color: AppColors.primaryLight.withValues(alpha: 0.5)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGenerateButton() {
    final c = context.colors;
    final l10n = context.l10n;
    final canProceed = !_isProcessing &&
        !_success &&
        (_method != 'mixed' || _mixedIsValid || _mixedTotal == 0);

    Widget processing() => const SizedBox(
          width: 24,
          height: 24,
          child:
              CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
        );

    final save = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: FilledButton(
        onPressed: canProceed ? () => _generateBill() : null,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          backgroundColor: _success ? c.success : AppColors.primaryLight,
          disabledBackgroundColor: _success ? c.success : c.divider,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: _isProcessing
              ? processing()
              : _success
                  ? Row(
                      key: const ValueKey('success'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle_rounded,
                            color: Colors.white),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(l10n.billGenerated,
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white)),
                        ),
                      ],
                    )
                  : Row(
                      key: const ValueKey('generate'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.receipt_long_rounded,
                            color: Colors.white, size: 20),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            l10n.payAndSave(AppFormatters.formatCurrency(
                                _receivedFromCustomer)),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: Colors.white),
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );

    // Pay & Print is gated behind a setting (off by default).
    if (!_payAndPrintEnabled) return save;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        save,
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: canProceed ? () => _generateBill(printAfter: true) : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            foregroundColor: c.brand,
            side: BorderSide(color: c.brand, width: 1.5),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          icon: const Icon(Icons.print_rounded, size: 20),
          label: Text(l10n.payAndPrint,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// ── Utility widgets ────────────────────────────────────────────────────────────

class _AmountRow extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;
  const _AmountRow(
      {required this.label, required this.value, required this.valueColor});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
              child: Text(label,
                  style: TextStyle(
                      color: context.colors.textSecondary, fontSize: 13))),
          const SizedBox(width: 8),
          Expanded(
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      color: valueColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w600))),
        ],
      );
}

class _MixedRow extends StatelessWidget {
  final String label;
  final TextEditingController ctrl;
  final VoidCallback onChanged;
  const _MixedRow(
      {required this.label, required this.ctrl, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Expanded(
          child: Text(label,
              style: TextStyle(color: c.textSecondary, fontSize: 13)),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: TextFormField(
                controller: ctrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textAlign: TextAlign.right,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                ],
                style: TextStyle(color: c.textPrimary, fontSize: 14),
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: '₹ ',
                  prefixStyle: TextStyle(color: c.textHint, fontSize: 13),
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF1E1B3A)
                      : Theme.of(context).scaffoldBackgroundColor,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: isDark
                          ? BorderSide.none
                          : BorderSide(color: c.inputBorder)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                onChanged: (_) => onChanged(),
              )),
        ),
      ],
    );
  }
}

// ── Customer picker sheet ──────────────────────────────────────────────────────

class _CustomerPickerSheet extends StatefulWidget {
  final List<Customer> customers;
  final int? selectedCustomerId;
  const _CustomerPickerSheet(
      {required this.customers, this.selectedCustomerId});

  @override
  State<_CustomerPickerSheet> createState() => _CustomerPickerSheetState();
}

class _CustomerPickerSheetState extends State<_CustomerPickerSheet> {
  final _searchCtrl = TextEditingController();
  List<Customer> _filtered = [];

  @override
  void initState() {
    super.initState();
    _filtered = widget.customers;
    _searchCtrl.addListener(() {
      final q = _searchCtrl.text.trim().toLowerCase();
      setState(() {
        _filtered = q.isEmpty
            ? widget.customers
            : widget.customers
                .where((c) =>
                    c.name.toLowerCase().contains(q) ||
                    (c.phone?.contains(q) ?? false))
                .toList();
      });
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;
    return AnimatedPadding(
        duration: const Duration(milliseconds: 150),
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
            top: false,
            child: DraggableScrollableSheet(
              initialChildSize: 0.7,
              minChildSize: 0.4,
              maxChildSize: 0.9,
              expand: false,
              builder: (_, ctrl) => Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: c.surfaceBorder,
                        borderRadius: BorderRadius.circular(2)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 5),
                    child: TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      style: TextStyle(color: c.textPrimary, fontSize: 14),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: l10n.searchCustomerHint,
                        hintStyle: TextStyle(color: c.textSecondary),
                        prefixIcon: Icon(Icons.search_rounded,
                            size: 18, color: c.textSecondary),
                        filled: true,
                        fillColor: c.surfaceAlt,
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: c.inputBorder)),
                        focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: c.brand)),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _filtered.isEmpty
                        ? Center(
                            child: Text(l10n.noCustomersFoundInSearch,
                                style: TextStyle(color: c.textHint)))
                        : ListView.builder(
                            controller: ctrl,
                            itemCount: _filtered.length,
                            itemBuilder: (_, i) {
                              final cust = _filtered[i];
                              return ListTile(
                                contentPadding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                selected: cust.id != null &&
                                    cust.id == widget.selectedCustomerId,
                                leading: CustomerAvatar(
                                    customer: cust,
                                    size: 32,
                                    color: AppColors.primaryLight),
                                title: Text(cust.name,
                                    style: TextStyle(color: c.textPrimary)),
                                subtitle: cust.phone != null
                                    ? Text('+91 ${cust.phone}',
                                        style: TextStyle(
                                            color: c.textSecondary,
                                            fontSize: 12))
                                    : null,
                                trailing: cust.totalOutstanding > 0
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFF6B00)
                                              .withValues(alpha: 0.15),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          l10n.dueAmount(
                                              AppFormatters.formatCurrency(
                                                  cust.totalOutstanding)),
                                          style: const TextStyle(
                                              color: Color(0xFFFF8C00),
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600),
                                        ),
                                      )
                                    : null,
                                onTap: () => Navigator.pop(context, cust),
                              );
                            },
                          ),
                  ),
                ],
              ),
            )));
  }
}
