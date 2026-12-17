import '../../sync/sync_events.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/constants.dart';
import '../../../core/di/injector.dart';
import '../../../shared/widgets/shop_logo_image.dart';
import '../../reports/repositories/report_repository.dart';
import '../../inventory/repositories/item_repository.dart';
import '../../customers/repositories/customer_repository.dart';
import '../../customers/customer_ledger.dart';
import '../../billing/repositories/invoice_repository.dart';
import '../../billing/repositories/payment_transaction_repository.dart';
import '../../auth/repositories/shop_repository.dart';
import '../../subscription/models/subscription_status.dart';
import '../../subscription/providers/subscription_provider.dart';
import '../../billing/screens/bill_status_chip.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../../shared/models/invoice.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with SyncRefreshMixin {
  @override
  void onSyncedDataChanged() => _loadData();

  int _shopId = 1;
  String _ownerName = '';
  String _shopName = '';
  String? _logoPath;
  String? _logoUrl;
  bool _isLoading = true;

  SalesSummary? _todaySummary;
  SalesSummary? _yesterdaySummary;
  int _todayBills = 0;
  double _todayCollections = 0;
  int _lowStockCount = 0;
  LedgerSummary _ledgerSummary =
      const LedgerSummary(totalDue: 0, dueCount: 0, totalAdvance: 0, advanceCount: 0);
  List<_ActivityEntry> _recentActivity = [];
  List<Invoice> _recentBills = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    _shopId = prefs.getInt(AppConstants.keyShopId) ?? 1;

    // Picks up whatever DataSyncRepository.syncNow() last wrote to the
    // subscription cache (manual sync, periodic background sync, etc.) —
    // that repository has no Riverpod ref of its own to push updates here.
    unawaited(ref.read(subscriptionProvider.notifier).reloadFromCache());

    final shop = await getIt<ShopRepository>().getShop();

    final reportRepo = getIt<ReportRepository>();
    final itemRepo = getIt<ItemRepository>();
    final customerRepo = getIt<CustomerRepository>();
    final invoiceRepo = getIt<InvoiceRepository>();
    final paymentRepo = getIt<PaymentTransactionRepository>();

    final today = await reportRepo.getTodaySummary(_shopId);
    final yesterday = await reportRepo.getYesterdaySummary(_shopId);
    final bills = await invoiceRepo.getTodayBillCount(_shopId);
    final collections = await paymentRepo.getTodayCollections(_shopId);
    final lowStock = await itemRepo.getLowStockItems(_shopId);
    final customers = await customerRepo.getAllCustomers(_shopId);
    final ledger = summarize(customers);

    // Recent Activity merges two existing event sources — new bills, and
    // standalone ledger movements that aren't just a bill's own payment
    // (see getRecentByShop's doc comment for why 'bill_payment' is left
    // out: it would just duplicate the bill's own "Bill created" entry).
    final customersById = {
      for (final c in customers)
        if (c.id != null) c.id!: c
    };
    final recentInvoices = await invoiceRepo.getInvoicesByShopWithItemCounts(_shopId, limit: 5);
    final recentTxns = await paymentRepo.getRecentByShop(
      _shopId,
      types: const ['outstanding_collection', 'advance_deposit', 'manual_credit', 'refund'],
      limit: 5,
    );
    final activity = <_ActivityEntry>[
      for (final inv in recentInvoices)
        _ActivityEntry(
          type: _ActivityType.billCreated,
          customerName: inv.customerName,
          amount: inv.grandTotal,
          createdAt: inv.createdAt,
        ),
      for (final txn in recentTxns)
        _ActivityEntry(
          type: switch (txn.type) {
            'manual_credit' => _ActivityType.creditGiven,
            'refund' => _ActivityType.paymentMade,
            _ => _ActivityType.paymentReceived,
          },
          customerName: customersById[txn.customerId]?.name,
          amount: txn.amount,
          createdAt: txn.createdAt,
        ),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    if (!mounted) return;
    setState(() {
      _ownerName = shop?.ownerName ?? '';
      _shopName = shop?.name ?? '';
      _logoPath = shop?.logoPath;
      _logoUrl = shop?.logoUrl;
      _todaySummary = today;
      _yesterdaySummary = yesterday;
      _todayBills = bills;
      _todayCollections = collections;
      _lowStockCount = lowStock.length;
      _ledgerSummary = ledger;
      // Bills now have their own tappable list above, so the activity feed
      // keeps only ledger movements (collections, advances, credit, refunds).
      _recentActivity = activity.where((a) => a.type != _ActivityType.billCreated).take(4).toList();
      _recentBills = recentInvoices.take(3).toList();
      _isLoading = false;
    });
  }

  double get _growthPercent {
    if (_yesterdaySummary == null || _yesterdaySummary!.totalSales == 0) return 0;
    return ((_todaySummary!.totalSales - _yesterdaySummary!.totalSales) / _yesterdaySummary!.totalSales) *
        100;
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        body: Center(child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary)),
      );
    }
    final plansCard = _buildPlansCard(ref.watch(subscriptionProvider));

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadData,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _buildHeader()),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    const SizedBox(height: 9),
                    _buildSalesCard(),
                    const SizedBox(height: 9),
                    _buildMetricsRow(),
                    const SizedBox(height: 9),
                    _buildMoneyAtGlance(),
                    if (plansCard != null) ...[
                      const SizedBox(height: 9),
                      plansCard,
                    ],
                    const SizedBox(height: 9),
                    _buildQuickActions(),
                    const SizedBox(height: 9),
                    _buildRecentBills(),
                    if (_recentActivity.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      _buildRecentActivity(),
                    ],
                    const SizedBox(height: 12),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    final c = context.colors;
    final l10n = context.l10n;
    final initial = _ownerName.isNotEmpty ? _ownerName[0].toUpperCase() : 'U';

    void openProfile() => context.push('/profile').then((_) => _loadData());

    Widget avatar(double size) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: c.brand.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: ClipOval(
            child: resolveShopLogoImage(
                  logoPath: _logoPath,
                  logoUrl: _logoUrl,
                  size: size,
                  errorBuilder: (_, __, ___) => Center(
                    child: Text(initial,
                        style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.bold, color: c.brand)),
                  ),
                ) ??
                Center(
                  child: Text(initial,
                      style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.bold, color: c.brand)),
                ),
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Shop name + brand tagline (the drawer that used to hold the
          // shop identity is gone; Profile is behind the avatar).
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _shopName.isNotEmpty ? _shopName : l10n.myShopFallback,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: c.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.appTagline,
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: Icon(Icons.notifications_outlined, color: c.textSecondary),
                onPressed: () => context.push('/notifications'),
                tooltip:
                    _lowStockCount > 0 ? l10n.lowStockBadge('$_lowStockCount') : l10n.notificationsTooltip,
              ),
              if (_lowStockCount > 0)
                Positioned(
                  top: 11,
                  right: 11,
                  child: IgnorePointer(
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: c.danger,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.surface, width: 1.5),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Semantics(
            label: l10n.openProfileTooltip,
            button: true,
            excludeSemantics: true,
            onTap: openProfile,
            child: TextButton(
              onPressed: openProfile,
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                foregroundColor: c.textPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  avatar(40),
                  const SizedBox(width: 4),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSalesCard() {
    final l10n = context.l10n;
    final growth = _growthPercent;
    final positive = growth >= 0;
    final growthColor = positive ? AppColors.successLight : AppColors.errorLight;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        color: const Color(0xFF542BF1),
        constraints: const BoxConstraints(minHeight: 144),
        child: Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            Positioned.fill(
              child: Image.asset(
                'assets/icon/banner.jpeg',
                alignment: AlignmentDirectional.centerEnd,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFF38208C),
                      const Color(0xFF38208C).withValues(alpha: 0.82),
                      const Color(0xFF38208C).withValues(alpha: 0),
                    ],
                    stops: const [0, 0.66, 0.78],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(
                  widthFactor: 0.69,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.homeHeroTagline,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 11, fontStyle: FontStyle.italic)),
                      const SizedBox(height: 3),
                      Text(l10n.todaysSales, style: const TextStyle(color: Colors.white, fontSize: 12)),
                      Text(AppFormatters.formatCurrency(_todaySummary?.totalSales ?? 0),
                          style: const TextStyle(
                              fontFamily: 'Poppins',
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(positive ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                              size: 13, color: growthColor),
                          const SizedBox(width: 4),
                          Flexible(
                              child: Text(
                            '${AppFormatters.formatGrowth(growth)} ${l10n.fromYesterday}',
                            style: TextStyle(fontSize: 11, color: growthColor, fontWeight: FontWeight.w600),
                          )),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricsRow() {
    final c = context.colors;
    final l10n = context.l10n;
    final reportsEnabled = ref.read(subscriptionProvider.notifier).isModuleEnabled('reports');
    return IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
          child: _MetricTile(
              title: l10n.bills,
              value: '$_todayBills',
              icon: Icons.receipt_rounded,
              color: c.info,
              onTap: () => context.push('/bills'))),
      const SizedBox(width: 6),
      Expanded(
          child: _MetricTile(
              title: l10n.collectionsLabel,
              value: AppFormatters.formatCurrencyCompact(_todayCollections),
              icon: Icons.account_balance_wallet_rounded,
              color: c.success,
              onTap: () => context.push('/customers'))),
      const SizedBox(width: 6),
      Expanded(
          child: _MetricTile(
              title: l10n.todaysProfit,
              value: AppFormatters.formatCurrencyCompact(_todaySummary?.totalProfit ?? 0),
              icon: Icons.trending_up_rounded,
              color: c.warning,
              locked: !reportsEnabled,
              onTap: reportsEnabled
                  ? () => context.push('/reports')
                  : () => _showUpgradeMessage(l10n.reports))),
    ]));
  }

  // ── Money at a Glance ─────────────────────────────────────────────────────

  Widget _buildMoneyAtGlance() {
    final c = context.colors;
    final l10n = context.l10n;
    final net = _ledgerSummary.totalDue - _ledgerSummary.totalAdvance;
    // Net Balance's own color/tag flips with its sign, so it never claims a
    // payable balance is a "Due Amount" (receivable) or vice-versa.
    final netIsReceivable = net >= 0;
    final settled = Money.toPaise(net) == 0;
    final netColor = netIsReceivable ? c.success : c.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading(l10n.moneyAtGlanceLabel, l10n.viewLedgerLabel, '/customers'),
          const SizedBox(height: 6),
          _stackOrRow(context, [
            _LedgerStat(
                label: l10n.toCollectLabel,
                value: AppFormatters.formatCurrencyCompact(_ledgerSummary.totalDue),
                color: c.success),
            _LedgerStat(
                label: l10n.toPayLabel,
                value: AppFormatters.formatCurrencyCompact(_ledgerSummary.totalAdvance),
                color: c.warning),
            _LedgerStat(
                label: l10n.netBalanceLabel,
                value: AppFormatters.formatCurrencyCompact(net.abs()),
                color: netColor,
                tag: settled
                    ? l10n.ledgerFilterSettled
                    : netIsReceivable
                        ? l10n.outstandingLabel
                        : l10n.inAdvanceLabel),
          ]),
        ],
      ),
    );
  }

  // ── Plans / Upgrade ───────────────────────────────────────────────────────

  Widget? _buildPlansCard(SubscriptionStatus? status) {
    if (status == null || status.shopStatus == 'SUSPENDED' || status.shopStatus == 'CANCELLED') {
      return null;
    }

    final c = context.colors;
    final l10n = context.l10n;
    final now = DateTime.now();
    final isTrial = status.subscriptionStatus == 'TRIAL';
    final end = (isTrial ? status.trialEndsAt : null) ?? status.endDate;
    final expired = status.subscriptionStatus == 'EXPIRED' ||
        ((isTrial || status.subscriptionStatus == 'ACTIVE') && end != null && !end.isAfter(now));
    final days =
        end == null ? null : (end.difference(now).inMicroseconds / Duration.microsecondsPerDay).ceil();

    // These reminder windows only affect what Home displays.
    const trialReminderDays = 3;
    const renewalReminderDays = 7;
    final (title, detail, action) = switch (status) {
      _ when expired && (isTrial || (status.planName != null && status.planName != 'Basic')) => (
          l10n.homePlanExpired,
          null,
          l10n.homeRenewPlan
        ),
      _ when isTrial && days != null && days > 0 => (
          l10n.planProTrial,
          l10n.homePlanTimeRemaining(days),
          days <= trialReminderDays ? l10n.homeUpgradeNow : l10n.homeViewBenefits,
        ),
      _
          when status.subscriptionStatus == 'ACTIVE' &&
              status.effectivePlanName != null &&
              !status.isOnBasicPlan &&
              days != null &&
              days > 0 &&
              days <= renewalReminderDays =>
        (
          l10n.homePlanEndingSoon,
          l10n.homePlanTimeRemaining(days),
          l10n.homeRenewPlan,
        ),
      _ when !isTrial && status.isOnBasicPlan => (l10n.upgradeToProTitle, null, l10n.viewPlansLabel),
      _ => (null, null, null),
    };
    if (title == null || action == null) return null;

    return InkWell(
      onTap: () => context.push('/profile/subscription'),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: c.brand.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.brand.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Icon(Icons.workspace_premium_rounded, color: c.brand, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(color: c.textPrimary, fontSize: 12, fontWeight: FontWeight.w700)),
                  if (detail != null) Text(detail, style: TextStyle(color: c.textSecondary, fontSize: 11)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(action,
                  textAlign: TextAlign.end,
                  style: TextStyle(color: c.brand, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 2),
            Icon(Icons.arrow_forward_rounded, size: 14, color: c.brand),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentActivity() {
    final c = context.colors;
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading(l10n.recentActivityLabel, l10n.viewAll, '/customers'),
          if (_recentActivity.isEmpty) ...[
            const SizedBox(height: 16),
            Center(
              child: Column(children: [
                Icon(Icons.history_rounded, size: 36, color: c.textSecondary),
                const SizedBox(height: 6),
                Text(l10n.noRecentActivityYet, style: TextStyle(color: c.textSecondary, fontSize: 13)),
              ]),
            ),
            const SizedBox(height: 6),
          ] else
            ...(_recentActivity.asMap().entries.map((entry) => _ActivityTile(
                  entry: entry.value,
                  showDivider: entry.key > 0,
                ))),
        ],
      ),
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Widget _sectionHeading(String title, String action, String route) {
    final c = context.colors;
    return Row(
      children: [
        Expanded(
          child: Text(title,
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              )),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => context.push(route),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsetsDirectional.only(start: 4),
                foregroundColor: c.brand,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                      child: Text(action,
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                  const SizedBox(width: 3),
                  const Icon(Icons.arrow_forward_rounded, size: 14),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Stack the ledger figures when larger text needs the card width.
  Widget _stackOrRow(BuildContext context, List<Widget> stats) {
    final c = context.colors;
    final large = MediaQuery.textScalerOf(context).scale(10) > 14;
    if (large) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < stats.length; i++) ...[
            if (i > 0) Divider(height: 8, color: c.divider),
            stats[i],
          ],
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < stats.length; i++) ...[
          if (i > 0) Container(width: 1, color: c.divider, margin: const EdgeInsets.symmetric(horizontal: 5)),
          Expanded(child: stats[i]),
        ],
      ]),
    );
  }

  // ── Recent bills ──────────────────────────────────────────────────────────

  Widget _buildRecentBills() {
    final c = context.colors;
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading(l10n.homeRecentBillsTitle, l10n.viewAll, '/bills'),
          if (_recentBills.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(l10n.homeNoRecentBills,
                  style: TextStyle(color: c.textSecondary, fontSize: 14, height: 1.4)),
            )
          else
            for (var i = 0; i < _recentBills.length; i++)
              _RecentBillTile(invoice: _recentBills[i], showDivider: i > 0),
        ],
      ),
    );
  }

  // ── Quick Actions ─────────────────────────────────────────────────────────
  //
  // Bills, Items and
  // Customers are in the bottom bar; Profile is the avatar. What remains here
  // is everything that used to be reachable only via the drawer or the old
  // 6-tile grid: Add Item, Reports and AI Manager.

  Widget _buildQuickActions() {
    final c = context.colors;
    final l10n = context.l10n;
    ref.watch(subscriptionProvider); // rebuild this section when status changes
    final subscription = ref.read(subscriptionProvider.notifier);

    Widget gated({
      required String moduleKey,
      required String label,
      required String subtitle,
      required IconData icon,
      required VoidCallback onTap,
    }) {
      final enabled = subscription.isModuleEnabled(moduleKey);
      return Expanded(
        child: _QuickAction(
          icon: icon,
          label: label,
          subtitle: subtitle,
          enabled: enabled,
          onTap: enabled ? onTap : () => _showUpgradeMessage(label),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.quickActions,
            style: TextStyle(
                fontFamily: 'Poppins', fontSize: 14, fontWeight: FontWeight.w600, color: c.textPrimary)),
        const SizedBox(height: 4),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              gated(
                  moduleKey: 'inventory',
                  icon: Icons.add_box_rounded,
                  label: l10n.addItem,
                  subtitle: l10n.homeQuickAddItemHint,
                  onTap: () => context.push('/inventory/add')),
              const SizedBox(width: 10),
              gated(
                  moduleKey: 'reports',
                  icon: Icons.bar_chart_rounded,
                  label: l10n.reports,
                  subtitle: l10n.homeQuickReportsHint,
                  onTap: () => context.push('/reports')),
              const SizedBox(width: 10),
              gated(
                  moduleKey: 'ai_manager',
                  icon: Icons.smart_toy_rounded,
                  label: l10n.aiManager,
                  subtitle: l10n.homeQuickAiHint,
                  onTap: () => context.push('/ai-manager')),
            ],
          ),
        ),
      ],
    );
  }

  void _showUpgradeMessage(String moduleLabel) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.l10n.upgradeToUnlock(moduleLabel)),
        backgroundColor: context.colors.danger,
        // A snackbar with an action stays until dismissed unless told not to.
        persist: false,
        action: SnackBarAction(
          label: context.l10n.viewPlansLabel,
          onPressed: () => context.push('/profile/subscription'),
        ),
      ),
    );
  }
}

// ── Ledger Stat (Money at a Glance) ─────────────────────────────────────────

class _LedgerStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  // Small colored word under the value — only Net Balance uses this, to say
  // whether that balance is currently receivable ("Due Amount") or payable
  // ("In Advance") instead of one ambiguous "Outstanding" for either case.
  final String? tag;
  const _LedgerStat({required this.label, required this.value, required this.color, this.tag});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: c.textSecondary, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(value,
            style: TextStyle(fontFamily: 'Poppins', fontSize: 15, fontWeight: FontWeight.bold, color: color),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
        if (tag != null) ...[
          const SizedBox(height: 2),
          Text(tag!, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
        ],
      ],
    );
  }
}

// ── Recent Activity ──────────────────────────────────────────────────────────
//
// Merges two existing event sources — new bills, and standalone ledger
// movements (collections against a due, advance deposits, "You Gave"
// credit entries) — into one chronological feed, in place of the old
// bills-only "Recent Bills" list. See _HomeScreenState._loadData for how
// the list is built and which payment_transaction types are included.

enum _ActivityType { billCreated, paymentReceived, creditGiven, paymentMade }

class _ActivityEntry {
  final _ActivityType type;
  final String? customerName;
  final double amount;
  final DateTime createdAt;
  const _ActivityEntry({
    required this.type,
    required this.customerName,
    required this.amount,
    required this.createdAt,
  });
}

class _ActivityTile extends StatelessWidget {
  final _ActivityEntry entry;
  final bool showDivider;
  const _ActivityTile({required this.entry, required this.showDivider});

  String _formatTime(DateTime dt, String todayLabel) {
    final now = DateTime.now();
    final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour < 12 ? 'AM' : 'PM';
    if (isToday) return '$todayLabel, $h:$m $ampm';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day}, $h:$m $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;

    final String label;
    final IconData icon;
    final Color color;
    final bool isPositive;
    switch (entry.type) {
      case _ActivityType.paymentReceived:
        label = l10n.activityPaymentReceived;
        icon = Icons.arrow_upward_rounded;
        color = c.success;
        isPositive = true;
      case _ActivityType.billCreated:
        label = l10n.activityBillCreated;
        icon = Icons.receipt_rounded;
        color = AppColors.primaryLight;
        isPositive = true;
      case _ActivityType.creditGiven:
        label = l10n.activityCreditGiven;
        icon = Icons.arrow_outward_rounded;
        color = c.warning;
        isPositive = false;
      case _ActivityType.paymentMade:
        label = l10n.activityPaymentMade;
        icon = Icons.keyboard_return_rounded;
        color = c.danger;
        isPositive = false;
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration:
          showDivider ? BoxDecoration(border: Border(top: BorderSide(color: c.divider, width: 1))) : null,
      child: Row(children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: TextStyle(color: c.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(
              '${entry.customerName ?? l10n.walkInCustomer} · ${_formatTime(entry.createdAt, l10n.today)}',
              style: TextStyle(color: c.textSecondary, fontSize: 11.5),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
        const SizedBox(width: 8),
        Text(
          '${isPositive ? '+' : '-'}${AppFormatters.formatCurrency(entry.amount)}',
          style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.bold),
        ),
      ]),
    );
  }
}

// ── Metric Tile ───────────────────────────────────────────────────────────────

class _MetricTile extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;
  final bool locked;
  const _MetricTile({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
    this.onTap,
    this.locked = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.surfaceBorder),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 17, color: color),
              ),
              if (onTap != null)
                Icon(locked ? Icons.lock_rounded : Icons.chevron_right_rounded,
                    size: 16, color: c.textHint),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                maxLines: 1,
                style: TextStyle(
                    fontFamily: 'Poppins', fontSize: 16, fontWeight: FontWeight.bold, color: c.textPrimary)),
          ),
          const SizedBox(height: 1),
          Text(title, style: TextStyle(fontSize: 12, color: c.textSecondary)),
        ]),
      ),
    );
  }
}

// ── Quick Action ──────────────────────────────────────────────────────────────

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;
  final bool enabled;
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: '$label. $subtitle',
      hint: enabled ? null : context.l10n.upgradeToUnlock(label),
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Opacity(
          opacity: enabled ? 1.0 : 0.5,
          child: Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.surfaceBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: c.surfaceAlt,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(icon, size: 18, color: c.brand),
                    ),
                    if (!enabled) Icon(Icons.lock_rounded, size: 16, color: c.textSecondary),
                  ],
                ),
                const SizedBox(height: 6),
                Text(label,
                    style: TextStyle(fontSize: 13, color: c.textPrimary, fontWeight: FontWeight.w700),
                    softWrap: true),
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(fontSize: 12, color: c.textSecondary), softWrap: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Recent bill row ──────────────────────────────────────────────────────────

class _RecentBillTile extends StatelessWidget {
  final Invoice invoice;
  final bool showDivider;
  const _RecentBillTile({required this.invoice, required this.showDivider});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;
    final name = invoice.customerId == null ? l10n.walkInCustomer : invoice.customerName;

    final dt = invoice.createdAt;
    final time = TimeOfDay.fromDateTime(dt).format(context);
    final id = invoice.id;
    return InkWell(
      onTap: id == null ? null : () => context.push('/bills/$id'),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: showDivider ? BoxDecoration(border: Border(top: BorderSide(color: c.divider))) : null,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(time, style: TextStyle(color: c.textSecondary, fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    AppFormatters.formatCurrency(invoice.grandTotal),
                    textAlign: TextAlign.end,
                    style: TextStyle(color: c.textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  BillStatusChip(invoice: invoice),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
