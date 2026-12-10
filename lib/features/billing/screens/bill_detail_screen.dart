import 'package:flutter/material.dart';

import '../../../core/di/injector.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/money.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/invoice.dart';
import '../../customers/repositories/customer_repository.dart';
import '../repositories/invoice_repository.dart';
import 'bill_status_chip.dart';
import 'invoice_preview_screen.dart';

typedef _FinancialEvent = ({
  String type,
  DateTime at,
  double? amount,
  String? mode,
});

class BillDetailScreen extends StatefulWidget {
  final int invoiceId;
  const BillDetailScreen({super.key, required this.invoiceId});

  @override
  State<BillDetailScreen> createState() => _BillDetailScreenState();
}

class _BillDetailScreenState extends State<BillDetailScreen> {
  Invoice? _invoice;
  Customer? _customer;
  List<_FinancialEvent> _events = [];
  bool _loading = true;
  bool _failed = false;
  bool _changing = false;

  InvoiceRepository get _repository => getIt<InvoiceRepository>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final invoice = await _repository.getInvoiceById(widget.invoiceId);
      final events = invoice == null
          ? <_FinancialEvent>[]
          : await _repository.getFinancialEvents(widget.invoiceId);
      final customerId = invoice?.customerId;
      final customer = customerId == null
          ? null
          : await getIt<CustomerRepository>().getCustomerById(customerId);
      if (!mounted) return;
      setState(() {
        _invoice = invoice;
        _events = events;
        _customer = customer;
        _failed = false;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  String _amount(double? value) => value == null
      ? context.l10n.billHistoryUnknown
      : AppFormatters.formatCurrency(value);

  String _customerName(Invoice invoice) => invoice.customerId == null
      ? context.l10n.walkInCustomer
      : invoice.customerName;

  void _preview(Invoice invoice) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => InvoicePreviewScreen(showSavedPdf: true, invoiceData: {
        'invoiceNumber': invoice.invoiceNumber,
        'invoiceItems': invoice.items,
        'invoiceDate': invoice.createdAt,
        'shopId': invoice.shopId,
        'customer': _customer,
        'subtotal': invoice.subtotal,
        'gstAmount': invoice.gstAmount,
        'discountAmount': invoice.discountAmount,
        'discountType': invoice.discountType,
        'discountValue': invoice.discountValue,
        'grandTotal': invoice.grandTotal,
        'previousDue': invoice.previousDue,
        'pendingAmount': invoice.pendingAmount,
        'paymentMode': invoice.paymentMode,
        'status': invoice.status,
      }),
    ));
  }

  Future<void> _change(Future<void> Function() action) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      await action();
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.billChangeFailed)),
        );
      }
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  Future<void> _cancel(Invoice invoice) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(l10n.billCancelPrompt),
        content:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(invoice.invoiceNumber),
          Text(_customerName(invoice)),
          Text(_amount(invoice.grandTotal)),
          const SizedBox(height: 12),
          Text(l10n.billCancelEffects),
          if (invoice.items.any((item) => item.remainingQuantity > 0)) ...[
            _ReversalImpact(invoice: invoice, reversals: {
              for (final item in invoice.items)
                if (item.id != null && item.remainingQuantity > 0)
                  item.id!: item.remainingQuantity,
            }),
          ],
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.billKeepAction),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.billCancelAction),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _change(() => _repository.voidInvoice(widget.invoiceId));
    }
  }

  Future<void> _returnItems(Invoice invoice) async {
    final returns = await showModalBottomSheet<Map<int, int>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ReturnItemsSheet(invoice: invoice),
    );
    if (mounted && returns != null && returns.isNotEmpty) {
      await _change(() => _repository.returnItems(widget.invoiceId, returns));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final invoice = _invoice;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.billDetail)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
              ? Center(
                  child: TextButton(
                  onPressed: _load,
                  child: Text('${l10n.billHistoryFailed} ${l10n.retry}'),
                ))
              : invoice == null
                  ? Center(child: Text(l10n.billNotFound))
                  : SafeArea(
                      child: ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Text(invoice.invoiceNumber,
                            style: Theme.of(context).textTheme.headlineSmall),
                        Text(_customerName(invoice)),
                        Text(AppFormatters.formatDate(invoice.createdAt)),
                        const SizedBox(height: 8),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: BillStatusChip(invoice: invoice),
                        ),
                        if (_changing) const LinearProgressIndicator(),
                        const SizedBox(height: 12),
                        _summary(invoice),
                        const SizedBox(height: 12),
                        _Section(title: l10n.billItemsHeading, children: [
                          for (final item in invoice.items)
                            _ValueRow(
                              label: '${item.itemName} × ${item.quantity}',
                              value: _amount(item.lineTotal),
                            ),
                        ]),
                        const SizedBox(height: 12),
                        _history(invoice),
                        const SizedBox(height: 12),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          FilledButton.icon(
                            onPressed:
                                _changing ? null : () => _preview(invoice),
                            icon: const Icon(Icons.receipt_long),
                            label: Text(l10n.invoicePreview),
                          ),
                          if (invoice.status != 'cancelled') ...[
                            if (invoice.items
                                .any((item) => item.remainingQuantity > 0))
                              OutlinedButton(
                                onPressed: _changing
                                    ? null
                                    : () => _returnItems(invoice),
                                child: Text(l10n.billReturnItems),
                              ),
                            OutlinedButton(
                              onPressed:
                                  _changing ? null : () => _cancel(invoice),
                              child: Text(l10n.billCancelAction),
                            ),
                          ],
                        ]),
                      ],
                    )),
    );
  }

  Widget _summary(Invoice invoice) {
    final l10n = context.l10n;
    final reversed = invoice.status == 'cancelled' ||
        invoice.items.any((item) => item.returnedQuantity > 0);
    final original =
        invoice.originalGrandTotal ?? (reversed ? null : invoice.grandTotal);
    final atCheckout = _events.where((event) =>
        event.type == 'bill_payment' || event.type == 'advance_used');
    final advances = _events.where((event) => event.type == 'advance_used');
    final voidRecorded = _events.any((event) => event.type == 'void');
    final fullReturn = invoice.returnState == 'returned';
    final returned = !reversed
        ? 0.0
        : original != null &&
                (fullReturn || (invoice.status != 'cancelled' && !voidRecorded))
            ? Money.round2(original - invoice.grandTotal)
            : null;

    final originalPayment = atCheckout.isNotEmpty
        ? Money.round2(
            atCheckout.fold<double>(0, (sum, row) => sum + row.amount!))
        : invoice.customerId == null
            ? invoice.originalReceivedAmount ??
                (reversed ? null : invoice.receivedAmount)
            : null;

    return _Section(title: l10n.billFinancialSummary, children: [
      _ValueRow(
        label: l10n.billOriginalAmount,
        value: _amount(original),
        strikeThrough: original != null && invoice.status == 'cancelled',
      ),
      _ValueRow(
          label: l10n.billOriginalPayment, value: _amount(originalPayment)),
      _ValueRow(label: l10n.billReturnedValue, value: _amount(returned)),
      _ValueRow(
          label: l10n.billRefunds,
          value: _amount(
            reversed &&
                    invoice.originalGrandTotal == null &&
                    invoice.refundedAmount == 0
                ? null
                : invoice.refundedAmount,
          )),
      _ValueRow(
          label: l10n.billAdvanceUsed,
          value: _amount(
            advances.isEmpty && invoice.customerId != null
                ? null
                : Money.round2(
                    advances.fold<double>(0, (sum, row) => sum + row.amount!)),
          )),
      const Divider(),
      _ValueRow(label: l10n.billNetSales, value: _amount(invoice.grandTotal)),
      _ValueRow(
          label: l10n.billRetainedPayment,
          value: _amount(invoice.receivedAmount)),
      _ValueRow(
          label: l10n.billOutstanding, value: _amount(invoice.pendingAmount)),
    ]);
  }

  Widget _history(Invoice invoice) {
    final l10n = context.l10n;
    return _Section(title: l10n.billHistory, children: [
      _ValueRow(
        label: l10n.billCreatedEvent,
        value: _date(invoice.createdAt),
      ),
      if (invoice.customerId == null &&
          (invoice.originalReceivedAmount ??
                  (invoice.items.any((item) => item.returnedQuantity > 0) ||
                          invoice.status == 'cancelled'
                      ? 0
                      : invoice.receivedAmount)) >
              0)
        _ValueRow(
          label:
              '${l10n.billPaymentEvent} · ${localizedPaymentMode(l10n, invoice.paymentMode)}',
          value:
              _amount(invoice.originalReceivedAmount ?? invoice.receivedAmount),
        ),
      for (final event in _events)
        _ValueRow(
          label: switch (event.type) {
            'return' => l10n.billReturnedEvent,
            'void' => l10n.billCancelledEvent,
            'refund' => l10n.billRefundEvent,
            'advance_used' => l10n.billAdvanceUsed,
            _ =>
              '${l10n.billPaymentEvent} · ${localizedPaymentMode(l10n, event.mode ?? '')}',
          },
          value: [
            if (event.amount != null) _amount(event.amount),
            _date(event.at),
          ].join(' · '),
        ),
      if (invoice.status == 'cancelled' &&
          invoice.returnState != 'returned' &&
          !_events.any((event) => event.type == 'void'))
        _ValueRow(
            label: l10n.billCancelledEvent, value: l10n.billHistoryUnknown),
    ]);
  }

  String _date(DateTime date) {
    final local = date.toLocal();
    final material = MaterialLocalizations.of(context);
    return '${material.formatMediumDate(local)} · ${TimeOfDay.fromDateTime(local).format(context)}';
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _Section({required this.title, required this.children});

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
                header: true,
                child: Text(title,
                    style: Theme.of(context).textTheme.titleMedium)),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );
}

class _ValueRow extends StatelessWidget {
  final String label;
  final String value;
  final bool strikeThrough;

  const _ValueRow({
    required this.label,
    required this.value,
    this.strikeThrough = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: LayoutBuilder(builder: (context, constraints) {
          final large = MediaQuery.textScalerOf(context).scale(14) >= 21;
          final style = strikeThrough
              ? const TextStyle(decoration: TextDecoration.lineThrough)
              : null;
          return large || constraints.maxWidth < 240
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(label), Text(value, style: style)])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(label)),
                  const SizedBox(width: 12),
                  Flexible(child: Text(value, style: style, textAlign: TextAlign.end)),
                ]);
        }),
      );
}

class _ReversalImpact extends StatelessWidget {
  final Invoice invoice;
  final Map<int, int> reversals;

  const _ReversalImpact({required this.invoice, required this.reversals});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final newTotal = InvoiceRepository.reversalTotals(
      invoice,
      invoice.items,
      reversals,
    ).grandTotal;
    final paid = Money.toPaise(invoice.receivedAmount);
    final refund = (paid - newTotal).clamp(0, paid);
    final pending = (newTotal - paid).clamp(0, newTotal);
    String amount(int paise) =>
        AppFormatters.formatCurrency(Money.fromPaise(paise));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _ValueRow(label: l10n.billPreviewTotal, value: amount(newTotal)),
      _ValueRow(label: l10n.billPreviewDue, value: amount(pending)),
      _ValueRow(label: l10n.billPreviewRefund, value: amount(refund)),
      if (refund > 0)
        Text(invoice.customerId == null
            ? l10n.billWalkInRefundNotice
            : l10n.billRefundAdvanceNotice),
    ]);
  }
}

class _ReturnItemsSheet extends StatefulWidget {
  final Invoice invoice;
  const _ReturnItemsSheet({required this.invoice});

  @override
  State<_ReturnItemsSheet> createState() => _ReturnItemsSheetState();
}

class _ReturnItemsSheetState extends State<_ReturnItemsSheet> {
  final _quantities = <int, int>{};

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
        child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      children: [
        Semantics(
            header: true,
            child: Text(l10n.billReturnItems,
                style: Theme.of(context).textTheme.titleLarge)),
        for (final item in widget.invoice.items)
          if (item.id != null && item.remainingQuantity > 0) ...[
            Text(item.itemName),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              IconButton(
                tooltip: l10n.qtyDecreaseLabel(item.itemName),
                onPressed: (_quantities[item.id] ?? 0) == 0
                    ? null
                    : () {
                        setState(() =>
                            _quantities[item.id!] = _quantities[item.id]! - 1);
                      },
                icon: const Icon(Icons.remove),
              ),
              Text('${_quantities[item.id] ?? 0} / ${item.remainingQuantity}'),
              IconButton(
                tooltip: l10n.qtyIncreaseLabel(item.itemName),
                onPressed: (_quantities[item.id] ?? 0) >= item.remainingQuantity
                    ? null
                    : () {
                        setState(() => _quantities[item.id!] =
                            (_quantities[item.id] ?? 0) + 1);
                      },
                icon: const Icon(Icons.add),
              ),
            ]),
          ],
        if (_quantities.values.any((qty) => qty > 0))
          _ReversalImpact(invoice: widget.invoice, reversals: _quantities),
        FilledButton(
          onPressed: _quantities.values.any((qty) => qty > 0)
              ? () => Navigator.pop(context, Map<int, int>.of(_quantities))
              : null,
          child: Text(l10n.billReturnItems),
        ),
      ],
    ));
  }
}
