import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/voice_capture.dart';
import '../../../core/services/voice_recognition_service.dart';
import '../../../core/services/voice_trace.dart';
import '../../../l10n/l10n_extensions.dart';
import '../providers/billing_providers.dart';
import '../utils/billing_entry.dart';
import 'voice_sheet_view.dart';

class PushToTalk extends ConsumerStatefulWidget {
  const PushToTalk({
    super.key,
    required this.child,
    required this.label,
    required this.control,
    this.onRecordingChanged,
    this.createCapture,
    this.onFinished,
  });

  final Widget child;
  final String label;
  final String control;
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
  VoiceTrace? _pointerTrace;
  int? _pointer;
  bool _released = false;
  bool _accessible = false;

  String _partial = '';
  Rect? _anchor;
  VoiceActivity? _ownedActivity;
  StateController<VoiceActivity?>? _activityController;

  void _showActivity(VoiceActivityPhase phase, String transcript) {
    final activity = VoiceActivity(phase, transcript, anchor: _anchor);
    _ownedActivity = activity;
    final controller = ref.read(voiceActivityProvider.notifier);
    _activityController = controller;
    controller.state = activity;
  }

  void _clearActivity() {
    if (identical(ref.read(voiceActivityProvider), _ownedActivity)) {
      ref.read(voiceActivityProvider.notifier).state = null;
    }
    _ownedActivity = null;
  }

  void _tap() {
    if (widget.createCapture == null) openBillFromVoiceTap(context, ref);
  }

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _pointerTrace = VoiceTrace(widget.control)..event('pointer_down');
  }

  void _pointerEnded(PointerEvent event, String stage) {
    if (_pointer != event.pointer) return;
    _pointerTrace?.event(stage);
    _pointer = null;
  }

  Future<void> _hold(VoiceTrace trace, {required bool accessible}) async {
    if (_capture != null || ref.read(voiceActivityProvider) != null) {
      trace.event('capture_busy');
      return;
    }
    if (widget.createCapture == null && !isBillingEnabled(ref)) {
      showBillingUpgradeMessage(context);
      return;
    }
    _released = false;
    _partial = '';
    final box = context.findRenderObject();
    _anchor = widget.control == 'footer' || box is! RenderBox
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    void onWords(String words) {
      if (mounted && !_released) {
        _partial = words;
        _showActivity(VoiceActivityPhase.listening, words);
      }
    }

    final create = widget.createCapture;
    final capture = create != null
        ? create(onWords)
        : VoiceRecognitionService.instance.capture(
            context,
            trace: trace,
            onWords: onWords,
            onEnded: () {
              if (mounted && !_released && _capture != null) {
                widget.onRecordingChanged?.call(false);
              }
            },
            // Keep the voice locale independent of the interface language.
            localeId: 'hi_IN',
          );
    if (capture == null) {
      trace.event('recognizer_owned_by_other_control');
      return;
    }
    _capture = capture;
    setState(() => _accessible = accessible);
    _showActivity(VoiceActivityPhase.listening, '');
    var ready = false;
    try {
      ready = await capture.start();
    } catch (error) {
      trace.event('listen_error type=${error.runtimeType}');
    }
    if (!mounted || _capture != capture || _released) return;
    if (!ready) {
      await _cancel();
      if (mounted) _showMessage(context.l10n.voiceMicUnavailableBody);
      return;
    }
    if (capture.hasEnded) return;
    widget.onRecordingChanged?.call(true);
    trace.event('recording_indicator_on');
    HapticFeedback.mediumImpact();
  }

  Future<void> _release() async {
    final capture = _capture;
    if (capture == null || _released) return;
    capture.trace?.event(_accessible ? 'accessible_finish' : 'hold_released');
    _released = true;
    widget.onRecordingChanged?.call(false);
    _showActivity(VoiceActivityPhase.finalizing, _partial);
    var transcript = await capture.finish();
    if (!mounted || _capture != capture) return;
    _capture = null;
    setState(() => _accessible = false);
    final useRecoveredText = transcript.isEmpty && capture.recoverableTranscript.isNotEmpty;
    if (useRecoveredText) {
      _clearActivity();
      final l10n = context.l10n;
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.voiceHeardLabel),
          content: Text(capture.recoverableTranscript),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l10n.voiceReviewTitle),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
      transcript = capture.recoverableTranscript;
    }
    if (transcript.isEmpty) {
      _clearActivity();
      final error = capture.nativeError;
      if (error == 'error_network' || error == 'error_network_timeout') {
        _showMessage(context.l10n.voiceOfflineTitle);
      } else if (error == 'error_language_unavailable' || error == 'error_language_not_supported') {
        _showMessage(context.l10n.voiceSpeechLanguageUnavailable);
      } else if (error == null || error == 'error_no_match' || error == 'error_speech_timeout') {
        _showMessage(voiceFailureMessage(context.l10n, VoiceFailure.noSpeech));
      } else {
        _showMessage(context.l10n.voiceMicUnavailableBody);
      }
    } else if (widget.onFinished case final callback?) {
      _clearActivity();
      callback(transcript);
    } else if (!isBillingEnabled(ref)) {
      _clearActivity();
      showBillingUpgradeMessage(context);
    } else {
      if (widget.control == 'home') _anchor = null;
      _showActivity(VoiceActivityPhase.processing, transcript);
      openVoiceBilling(context, ref,
        transcript: transcript, trace: capture.trace,
        requiresConfirmation: useRecoveredText,
      );
      _ownedActivity = null;
    }
  }

  Future<void> _cancel() async {
    final capture = _capture;
    if (capture == null) return;
    _capture = null;
    _released = true;
    setState(() => _accessible = false);
    _clearActivity();
    widget.onRecordingChanged?.call(false);
    await capture.cancel();
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void dispose() {
    _capture?.cancel();
    final activity = _ownedActivity;
    final controller = _activityController;
    if (activity != null && controller != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.mounted && identical(controller.state, activity)) {
          controller.state = null;
        }
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      button: true,
      label: widget.label,
      hint: l10n.voiceHoldHint,
      excludeSemantics: true,
      onTap: _tap,
      customSemanticsActions: {
        if (_accessible) ...{
          CustomSemanticsAction(label: l10n.voiceAccessibleFinish): _release,
          CustomSemanticsAction(label: l10n.voiceAccessibleCancel): _cancel,
        } else
          CustomSemanticsAction(label: l10n.voiceAccessibleStart): () {
            _hold(VoiceTrace(widget.control)..event('accessible_start'), accessible: true);
          },
      },
      child: Listener(
        onPointerDown: _pointerDown,
        onPointerUp: (event) => _pointerEnded(event, 'pointer_up'),
        onPointerCancel: (event) {
          if (_pointer != event.pointer) return;
          _pointerEnded(event, 'pointer_cancel');
          if (!_accessible && !_released) _cancel();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: _tap,
          onLongPressStart: (_) {
            final trace = _pointerTrace ?? VoiceTrace(widget.control);
            trace.event('hold_recognized');
            _hold(trace, accessible: false);
          },
          onLongPressEnd: (_) {
            if (!_accessible) _release();
          },
          onLongPressCancel: () {
            if (!_accessible && !_released) _cancel();
          },
          child: widget.child,
        ),
      ),
    );
  }
}
