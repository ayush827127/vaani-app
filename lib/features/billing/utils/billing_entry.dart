import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/services/voice_trace.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../subscription/providers/subscription_provider.dart';
import '../providers/billing_providers.dart';

/// Shared entry points so every "New Bill" / "Speak Bill" control (Home
/// buttons, the bottom-bar Speak button) behaves identically: same
/// subscription gate and current-bill routing.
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

/// A tap opens the bill without requesting capture or parsing.
void openBillFromVoiceTap(BuildContext context, WidgetRef ref) {
  final router = GoRouter.of(context);
  if (router.routerDelegate.currentConfiguration.lastOrNull?.matchedLocation ==
      '/billing') {
    return;
  }
  openNewBill(context, ref);
}

/// Sends a finalized hold to the current or newly opened bill.
void openVoiceBilling(BuildContext context, WidgetRef ref, {
  required String transcript,
  VoiceTrace? trace,
  bool requiresConfirmation = false,
}) {
  if (transcript.trim().isEmpty) return;
  if (!isBillingEnabled(ref)) {
    showBillingUpgradeMessage(context);
    return;
  }
  final request = VoiceBillingEntry(transcript, trace: trace, requiresConfirmation: requiresConfirmation);
  trace?.event('voice_bill_requested');
  final router = GoRouter.of(context);
  if (router.routerDelegate.currentConfiguration.lastOrNull?.matchedLocation == '/billing') {
    ref.read(voiceTriggerProvider.notifier).state = request;
  } else {
    context.push('/billing', extra: request);
  }
}
