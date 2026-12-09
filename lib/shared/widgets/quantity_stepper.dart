import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

/// Minus / count / plus control with 48 x 48 dp touch targets (approved
/// accessibility minimum). Buttons use minimum sizes, so the control grows
/// with the font scale instead of clipping.
class QuantityStepper extends StatelessWidget {
  final int value;
  final VoidCallback? onIncrement;
  final VoidCallback? onDecrement;
  final String incrementLabel;
  final String decrementLabel;

  const QuantityStepper({
    super.key,
    required this.value,
    required this.onIncrement,
    required this.onDecrement,
    required this.incrementLabel,
    required this.decrementLabel,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget button(IconData icon, VoidCallback? onTap, String label, bool filled) {
      final enabled = onTap != null;
      return Semantics(
        button: true,
        enabled: enabled,
        label: label,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Center(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: !enabled ? c.surfaceAlt.withValues(alpha: 0.5) : (filled ? c.brand : c.surfaceAlt),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon,
                      size: 22,
                      color: !enabled ? c.textDisabled : (filled ? Theme.of(context).colorScheme.onPrimary : c.brand)),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(Icons.remove_rounded, onDecrement, decrementLabel, false),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 28),
          child: Text('$value',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.textPrimary)),
        ),
        button(Icons.add_rounded, onIncrement, incrementLabel, true),
      ],
    );
  }
}
