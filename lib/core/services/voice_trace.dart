import 'package:flutter/foundation.dart';

/// Correlates voice milestones without recording audio, words or catalogue data.
class VoiceTrace {
  VoiceTrace(this.control)
      : id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  final String id;
  final String control;
  final Stopwatch _elapsed = Stopwatch()..start();

  void event(String event) {
    debugPrint('[VoiceTrace] id=$id control=$control ms=${_elapsed.elapsedMilliseconds} $event');
  }
}
