import 'dart:async';

import 'voice_trace.dart';

/// Owns one recognition attempt. Partial words are display-only.
class VoiceCapture {
  VoiceCapture({
    required Future<bool> Function(VoiceCapture capture) start,
    required Future<void> Function() stop,
    required Future<void> Function() cancel,
    required void Function() onClosed,
    required this.onWords,
    required this.onEnded,
    this.trace,
    this.finalWait = const Duration(seconds: 4),
    this.endGrace = const Duration(milliseconds: 700),
  })  : _start = start,
        _stop = stop,
        _cancel = cancel,
        _onClosed = onClosed;

  final Future<bool> Function(VoiceCapture) _start;
  final Future<void> Function() _stop;
  final Future<void> Function() _cancel;
  final void Function() _onClosed;
  final void Function(String) onWords;
  final void Function() onEnded;
  final Duration finalWait;

  /// How long a final result may still arrive once the recognizer says it is
  /// done. Some devices never send one, so [finalWait] is only the backstop.
  final Duration endGrace;
  Timer? _graceTimer;
  final VoiceTrace? trace;
  String? nativeError;
  String _partial = '';
  String recoverableTranscript = '';
  final _final = Completer<String>();
  late final Future<bool> _starting;
  Future<String>? _finishing;
  bool _acceptsResults = true;
  bool _released = false;
  bool _ended = false;
  bool _closed = false;

  bool didStartListening = false;

  bool get hasEnded => _ended;

  bool get canStartListening => _acceptsResults && !_released;

  Future<bool> start() => _starting = _start(this).then((started) {
    didStartListening = started;
    return started;
  });

  void result(String words, {required bool isFinal}) {
    if (!_acceptsResults || _final.isCompleted) {
      trace?.event('callback_ignored final=$isFinal');
      return;
    }
    trace?.event(isFinal ? 'final_result chars=${words.length}' : 'partial_result chars=${words.length}');
    if (words.trim().isNotEmpty) _partial = words.trim();
    onWords(words);
    if (isFinal) _final.complete(words.trim());
  }

  void failed(String code) {
    if (!_acceptsResults) return;
    nativeError = code;
    trace?.event('recognizer_error code=$code');
    if (!_final.isCompleted) _final.complete('');
    ended();
  }

  void ended() {
    if (!_acceptsResults || _ended) return;
    _ended = true;
    if (_released) _startGrace();
    onEnded();
  }

  void _startGrace() {
    _graceTimer ??= Timer(endGrace, () {
      if (!_final.isCompleted) _final.complete('');
    });
  }

  Future<String> finish() {
    _released = true;
    return _finishing ??= _finish();
  }

  Future<String> _finish() async {
    try {
      final started = await _starting;
      if (!started || !_acceptsResults) return '';
      if (!_ended) {
        trace?.event('stop_requested');
        await _stop();
        trace?.event('stop_returned');
      }
      trace?.event('awaiting_final');
      if (_ended) _startGrace();
      final transcript = await _final.future.timeout(finalWait, onTimeout: () => '');
      trace?.event(transcript.isEmpty ? 'no_final' : 'final_accepted');
      if (transcript.isEmpty && _acceptsResults) {
        if (nativeError == null || nativeError == 'error_no_match' ||
            nativeError == 'error_speech_timeout') {
          recoverableTranscript = _partial;
        }
        await _cancel();
      }
      return _acceptsResults ? transcript : '';
    } catch (_) {
      return '';
    } finally {
      _close();
    }
  }

  Future<void> cancel() async {
    if (!_acceptsResults) return;
    _acceptsResults = false;
    recoverableTranscript = '';
    trace?.event('capture_cancelled');
    if (!_final.isCompleted) _final.complete('');
    try {
      if (await _starting) await _cancel();
    } catch (_) {
      // A platform failure still releases this attempt.
    } finally {
      _close();
    }
  }

  void _close() {
    _graceTimer?.cancel();
    if (_closed) return;
    _closed = true;
    _acceptsResults = false;
    _onClosed();
  }
}
