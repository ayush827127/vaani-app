import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../utils/permission_service.dart';
import 'voice_capture.dart';

/// One shared [SpeechToText] instance + initialization state for the whole
/// app. Previously each voice entry point (push-to-talk in the main shell,
/// the voice bottom sheet, the dedicated Voice Billing screen) owned its own
/// `SpeechToText()` and called `initialize()` — including a fresh
/// microphone-permission check — every single time that screen or sheet
/// opened, even when permission had already been granted. Routing every
/// entry point through this instance means the permission check and STT
/// initialization happen at most once per app session; after that, opening
/// the voice button anywhere just reuses the already-ready instance instead
/// of asking again.
class VoiceRecognitionService {
  VoiceRecognitionService._();
  static final VoiceRecognitionService instance = VoiceRecognitionService._();

  final SpeechToText speech = SpeechToText();
  bool _initialized = false;
  bool _available = false;

  VoiceCapture? _capture;

  VoiceCapture? capture(
    BuildContext context, {
    required void Function(String) onWords,
    required void Function() onEnded,
    required String localeId,
    required Duration pauseFor,
  }) {
    if (_capture != null) return null;
    final capture = VoiceCapture(
      onWords: onWords,
      onEnded: onEnded,
      stop: speech.stop,
      cancel: speech.cancel,
      onClosed: () => _capture = null,
      start: (attempt) async {
        var listeningRequested = false;
        final ready = await ensureReady(
          context,
          onError: (_) {
            if (listeningRequested) attempt.ended();
          },
          onStatus: (status) {
            if (listeningRequested &&
                (status == SpeechToText.doneStatus || status == SpeechToText.notListeningStatus)) {
              attempt.ended();
            }
          },
        );
        if (!ready || !attempt.canStartListening) return false;
        listeningRequested = true;
        await speech.listen(
          onResult: (result) => attempt.result(
            result.recognizedWords,
            isFinal: result.finalResult,
          ),
          listenOptions: SpeechListenOptions(
            pauseFor: pauseFor,
            listenFor: const Duration(minutes: 2),
            localeId: localeId,
            partialResults: true,
            cancelOnError: true,
          ),
        );
        return true;
      },
    );
    _capture = capture;
    return capture;
  }

  bool get isAvailable => _available;

  /// Forgets a failed initialization so the next [ensureReady] asks again
  /// (used by the voice sheet's Retry after a permission denial).
  void resetForRetry() {
    if (!_available) _initialized = false;
  }

  void Function(dynamic error)? _onError;
  void Function(String status)? _onStatus;

  /// Ensures [speech] is permission-checked and initialized, doing that work
  /// only the first time it's ever called. [onError]/[onStatus] are updated
  /// on every call (cheap) so whichever screen is currently listening gets
  /// its own callbacks even though the underlying instance and its one-time
  /// initialization are shared.
  Future<bool> ensureReady(
    BuildContext context, {
    required void Function(dynamic error) onError,
    required void Function(String status) onStatus,
  }) async {
    _onError = onError;
    _onStatus = onStatus;

    if (_initialized) return _available;

    final granted = await PermissionService.requestMicrophone(context);
    if (!granted) return false;

    _available = await speech.initialize(
      finalTimeout: Duration.zero,
      onError: (e) => _onError?.call(e),
      onStatus: (s) => _onStatus?.call(s),
    );
    _initialized = true;
    return _available;
  }
}
