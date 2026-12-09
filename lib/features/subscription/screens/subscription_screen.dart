import '../../../core/utils/formatters.dart';
import '../../../core/utils/network_error.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/di/injector.dart';
import '../../auth/repositories/shop_repository.dart';
import '../../billing/repositories/invoice_repository.dart';
import '../../sync/repositories/data_sync_repository.dart';
import '../../members/repositories/member_repository.dart';
import '../models/plan.dart';
import '../models/payment_claim.dart';
import '../models/usage_stat.dart';
import '../models/subscription_status.dart';
import '../providers/subscription_provider.dart';
import '../repositories/subscription_repository.dart';
import '../../../l10n/l10n_extensions.dart';
import '../services/upi_payment_service.dart';

const _moduleLabels = {
  'billing': 'Voice & manual billing',
  'inventory': 'Inventory management',
  'customers': 'Customer records',
  'reports': 'Sales reports',
  'ai_manager': 'AI Manager',
  'printer': 'Receipt printing',
  'notifications': 'In-app notifications',
};

class SubscriptionScreen extends ConsumerStatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  ConsumerState<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends ConsumerState<SubscriptionScreen> {
  bool _loading = true;
  String? _loadError;
  String? _loadErrorDetail;
  List<Plan> _plans = [];
  List<PaymentClaim> _claims = [];
  UsageStat? _invoiceUsage;
  UsageStat? _staffUsage;

  // Which plan a Pay/Switch action is currently in flight for — disables
  // just that button rather than the whole screen, and doubles as a guard
  // against a double-tap starting two payment claims for the same plan.
  String? _actingOnPlanId;
  bool _startingTrial = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
      _loadErrorDetail = null;
    });
    final repo = getIt<SubscriptionRepository>();
    try {
      // Sequential, not Future.wait — three requests landing on Render's
      // free-tier instance in the same instant was reproducibly enough load
      // to make some of them fail outright (confirmed via on-device logs:
      // one sibling got a clean 200 while another got back a generic
      // server-level failure, all fired within the same millisecond). One
      // at a time costs a bit of latency but is what the backend can
      // actually handle reliably.
      final plans = await repo.listPlans();
      final claims = await repo.listMyPaymentClaims();
      // The server counts only invoices that have been synced to it, and
      // auto-sync runs hourly — so push pending invoices first, otherwise
      // freshly created invoices show as 0 used. Best-effort (never throws).
      await getIt<DataSyncRepository>().syncNow();
      var invoiceUsage = await repo.getInvoiceUsage();
      // If sync couldn't complete (offline/failed), the local count is the
      // more accurate lower bound; never show less than what exists locally.
      try {
        final shop = await getIt<ShopRepository>().getShop();
        if (shop?.id != null) {
          final local = await getIt<InvoiceRepository>().countInvoicesThisMonth(shop!.id!);
          if (local > invoiceUsage.used) {
            invoiceUsage = UsageStat(
                used: local, limit: invoiceUsage.limit, unlimited: invoiceUsage.unlimited);
          }
        }
      } catch (e) {
        debugPrint('[SubscriptionScreen] local invoice count failed (non-fatal): $e');
      }
      // Staff usage comes from a different repository (the User-token/
      // membership system, not the legacy Shop-token this screen's other
      // calls use) — a shop that's never been through that system (never
      // invited/accepted anyone) has no user session at all, so this is
      // best-effort and simply shows no staff usage rather than failing
      // the whole screen's load.
      UsageStat? staffUsage;
      try {
        staffUsage = await getIt<MemberRepository>().getStaffQuota();
      } catch (e) {
        debugPrint('[SubscriptionScreen] getStaffQuota failed (non-fatal): $e');
      }
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _claims = claims;
        _invoiceUsage = invoiceUsage;
        _staffUsage = staffUsage;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // UX-038: a not-linked account is a normal state, not a technical
        // fault — show a plain sentence and never the exception class name.
        final notLinked = e is NotLinkedToBackendException;
        _loadError = notLinked ? context.l10n.errNotLinked : friendlyNetworkError(e);
        _loadErrorDetail = notLinked ? null : technicalDetailForUi(e);
        _loading = false;
      });
    }
  }

  Future<void> _refreshStatusOnly() async {
    await ref.read(subscriptionProvider.notifier).refresh();
    await _load();
  }

  Future<void> _switchToFree(Plan plan) async {
    setState(() => _actingOnPlanId = plan.id);
    try {
      await getIt<SubscriptionRepository>().switchToFreePlan(plan.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Switched to ${plan.name}'),
        backgroundColor: AppColors.success,
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyNetworkError(e)),
        backgroundColor: AppColors.error,
      ));
    } finally {
      if (mounted) setState(() => _actingOnPlanId = null);
    }
  }

  Future<void> _startTrial() async {
    setState(() => _startingTrial = true);
    try {
      await getIt<SubscriptionRepository>().startTrial();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Your 14-day Pro trial has started'),
        backgroundColor: AppColors.success,
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyNetworkError(e)),
        backgroundColor: AppColors.error,
      ));
    } finally {
      if (mounted) setState(() => _startingTrial = false);
    }
  }

  /// Resolves the next time the app comes back to the foreground — used
  /// right after handing off to an external UPI app, since that's the only
  /// signal available (no payment-gateway callback) that the shopkeeper has
  /// finished with it, one way or another. Falls back to a timeout so a
  /// shopkeeper who switches to a different app entirely, rather than
  /// returning to VANI, doesn't leave the flow stuck waiting forever.
  Future<void> _waitForAppResume() {
    final completer = Completer<void>();
    late final AppLifecycleListener listener;
    listener = AppLifecycleListener(
      onResume: () {
        if (!completer.isCompleted) completer.complete();
      },
    );
    return completer.future
        .timeout(const Duration(minutes: 5), onTimeout: () {})
        .whenComplete(() => listener.dispose());
  }

  /// Explicit yes/no — the only honest way to gate a claim without a
  /// payment gateway to verify against. Defaults visually to "No" (outlined)
  /// so a reflexive tap doesn't accidentally claim an unpaid amount.
  Future<bool?> _confirmPaymentCompleted(Plan plan) {
    final c = context.colors;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Did the payment go through?', style: TextStyle(color: c.textPrimary)),
        content: Text(
          "Did you complete the ${AppFormatters.formatCurrency(plan.price)} payment for ${plan.name} "
          'in your UPI app?',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('No, cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Yes, I paid'),
          ),
        ],
      ),
    );
  }

  Future<void> _payForPlan(Plan plan) async {
    setState(() => _actingOnPlanId = plan.id);
    try {
      // Generated once per attempt and used for both the UPI transaction
      // note/ref and the payment-claim's idempotency key, so an admin can
      // match the two, and a retried submission for the same intended
      // payment (e.g. this call succeeding but the response getting lost)
      // reuses the same claim instead of creating a duplicate one.
      final reference = const Uuid().v4();

      try {
        await UpiPaymentService.launch(amount: plan.price, reference: reference);
      } on UpiPaymentException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$e'),
          backgroundColor: AppColors.error,
        ));
        return;
      }

      // launchUrl only confirms the UPI app opened — it resolves instantly,
      // before the shopkeeper has done anything inside it. Submitting a
      // claim right there meant "Payment submitted" could appear even if
      // they immediately backed out of the UPI app without paying anything.
      // Waiting for the app to actually resume (they've left the UPI app,
      // one way or another) and then asking explicitly is the only honest
      // way to gate this without a payment gateway to verify against.
      await _waitForAppResume();
      if (!mounted) return;
      final reallyPaid = await _confirmPaymentCompleted(plan);
      if (reallyPaid != true) return;

      // Still just a claim, not proof — see UpiPaymentService's doc comment
      // — so this starts PENDING and stays that way until an admin confirms
      // it against their own bank/UPI statement.
      await getIt<SubscriptionRepository>().submitPaymentClaim(
        planId: plan.id,
        reference: reference,
        amount: plan.price,
      );

      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: context.colors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Payment submitted', style: TextStyle(color: context.colors.textPrimary)),
          content: Text(
            "We've recorded your ${AppFormatters.formatCurrency(plan.price)} payment for ${plan.name}. "
            "It'll be verified and activated shortly — usually within a few hours. "
            'You can keep using the app in the meantime.',
            style: TextStyle(color: context.colors.textSecondary),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(friendlyNetworkError(e)),
        backgroundColor: AppColors.error,
      ));
    } finally {
      if (mounted) setState(() => _actingOnPlanId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final status = ref.watch(subscriptionProvider);
    final pendingClaim = _claims.where((claim) => claim.isPending).firstOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Subscription', style: TextStyle(fontWeight: FontWeight.w600)),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded),
          onPressed: () => context.pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _refreshStatusOnly,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.primaryLight))
          : _loadError != null
              ? _ErrorState(message: _loadError!, detail: _loadErrorDetail, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  color: AppColors.primaryLight,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _CurrentStatusCard(
                        status: status,
                        invoiceUsage: _invoiceUsage,
                        staffUsage: _staffUsage,
                        startingTrial: _startingTrial,
                        onStartTrial: _startTrial,
                      ),
                      if (pendingClaim != null) ...[
                        const SizedBox(height: 12),
                        _PendingClaimBanner(claim: pendingClaim),
                      ],
                      const SizedBox(height: 20),
                      Text('Plans',
                          style: TextStyle(
                              color: c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      for (final plan in _plans) ...[
                        _PlanCard(
                          plan: plan,
                          isCurrent: plan.name == status?.effectivePlanName,
                          busy: _actingOnPlanId == plan.id,
                          onAction: plan.isFree ? () => _switchToFree(plan) : () => _payForPlan(plan),
                        ),
                        const SizedBox(height: 12),
                      ],
                      const SizedBox(height: 8),
                      Center(
                        child: Text(
                          'Payments are verified manually after you pay via UPI — this can take '
                          'a few hours. Your current plan keeps working until then.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.textDisabled, fontSize: 11),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
    );
  }
}

class _CurrentStatusCard extends StatelessWidget {
  final SubscriptionStatus? status;
  final UsageStat? invoiceUsage;
  final UsageStat? staffUsage;
  final bool startingTrial;
  final VoidCallback onStartTrial;
  const _CurrentStatusCard({
    required this.status,
    required this.invoiceUsage,
    required this.staffUsage,
    required this.startingTrial,
    required this.onStartTrial,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.workspace_premium_rounded, color: AppColors.primaryLight, size: 28),
              const SizedBox(width: 10),
              Text(
                status?.effectivePlanName ?? 'Basic',
                style: TextStyle(color: c.textPrimary, fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              if (status?.shopStatus == 'SUSPENDED' || status?.shopStatus == 'CANCELLED')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: c.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(status!.shopStatus,
                      style: TextStyle(color: c.danger, fontSize: 11, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
          if (status?.endDate != null) ...[
            const SizedBox(height: 8),
            Text(
              'Renews / expires: ${_formatDate(status!.endDate!)}',
              style: TextStyle(color: c.textSecondary, fontSize: 12),
            ),
          ],
          if (invoiceUsage != null && !invoiceUsage!.unlimited) ...[
            const SizedBox(height: 14),
            _UsageBar(
              label: 'Invoices used this month',
              usage: invoiceUsage!,
              limitReachedMessage: 'Limit reached — upgrade for unlimited invoices.',
            ),
          ],
          if (staffUsage != null && !staffUsage!.unlimited && staffUsage!.limit == 0) ...[
            const SizedBox(height: 14),
            Text(
              'Staff management is available on the Pro plan.',
              style: TextStyle(color: c.textSecondary, fontSize: 12),
            ),
          ] else if (staffUsage != null && !staffUsage!.unlimited) ...[
            const SizedBox(height: 14),
            _UsageBar(
              label: 'Staff members used',
              usage: staffUsage!,
              limitReachedMessage: 'Limit reached — upgrade to invite more staff.',
            ),
          ],
          ..._trialSection(c),
        ],
      ),
    );
  }

  /// Exactly one of: an eligible shop's "try it free" offer, an in-force
  /// trial's countdown, or a just-expired trial's upsell — never more than
  /// one at once, and nothing at all for a shop that's already a paying
  /// Pro customer (trialUsed but no longer relevant to show).
  List<Widget> _trialSection(AppSemanticColors c) {
    final s = status;
    if (s == null) return const [];

    if (s.trialAvailable) {
      return [
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.primaryLight.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.primaryLight.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Try Pro Free for 14 Days',
                  style: TextStyle(color: c.textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                'Get unlimited invoices, Reports, AI Manager and all Pro features for 14 days.',
                style: TextStyle(color: c.textSecondary, fontSize: 12.5),
              ),
              const SizedBox(height: 4),
              Text(
                'This free Pro trial is available once per shop.',
                style: TextStyle(color: c.textHint, fontSize: 11),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton(
                  onPressed: startingTrial ? null : onStartTrial,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryLight,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: startingTrial
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : const Text('Start 14-Day Free Trial'),
                ),
              ),
            ],
          ),
        ),
      ];
    }

    if (s.trialEndsAt != null) {
      final daysRemaining = s.trialEndsAt!.difference(DateTime.now()).inDays.clamp(0, 14);
      return [
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.primaryLight.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              const Icon(Icons.hourglass_top_rounded, color: AppColors.primaryLight, size: 18),
              const SizedBox(width: 8),
              Text('Pro Trial', style: TextStyle(color: c.textPrimary, fontSize: 13, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text('$daysRemaining day${daysRemaining == 1 ? '' : 's'} remaining',
                  style: TextStyle(color: c.textSecondary, fontSize: 12.5)),
            ],
          ),
        ),
      ];
    }

    // trialUsed but neither available nor in force, and not currently a
    // paying Pro customer — the trial ran out and the shop is back on
    // Basic. A shop that trialed and then paid never reaches here (it's
    // simply the Pro plan card below, no reminder needed).
    if (s.trialUsed && s.effectivePlanName == 'Basic') {
      return [
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceBorder.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Your Pro trial has ended.',
                  style: TextStyle(color: c.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                "You're now on the Basic plan with a limited number of invoices per month. "
                'Upgrade to Pro for unlimited invoices and premium features.',
                style: TextStyle(color: c.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),
      ];
    }

    return const [];
  }

  String _formatDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
}

/// Generic usage-against-cap bar, reused for voice invoices, manual
/// invoices, and staff — the three usage stats this screen shows all share
/// the same {used, limit, unlimited} shape (see UsageStat), so this is
/// parametrized by label/message rather than duplicated three times.
class _UsageBar extends StatelessWidget {
  final String label;
  final UsageStat usage;
  final String limitReachedMessage;
  const _UsageBar({required this.label, required this.usage, required this.limitReachedMessage});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // A real limit of 0 (e.g. Basic's staff cap) must still show a full,
    // "at limit" bar rather than dividing by zero — clamping the divisor to
    // at least 1 only affects the bar's fill fraction, never the separate
    // nearLimit check below, which compares against the real limit.
    final limit = usage.limit ?? 1;
    final fraction = (usage.used / (limit == 0 ? 1 : limit)).clamp(0.0, 1.0);
    final nearLimit = usage.used >= (usage.limit ?? 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: TextStyle(color: c.textSecondary, fontSize: 12)),
            const Spacer(),
            Text(
              '${usage.used} / ${usage.limit}',
              style: TextStyle(
                  color: nearLimit ? c.danger : c.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            backgroundColor: c.surfaceBorder,
            valueColor: AlwaysStoppedAnimation(nearLimit ? c.danger : AppColors.primaryLight),
          ),
        ),
        if (nearLimit) ...[
          const SizedBox(height: 6),
          Text(limitReachedMessage, style: TextStyle(color: c.danger, fontSize: 11)),
        ],
      ],
    );
  }
}

class _PendingClaimBanner extends StatelessWidget {
  final PaymentClaim claim;
  const _PendingClaimBanner({required this.claim});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFF8C00).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFF8C00).withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.hourglass_top_rounded, color: Color(0xFFFF8C00), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Payment of ${AppFormatters.formatCurrency(claim.amount)} for ${claim.planName} is awaiting '
              'verification.',
              style: TextStyle(color: c.textPrimary, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final Plan plan;
  final bool isCurrent;
  final bool busy;
  final VoidCallback onAction;

  const _PlanCard({
    required this.plan,
    required this.isCurrent,
    required this.busy,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isCurrent ? AppColors.primaryLight : c.surfaceBorder,
          width: isCurrent ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(plan.name,
                  style: TextStyle(
                      color: c.textPrimary, fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(width: 10),
              if (isCurrent)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text('CURRENT PLAN',
                      style: TextStyle(
                          color: AppColors.primaryLight, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              const Spacer(),
              Text(
                plan.isFree ? 'Free' : '${AppFormatters.formatCurrency(plan.price)}/mo',
                style: TextStyle(
                    color: AppColors.primaryLight, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...plan.modules.map((key) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, size: 16, color: c.success),
                    const SizedBox(width: 8),
                    Text(_moduleLabels[key] ?? key,
                        style: TextStyle(color: c.textSecondary, fontSize: 13)),
                  ],
                ),
              )),
          const SizedBox(height: 4),
          Text(_limitLine('Invoices', plan.invoiceMonthlyLimit, 'per month'),
              style: TextStyle(color: c.textHint, fontSize: 11.5)),
          Text(_limitLine('Staff members', plan.staffLimit, 'additional'),
              style: TextStyle(color: c.textHint, fontSize: 11.5)),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: isCurrent
                ? OutlinedButton(
                    onPressed: null,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Current plan'),
                  )
                : ElevatedButton(
                    onPressed: busy ? null : onAction,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryLight,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : Text(plan.isFree ? 'Switch to ${plan.name}' : 'Pay ${AppFormatters.formatCurrency(plan.price)} via UPI'),
                  ),
          ),
        ],
      ),
    );
  }

  String _limitLine(String label, int? limit, String unit) =>
      limit == null ? '$label: Unlimited' : '$label: $limit $unit';
}

class _ErrorState extends StatelessWidget {
  final String message;
  final String? detail;
  final VoidCallback onRetry;
  const _ErrorState({required this.message, this.detail, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 48, color: c.textSecondary),
            const SizedBox(height: 12),
            Text("Couldn't load plans", style: TextStyle(color: c.textPrimary, fontSize: 15)),
            const SizedBox(height: 4),
            Text(message,
                textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, fontSize: 12)),
            if (detail != null) ...[
              const SizedBox(height: 4),
              Text(detail!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.textHint, fontSize: 10.5)),
            ],
            const SizedBox(height: 16),
            ElevatedButton(onPressed: onRetry, child: Text(context.l10n.retry)),
          ],
        ),
      ),
    );
  }
}
