import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../subscription/providers/subscription_provider.dart';
import '../providers/billing_providers.dart';

/// Shared entry points so every "New Bill" / "Speak Bill" control (Home
/// buttons, the bottom-bar Speak button) behaves identically: same
/// subscription gate, same navigation, same existing voice sheet.
/// No billing logic lives here.
bool isBillingEnabled(WidgetRef ref) =>
    ref.read(subscriptionProvider.notifier).isModuleEnabled('billing');

void showBillingUpgradeMessage(BuildContext context) {
  final l10n = context.l10n;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(l10n.upgradeToUnlock(l10n.billing)),
      backgroundColor: context.colors.danger,
    ),
  );
}

/// Opens a fresh/continuing New Bill screen (pushed so Back returns here).
void openNewBill(BuildContext context, WidgetRef ref) {
  if (!isBillingEnabled(ref)) {
    showBillingUpgradeMessage(context);
    return;
  }
  context.push('/billing');
}

/// A normal tap starts voice billing (approved: not hidden behind a long
/// press). It opens New Bill if needed, then signals the existing voice
/// sheet via [voiceTriggerProvider]; the cart is never cleared.
void openVoiceBilling(BuildContext context, WidgetRef ref) {
  if (!isBillingEnabled(ref)) {
    showBillingUpgradeMessage(context);
    return;
  }
  final alreadyOnBilling = GoRouterState.of(context).uri.path.startsWith('/billing');
  if (!alreadyOnBilling) context.push('/billing');
  Future.delayed(Duration(milliseconds: alreadyOnBilling ? 0 : 450), () {
    if (context.mounted) ref.read(voiceTriggerProvider.notifier).state++;
  });
}
