import 'dart:async';

/// Owns one recognition attempt. Partial words are display-only.
class VoiceCapture {
  VoiceCapture({
    required Future<bool> Function(VoiceCapture capture) start,
    required Future<void> Function() stop,
    required Future<void> Function() cancel,
    required void Function() onClosed,
    required this.onWords,
    required this.onEnded,
    this.finalWait = const Duration(seconds: 2),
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
  final _final = Completer<String>();
  late final Future<bool> _starting;
  Future<String>? _finishing;
  bool _acceptsResults = true;
  bool _released = false;
  bool _ended = false;
  bool _closed = false;

  bool get canStartListening => _acceptsResults && !_released;

  Future<bool> start() => _starting = _start(this);

  void result(String words, {required bool isFinal}) {
    if (!_acceptsResults || _final.isCompleted) return;
    onWords(words);
    if (isFinal) _final.complete(words.trim());
  }

  void ended() {
    if (!_acceptsResults || _ended) return;
    _ended = true;
    onEnded();
  }

  Future<String> finish() {
    _released = true;
    return _finishing ??= _finish();
  }

  Future<String> _finish() async {
    try {
      final started = await _starting;
      if (!started || !_acceptsResults) return '';
      if (!_ended) await _stop();
      final transcript = await _final.future.timeout(finalWait, onTimeout: () => '');
      if (transcript.isEmpty && _acceptsResults) await _cancel();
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
    if (_closed) return;
    _closed = true;
    _acceptsResults = false;
    _onClosed();
  }
}
