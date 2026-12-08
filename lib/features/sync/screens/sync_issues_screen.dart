import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/injector.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/invoice.dart';
import '../../auth/repositories/shop_repository.dart';
import '../../billing/repositories/invoice_repository.dart';
import '../repositories/data_sync_repository.dart';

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
    if (!mounted) return;
    setState(() {
      _shopId = shop.id;
      _invoices = list;
      _loading = false;
    });
  }

  Future<void> _syncAndReload(String okMessage) async {
    setState(() => _busy = true);
    final result = await getIt<DataSyncRepository>().syncNow();
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    final msg = !result.success
        ? 'Could not reach the cloud - the bill is queued and will retry automatically.'
        : result.rejected.isEmpty
            ? okMessage
            : 'Still not accepted: ${result.rejected.first.message}';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _retry(Invoice inv) async {
    await getIt<InvoiceRepository>().retrySync(inv.id!);
    await _syncAndReload('${inv.invoiceNumber} synced to the cloud');
  }

  Future<void> _retryAll() async {
    if (_shopId == null) return;
    await getIt<InvoiceRepository>().retryAllConflicts(_shopId!);
    await _syncAndReload('All bills synced to the cloud');
  }

  Future<void> _renumber(Invoice inv) async {
    final n = await getIt<InvoiceRepository>().renumberAndRetry(inv.id!, _shopId!);
    await _syncAndReload('Renumbered to $n and synced');
  }

  String _title(Invoice inv) {
    switch (inv.syncErrorCode) {
      case 'MONTHLY_INVOICE_LIMIT_REACHED':
      case 'INVOICE_QUOTA_EXCEEDED':
        return 'Monthly limit reached';
      case 'DUPLICATE_INVOICE_NUMBER':
        return 'Invoice number already used';
      default:
        return 'Needs correction';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sync issues'),
        actions: [
          if (_invoices.length > 1)
            TextButton(
              onPressed: _busy ? null : _retryAll,
              child: const Text('Retry all'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _invoices.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('No sync issues - every bill is in the cloud.',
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
                        'These bills are saved on this phone and counted in your '
                        'stock and customer balances, but the cloud has not accepted '
                        'them yet. Nothing has been deleted.',
                        style: TextStyle(color: c.textPrimary, fontSize: 13),
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final inv in _invoices) _card(context, inv),
                  ],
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
            Text(inv.syncErrorMessage ?? 'The server did not accept this bill.',
                style: TextStyle(color: c.textSecondary, fontSize: 12.5)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (code == 'DUPLICATE_INVOICE_NUMBER')
                  FilledButton(
                    onPressed: _busy ? null : () => _renumber(inv),
                    child: const Text('Renumber & retry'),
                  ),
                if (isQuotaConflict(code))
                  FilledButton(
                    onPressed: _busy ? null : () => context.push('/profile/subscription'),
                    child: const Text('Upgrade plan'),
                  ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _retry(inv),
                  child: const Text('Retry'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => context.push('/bills/${inv.id}'),
                  child: const Text('View bill'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
