import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/money.dart';
import '../../../l10n/l10n_extensions.dart';
import '../services/voice_action_parser.dart';

/// Every distinct state the voice sheet can be in. The sheet's logic decides
/// which one applies; [VoiceSheetView] only draws it.
enum VoicePhase {
  idle,
  listening,
  processing,
  review,
  permissionDenied,
  micUnavailable,
  noSpeech,
  offline,
  notUnderstood,
  service,
  signIn,
}

/// Why a parse attempt produced nothing usable.
enum VoiceFailure { noSpeech, offline, notUnderstood, service, signIn }

/// Maps the parser's tagged failure reason (e.g. `[voice-api] SocketException…`)
/// to a user-facing failure kind. Never exposes the raw text.
VoiceFailure classifyVoiceFailure(String? reason) {
  final r = (reason ?? '').toLowerCase();
  if (r.contains('[http-401]')) return VoiceFailure.signIn;
  if (r.contains('[http-403]') || r.contains('[http-5')) {
    return VoiceFailure.service;
  }
  if (r.contains('[empty-transcript]')) return VoiceFailure.noSpeech;
  if (r.contains('[voice-timeout]') ||
      r.contains('socketexception') ||
      r.contains('clientexception') ||
      r.contains('failed host lookup') ||
      r.contains('connection') ||
      r.contains('network') ||
      r.contains('handshake')) {
    return VoiceFailure.offline;
  }
  if (r.contains('[no-parser]') || r.contains('[empty-catalog]')) {
    return VoiceFailure.service;
  }
  return VoiceFailure.notUnderstood;
}

String voiceFailureMessage(AppLocalizations l10n, VoiceFailure failure) =>
    switch (failure) {
      VoiceFailure.noSpeech => l10n.voiceNoSpeechTitle,
      VoiceFailure.offline => l10n.voiceOfflineTitle,
      VoiceFailure.notUnderstood => l10n.voiceNotUnderstoodTitle,
      VoiceFailure.service => l10n.voiceServiceBody,
      VoiceFailure.signIn => l10n.voiceSignInBody,
    };

enum VoiceLineTone { ok, warn, error }

class VoiceLine {
  final String label;
  final IconData icon;
  final VoiceLineTone tone;
  const VoiceLine(this.label, this.icon, this.tone);
}

bool isUnmatchedVoiceAction(VoiceAction a) => a is UnknownItemAction || a is UnknownAction;

String _amount(String type, double v) =>
    type == 'percent' ? '${v.toStringAsFixed(0)}%' : AppFormatters.formatCurrency(v);

/// Localized, user-readable summary of each parsed action. Items the AI could
/// not match to the catalogue are flagged (uncertain) instead of silently dropped.
List<VoiceLine> voiceLinesFor(
  AppLocalizations l10n,
  List<VoiceAction> actions, {
  Map<int, double> unitPrices = const {},
}) {
  String quantityLabel(SetQuantityAction action) {
    final label = l10n.voiceActSetQty(action.itemName, action.quantity);
    final price = unitPrices[action.itemId];
    if (price == null) return label;
    final subtotal = Money.fromPaise(Money.linePaise(price, action.quantity));
    return l10n.voiceQuantitySubtotal(label, AppFormatters.formatCurrency(subtotal));
  }

  return [
    for (final a in actions)
      switch (a) {
        SetQuantityAction() => VoiceLine(
            '${quantityLabel(a)}${a.inventoryWarning ? ' ⚠ ${l10n.voiceLowStock}' : ''}',
            Icons.shopping_cart_rounded,
            a.inventoryWarning ? VoiceLineTone.warn : VoiceLineTone.ok),
        IncreaseQuantityAction() => VoiceLine(
            l10n.voiceActAdd(a.delta, a.itemName), Icons.add_shopping_cart_rounded, VoiceLineTone.ok),
        DecreaseQuantityAction() => VoiceLine(
            l10n.voiceActSub(a.delta, a.itemName), Icons.remove_shopping_cart_rounded, VoiceLineTone.ok),
        RemoveItemAction() =>
          VoiceLine(l10n.voiceActRemove(a.itemName), Icons.delete_outline_rounded, VoiceLineTone.ok),
        ClearCartAction() =>
          VoiceLine(l10n.voiceActClear, Icons.delete_sweep_rounded, VoiceLineTone.warn),
        UpdatePriceAction() => VoiceLine(
            l10n.voiceActPrice(a.itemName, AppFormatters.formatCurrency(a.price)),
            Icons.currency_rupee_rounded,
            VoiceLineTone.ok),
        DiscountAction() => VoiceLine(
            l10n.voiceActDiscount(_amount(a.discountType, a.value)), Icons.local_offer_rounded, VoiceLineTone.ok),
        TaxAction() => VoiceLine(
            l10n.voiceActTax(_amount(a.taxType, a.value)), Icons.receipt_long_rounded, VoiceLineTone.ok),
        PaymentModeAction() => VoiceLine(
            l10n.voiceActPayment(a.mode.toUpperCase()), Icons.payment_rounded, VoiceLineTone.ok),
        SelectCustomerAction() =>
          VoiceLine(l10n.voiceActCustomer(a.customerName), Icons.person_rounded, VoiceLineTone.ok),
        CustomerNotFoundAction() =>
          VoiceLine(l10n.voiceActAddCustomer(a.name), Icons.person_add_rounded, VoiceLineTone.warn),
        UnknownItemAction() => VoiceLine(
            l10n.voiceUnmatched(a.rawName), Icons.help_outline_rounded, VoiceLineTone.error),
        // The AI's own message may be raw/English; show a localized generic line.
        UnknownAction() => VoiceLine(
            l10n.voiceNotUnderstoodTitle, Icons.help_outline_rounded, VoiceLineTone.error),
      },
  ];
}

/// Presentation of the voice sheet for every [VoicePhase]. Stateless with
/// respect to business logic: all actions are callbacks.
class VoiceSheetView extends StatefulWidget {
  final VoicePhase phase;
  final String transcript;
  final List<VoiceLine> lines;
  final int applyCount;
  final String? reviewSubtotal;
  final List<String> reviewItems;
  final bool pulse;

  /// Mic button: start when not listening, stop when listening.
  final VoidCallback? onMic;
  final VoidCallback? onApply;
  final VoidCallback? onRetry;
  final VoidCallback? onSpeakAgain;
  final VoidCallback? onOpenSettings;

  /// Called with the corrected text when the user edits the transcript.
  final ValueChanged<String>? onTranscriptCorrected;

  const VoiceSheetView({
    super.key,
    required this.phase,
    this.transcript = '',
    this.lines = const [],
    this.applyCount = 0,
    this.reviewSubtotal,
    this.reviewItems = const [],
    this.pulse = false,
    this.onMic,
    this.onApply,
    this.onRetry,
    this.onSpeakAgain,
    this.onOpenSettings,
    this.onTranscriptCorrected,
  });

  @override
  State<VoiceSheetView> createState() => _VoiceSheetViewState();
}

class _VoiceSheetViewState extends State<VoiceSheetView> {
  bool _editing = false;
  late final TextEditingController _ctrl = TextEditingController(text: widget.transcript);

  @override
  void didUpdateWidget(covariant VoiceSheetView old) {
    super.didUpdateWidget(old);
    if (old.transcript != widget.transcript && !_editing) _ctrl.text = widget.transcript;
    if (widget.phase == VoicePhase.listening || widget.phase == VoicePhase.processing) {
      _editing = false;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _title(AppLocalizations l10n) => switch (widget.phase) {
        VoicePhase.idle => l10n.tapMicToSpeak,
        VoicePhase.listening => l10n.voiceListeningNow,
        VoicePhase.processing => l10n.voiceProcessing,
        VoicePhase.review => l10n.tapMicSpeakAgain,
        VoicePhase.permissionDenied => l10n.voicePermissionTitle,
        VoicePhase.micUnavailable => l10n.voiceMicUnavailableTitle,
        VoicePhase.noSpeech => l10n.voiceNoSpeechTitle,
        VoicePhase.offline => l10n.voiceOfflineTitle,
        VoicePhase.notUnderstood => l10n.voiceNotUnderstoodTitle,
        VoicePhase.service => l10n.voiceServiceTitle,
        VoicePhase.signIn => l10n.voiceSignInTitle,
      };

  String? _body(AppLocalizations l10n) => switch (widget.phase) {
        VoicePhase.permissionDenied => l10n.voicePermissionBody,
        VoicePhase.micUnavailable => l10n.voiceMicUnavailableBody,
        VoicePhase.noSpeech => l10n.voiceNoSpeechBody,
        VoicePhase.offline => l10n.voiceOfflineBody,
        VoicePhase.notUnderstood => l10n.voiceNotUnderstoodBody,
        VoicePhase.service => l10n.voiceServiceBody,
        VoicePhase.signIn => l10n.voiceSignInBody,
        _ => null,
      };

  bool get _isProblem => switch (widget.phase) {
        VoicePhase.permissionDenied ||
        VoicePhase.micUnavailable ||
        VoicePhase.noSpeech ||
        VoicePhase.offline ||
        VoicePhase.notUnderstood ||
        VoicePhase.service ||
        VoicePhase.signIn =>
          true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;
    final listening = widget.phase == VoicePhase.listening;
    final processing = widget.phase == VoicePhase.processing;
    final body = _body(l10n);
    final hasTranscript = widget.transcript.isNotEmpty;
    final canEditTranscript = hasTranscript &&
        !listening &&
        !processing &&
        widget.onTranscriptCorrected != null &&
        widget.phase != VoicePhase.permissionDenied &&
        widget.phase != VoicePhase.micUnavailable;
    final hasUnmatched = widget.lines.any((l) => l.tone != VoiceLineTone.ok);

    final micColor = listening ? c.danger : c.brand;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Mic ───────────────────────────────────────────────────────────
          Center(
            child: Semantics(
              button: true,
              enabled: widget.onMic != null,
              label: listening ? l10n.voiceMicStop : l10n.voiceMicStart,
              child: ExcludeSemantics(
                child: Transform.scale(
                  scale: listening && widget.pulse ? 1.06 : 1.0,
                  child: InkResponse(
                    onTap: processing ? null : widget.onMic,
                    radius: 56,
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.onMic == null && !listening
                            ? c.surfaceAlt
                            : (listening ? AppColors.error : AppColors.primary),
                        boxShadow: [
                          BoxShadow(color: micColor.withValues(alpha: 0.35), blurRadius: 24, spreadRadius: 2),
                        ],
                      ),
                      child: processing
                          ? const Padding(
                              padding: EdgeInsets.all(30),
                              child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                            )
                          : Icon(listening ? Icons.stop_rounded : Icons.mic_rounded,
                              size: 46, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          // ── Status ────────────────────────────────────────────────────────
          Semantics(
            liveRegion: true,
            child: Text(
              _title(l10n),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _isProblem ? c.danger : c.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(body,
                textAlign: TextAlign.center,
                style: TextStyle(color: c.textSecondary, fontSize: 14, height: 1.35)),
          ],
          // ── Transcript + correction ───────────────────────────────────────
          if (hasTranscript) ...[
            const SizedBox(height: 14),
            Text(l10n.voiceHeardLabel,
                style: TextStyle(color: c.textSecondary, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            if (_editing)
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _ctrl,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 3,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(labelText: l10n.voiceEditFieldLabel),
                  onSubmitted: (_) => _submitCorrection(),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: _submitCorrection,
                    child: Text(l10n.voiceUpdateAction),
                  ),
                ),
              ])
            else
              Container(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4),
                decoration: BoxDecoration(
                  color: c.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.surfaceBorder),
                ),
                child: Row(children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text('"${widget.transcript}"',
                          style: TextStyle(color: c.textPrimary, fontSize: 14, height: 1.3)),
                    ),
                  ),
                  if (canEditTranscript)
                    TextButton.icon(
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: c.brand),
                      onPressed: () => setState(() {
                        _ctrl.text = widget.transcript;
                        _editing = true;
                      }),
                      icon: const Icon(Icons.edit_rounded, size: 18),
                      label: Text(l10n.voiceEditAction),
                    ),
                ]),
              ),
          ],
          // ── Review ────────────────────────────────────────────────────────
          if (widget.phase == VoicePhase.review) ...[
            const SizedBox(height: 14),
            if (hasUnmatched)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: c.warningTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: c.onWarningTint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(l10n.voiceUncertainBanner,
                        style: TextStyle(color: c.onWarningTint, fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ]),
              ),
            for (final line in widget.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(
                    line.icon,
                    size: 18,
                    color: switch (line.tone) {
                      VoiceLineTone.ok => c.success,
                      VoiceLineTone.warn => c.warning,
                      VoiceLineTone.error => c.danger,
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(line.label,
                        style: TextStyle(
                            color: line.tone == VoiceLineTone.error ? c.danger : c.textPrimary,
                            fontSize: 14)),
                  ),
                ]),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: widget.applyCount > 0 ? widget.onApply : null,
              icon: const Icon(Icons.check_rounded, size: 20),
              label: Text(l10n.voiceApplyChanges(widget.applyCount)),
            ),
            const SizedBox(height: 4),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: widget.onSpeakAgain,
              child: Text(l10n.speakAgain),
            ),
            if (widget.reviewSubtotal != null) ...[
              const Divider(),
              for (final line in widget.reviewItems) Text(line),
              Text('${l10n.subtotal} · ${widget.reviewSubtotal}'),
            ],
          ],
          // ── Problem actions ───────────────────────────────────────────────
          if (_isProblem) ...[
            const SizedBox(height: 12),
            Text(l10n.voiceCartUnchanged,
                textAlign: TextAlign.center,
                style: TextStyle(color: c.textSecondary, fontSize: 12)),
            const SizedBox(height: 8),
            if (widget.phase == VoicePhase.permissionDenied)
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: widget.onOpenSettings,
                icon: const Icon(Icons.settings_rounded, size: 20),
                label: Text(l10n.voiceOpenSettings),
              ),
            if (widget.phase == VoicePhase.permissionDenied) const SizedBox(height: 8),
            FilledButton.tonal(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: widget.onRetry,
              child: Text(l10n.voiceRetry),
            ),
          ],
          // ── Idle hint ─────────────────────────────────────────────────────
          if (widget.phase == VoicePhase.idle) ...[
            const SizedBox(height: 14),
            Text(l10n.voiceIdleHint,
                textAlign: TextAlign.center, style: TextStyle(color: c.textSecondary, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [l10n.voiceExample1, l10n.voiceExample2, l10n.voiceExample3]
                  .map((s) => Chip(
                        label: Text(s, style: TextStyle(fontSize: 12, color: c.textSecondary)),
                        backgroundColor: c.surfaceAlt,
                        side: BorderSide(color: c.surfaceBorder),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  void _submitCorrection() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    setState(() => _editing = false);
    widget.onTranscriptCorrected?.call(text);
  }
}
