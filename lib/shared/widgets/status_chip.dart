import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

enum StatusTone { success, warning, danger, info, brand, neutral }

/// Small pill that states a status in WORDS (never colour alone) using the
/// approved tint + on-tint colour pairs, so it keeps WCAG AA contrast in both
/// themes. Uses a minimum height instead of a fixed one so it grows with the
/// system font scale, and wraps rather than clipping.
class StatusChip extends StatelessWidget {
  final String label;
  final StatusTone tone;
  final IconData? icon;

  const StatusChip({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (Color bg, Color fg) = switch (tone) {
      StatusTone.success => (c.successTint, c.onSuccessTint),
      StatusTone.warning => (c.warningTint, c.onWarningTint),
      StatusTone.danger => (c.dangerTint, c.onDangerTint),
      StatusTone.info => (c.infoTint, c.onInfoTint),
      StatusTone.brand => (c.surfaceAlt, c.brand),
      StatusTone.neutral => (c.surfaceAlt, c.textSecondary),
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: DecoratedBox(
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w700, color: fg),
                  softWrap: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
