import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/voice_capture.dart';
import '../../../core/services/voice_recognition_service.dart';
import '../../../l10n/l10n_extensions.dart';
import '../providers/billing_providers.dart';
import '../utils/billing_entry.dart';
import 'voice_sheet_view.dart';

/// The same hold lifecycle powers both Speak controls.
class PushToTalk extends ConsumerStatefulWidget {
  const PushToTalk({
    super.key,
    required this.child,
    this.onRecordingChanged,
    this.createCapture,
    this.onFinished,
  });

  final Widget child;
  final ValueChanged<bool>? onRecordingChanged;
  @visibleForTesting
  final VoiceCapture? Function(ValueChanged<String> onWords)? createCapture;
  @visibleForTesting
  final ValueChanged<String>? onFinished;

  @override
  ConsumerState<PushToTalk> createState() => _PushToTalkState();
}

class _PushToTalkState extends ConsumerState<PushToTalk> {
  VoiceCapture? _capture;
  bool _released = false;

  Future<void> _hold(LongPressStartDetails _) async {
    if (_capture != null) return;
    if (widget.createCapture == null && !isBillingEnabled(ref)) {
      showBillingUpgradeMessage(context);
      return;
    }
    _released = false;
    final startup = Stopwatch()..start();
    void onWords(String words) {
      if (mounted && !_released) ref.read(pttPartialTranscriptProvider.notifier).state = words;
    }

    final create = widget.createCapture;
    final capture = create != null
        ? create(onWords)
        : VoiceRecognitionService.instance.capture(
            context,
            onWords: onWords,
            onEnded: () {
              if (mounted && !_released && _capture != null) _resetDisplay();
            },
            localeId: Localizations.localeOf(context).languageCode == 'hi'
                ? 'hi_IN'
                : 'en_IN',
            pauseFor: const Duration(seconds: 15),
          );
    if (capture == null) return;
    _capture = capture;
    onWords('');
    var ready = false;
    try {
      ready = await capture.start();
    } catch (_) {
      // Treat platform start errors as unavailable.
    }
    if (!mounted || _capture != capture || _released) return;
    if (!ready) {
      await _cancel();
      if (mounted) _showMessage(context.l10n.voiceMicUnavailableBody);
      return;
    }
    ref.read(pttRecordingProvider.notifier).state = true;
    widget.onRecordingChanged?.call(true);
    debugPrint('[VoiceHold] listening ready in ${startup.elapsedMilliseconds}ms');
    HapticFeedback.mediumImpact();
  }

  Future<void> _release(LongPressEndDetails _) async {
    final capture = _capture;
    if (capture == null || _released) return;
    _released = true;
    _resetDisplay();
    final finalization = Stopwatch()..start();
    final transcript = await capture.finish();
    debugPrint('[VoiceHold] release resolved in ${finalization.elapsedMilliseconds}ms, final=${transcript.isNotEmpty}');
    if (!mounted || _capture != capture) return;
    _capture = null;
    if (transcript.isEmpty) {
      _showMessage(voiceFailureMessage(context.l10n, VoiceFailure.noSpeech));
    } else if (widget.onFinished case final callback?) {
      callback(transcript);
    } else {
      openVoiceBilling(context, ref, transcript: transcript);
    }
  }

  void _resetDisplay() {
    ref.read(pttRecordingProvider.notifier).state = false;
    ref.read(pttPartialTranscriptProvider.notifier).state = '';
    widget.onRecordingChanged?.call(false);
  }

  Future<void> _cancel() async {
    final capture = _capture;
    if (capture == null) return;
    _capture = null;
    _released = true;
    _resetDisplay();
    await capture.cancel();
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void dispose() {
    _capture?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerCancel: (_) => _cancel(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: _hold,
        onLongPressEnd: _release,
        onLongPressCancel: _cancel,
        child: widget.child,
      ),
    );
  }
}
