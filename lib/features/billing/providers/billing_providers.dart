import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/voice_trace.dart';

class VoiceBillingEntry {
  const VoiceBillingEntry(this.transcript, {this.trace});

  final String transcript;
  final VoiceTrace? trace;
}

final voiceTriggerProvider = StateProvider<VoiceBillingEntry?>((ref) => null);

final pttRecordingProvider = StateProvider<bool>((ref) => false);

// Live partial transcript while PTT recording; updated on every STT partial result.
final pttPartialTranscriptProvider = StateProvider<String>((ref) => '');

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
