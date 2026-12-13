import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/l10n_extensions.dart';
import '../providers/billing_providers.dart';

class VoiceActivityOverlay extends ConsumerWidget {
  const VoiceActivityOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(voiceActivityProvider);
    if (activity == null) return const SizedBox.shrink();

    final colors = context.colors;
    final l10n = context.l10n;
    final listening = activity.phase == VoiceActivityPhase.listening;
    final panel = Material(
      color: colors.surface,
      elevation: 6,
      shadowColor: colors.brand.withValues(alpha: 0.32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.brand.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (listening)
              Icon(Icons.mic_rounded, color: colors.brand, size: 20)
            else
              SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: colors.brand),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      listening ? l10n.voiceListeningNow : l10n.voiceProcessing,
                      style: TextStyle(
                          color: colors.brand, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (activity.transcript.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(activity.transcript,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: colors.textPrimary, height: 1.4)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final anchor = activity.anchor;
    if (anchor == null) {
      return Positioned(
          left: 12, right: 12, bottom: 10, child: IgnorePointer(child: panel));
    }
    return Positioned.fill(
      left: 12,
      right: 12,
      child: IgnorePointer(
        child: CustomSingleChildLayout(
          delegate:
              _VoicePanelPosition(anchor, MediaQuery.paddingOf(context).top),
          child: panel,
        ),
      ),
    );
  }
}

class _VoicePanelPosition extends SingleChildLayoutDelegate {
  const _VoicePanelPosition(this.anchor, this.safeTop);
  final Rect anchor;
  final double safeTop;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const gap = 8.0;
    final above = anchor.top - childSize.height - gap;
    final preferred = above >= safeTop ? above : anchor.bottom + gap;
    final limit =
        (size.height - childSize.height).clamp(safeTop, double.infinity);
    return Offset(0, preferred.clamp(safeTop, limit));
  }

  @override
  bool shouldRelayout(_VoicePanelPosition oldDelegate) =>
      anchor != oldDelegate.anchor || safeTop != oldDelegate.safeTop;
}
