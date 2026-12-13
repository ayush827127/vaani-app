import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/voice_trace.dart';

class VoiceBillingEntry {
  const VoiceBillingEntry(this.transcript, {this.trace, this.requiresConfirmation = false});

  final bool requiresConfirmation;

  final String transcript;
  final VoiceTrace? trace;
}

final voiceTriggerProvider = StateProvider<VoiceBillingEntry?>((ref) => null);

enum VoiceActivityPhase { listening, finalizing, processing }

class VoiceActivity {
  const VoiceActivity(this.phase, this.transcript, {this.anchor});

  final VoiceActivityPhase phase;
  final String transcript;
  final Rect? anchor;
}

final voiceActivityProvider = StateProvider<VoiceActivity?>((ref) => null);
final pttRecordingProvider = Provider<bool>((ref) =>
    ref.watch(voiceActivityProvider.select((value) => value?.phase)) ==
    VoiceActivityPhase.listening);

// True once any voice action (PTT, the voice sheet, or Voice Billing) has
// actually modified the current cart. Reset automatically whenever the cart
// becomes empty (see billing_screen.dart's ref.listen on cartProvider) —
// covers every way the cart can clear (voice "clear cart", the manual clear
// button, or after a completed checkout) without needing a reset call at
// each site individually. Distinguishes voice- from manually-created
// invoices for Invoice.isVoiceCreated (analytics only now — both count
// equally against the plan's combined invoiceMonthlyLimit, see
// InvoiceRepository.countInvoicesThisMonth).
final cartVoiceOriginProvider = StateProvider<bool>((ref) => false);
