import '../../../l10n/l10n_extensions.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/injector.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/invoice.dart';
import '../../auth/repositories/shop_repository.dart';
import '../../billing/repositories/invoice_repository.dart';
import '../../customers/repositories/customer_repository.dart';
import '../../inventory/repositories/item_repository.dart';
import '../repositories/data_sync_repository.dart';
import '../repositories/record_sync_state_repository.dart';

/// Bills the cloud refused. They are safe on this device (stock, customer
/// balances and the bill itself are untouched); this screen is where the
/// owner sees *why* and resolves each one - never a silent drop.
/// Server codes meaning "plan's monthly invoice cap reached" (current server
/// sends MONTHLY_INVOICE_LIMIT_REACHED; the older fallback uses the other).
bool isQuotaConflict(String? code) =>
    code == 'MONTHLY_INVOICE_LIMIT_REACHED' || code == 'INVOICE_QUOTA_EXCEEDED';

class SyncIssuesScreen extends StatefulWidget {
  const SyncIssuesScreen({super.key});

  @override
  State<SyncIssuesScreen> createState() => _SyncIssuesScreenState();
}

class _SyncIssuesScreenState extends State<SyncIssuesScreen> {
  List<Invoice> _invoices = [];
  List<RecordSyncIssue> _records = [];
  final Map<String, String> _recordNames = {};
  int? _shopId;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final shop = await getIt<ShopRepository>().getShop();
    if (shop?.id == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final list = await getIt<InvoiceRepository>().getConflictInvoices(shop!.id!);
    final records = await RecordSyncStateRepository().listIssues();
    _recordNames.clear();
    for (final r in records) {
      final name = r.entity == 'item'
          ? (await getIt<ItemRepository>().getItemById(r.localId))?.name
          : (await getIt<CustomerRepository>().getCustomerById(r.localId))?.name;
      _recordNames['${r.entity}:${r.localId}'] = name ?? '(deleted record)';
    }
    if (!mounted) return;
    setState(() {
      _shopId = shop.id;
      _invoices = list;
      _records = records;
      _loading = false;
    });
  }

  Future<void> _syncAndReload() async {
    setState(() => _busy = true);
    final result = await getIt<DataSyncRepository>().syncNow();
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    final l10n = context.l10n;
    final msg = !result.success
        ? l10n.syncWaitingConnection
        : result.rejected.isEmpty
            ? l10n.syncFinished
            : l10n.syncSomeNeedReview;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _retry(Invoice inv) async {
    await getIt<InvoiceRepository>().retrySync(inv.id!);
    await _syncAndReload();
  }

  Future<void> _retryAll() async {
    if (_shopId == null) return;
    await getIt<InvoiceRepository>().retryAllConflicts(_shopId!);
    await _syncAndReload();
  }

  Future<void> _renumber(Invoice inv) async {
    await getIt<InvoiceRepository>().renumberAndRetry(inv.id!, _shopId!);
    await _syncAndReload();
  }

  String _title(Invoice inv) {
    switch (inv.syncErrorCode) {
      case 'MONTHLY_INVOICE_LIMIT_REACHED':
      case 'INVOICE_QUOTA_EXCEEDED':
        return context.l10n.syncMonthlyLimit;
      case 'DUPLICATE_INVOICE_NUMBER':
        return context.l10n.syncDuplicateBill;
      default:
        return context.l10n.syncRecordCorrection;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.syncIssuesTitle),
        actions: [
          if (_invoices.length > 1)
            TextButton(
              onPressed: _busy ? null : _retryAll,
              child: Text(context.l10n.syncRetryAll),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_invoices.isEmpty && _records.isEmpty)
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(context.l10n.syncNoIssues,
                        textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.warning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        context.l10n.syncPendingExplanation,
                        style: TextStyle(color: c.textPrimary, fontSize: 13),
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final inv in _invoices) _card(context, inv),
                    if (_records.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(context.l10n.syncRecordsNeedAttention,
                          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700, fontSize: 14)),
                      const SizedBox(height: 8),
                      for (final r in _records) _recordCard(context, r),
                    ],
                  ],
                ),
    );
  }

  Future<void> _fixRecord(RecordSyncIssue r) async {
    if (r.entity == 'item') {
      await context.push('/inventory/add', extra: r.localId);
    } else {
      final customer = await getIt<CustomerRepository>().getCustomerById(r.localId);
      if (customer == null || !mounted) return;
      await context.push('/customers/${r.localId}/edit', extra: customer);
    }
    await _load();
  }

  Future<void> _dismissRecord(RecordSyncIssue r) async {
    await RecordSyncStateRepository().clearIssues(r.entity, [r.localId]);
    await _load();
  }

  Widget _recordCard(BuildContext context, RecordSyncIssue r) {
    final c = context.colors;
    final name = _recordNames['${r.entity}:${r.localId}'] ?? '';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${r.entity == 'item' ? context.l10n.item : context.l10n.customers}: $name',
                style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 6),
            Text(r.isConflict ? context.l10n.syncRecordConflict : context.l10n.syncRecordCorrection,
                style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 2),
            Text(r.isConflict ? context.l10n.syncConflictReview : context.l10n.syncRejectedReview, style: TextStyle(color: c.textSecondary, fontSize: 12.5)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 4, children: [
              if (!r.isConflict)
                FilledButton(
                  onPressed: _busy ? null : () => _fixRecord(r),
                  child: Text(r.entity == 'item' ? context.l10n.editItem : context.l10n.editCustomer),
                ),
              OutlinedButton(
                onPressed: _busy ? null : () => _dismissRecord(r),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Invoice inv) {
    final c = context.colors;
    final code = inv.syncErrorCode;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(inv.invoiceNumber,
                      style: TextStyle(
                          color: c.textPrimary, fontWeight: FontWeight.w700, fontSize: 15)),
                ),
                Text(AppFormatters.formatCurrency(inv.grandTotal),
                    style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 2),
            Text('${inv.customerName} - ${AppFormatters.formatDate(inv.createdAt)}',
                style: TextStyle(color: c.textSecondary, fontSize: 12)),
            const SizedBox(height: 8),
            Text(_title(inv),
                style: const TextStyle(
                    color: AppColors.warning, fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 2),
            Text(context.l10n.syncBillRetryHint,
                style: TextStyle(color: c.textSecondary, fontSize: 12.5)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (code == 'DUPLICATE_INVOICE_NUMBER')
                  FilledButton(
                    onPressed: _busy ? null : () => _renumber(inv),
                    child: Text(context.l10n.syncRenumber),
                  ),
                if (isQuotaConflict(code))
                  FilledButton(
                    onPressed: _busy ? null : () => context.push('/profile/subscription'),
                    child: Text(context.l10n.upgradePlan),
                  ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _retry(inv),
                  child: Text(context.l10n.retry),
                ),
                TextButton(
                  onPressed: _busy ? null : () => context.push('/bills/${inv.id}'),
                  child: Text(context.l10n.syncViewBill),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
