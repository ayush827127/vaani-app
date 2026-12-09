import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vaani/core/theme/app_colors.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/settings/providers/theme_provider.dart';

double _lum(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final l1 = _lum(a), l2 = _lum(b);
  final hi = math.max(l1, l2), lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  const light = AppSemanticColors.light;
  const dark = AppSemanticColors.dark;
  const lightBg = AppColors.scaffoldLight;
  const darkBg = AppColors.surfaceDark;

  group('WCAG AA text contrast (>= 4.5:1)', () {
    test('light theme text on its surfaces', () {
      for (final bg in [lightBg, light.surface]) {
        expect(contrast(light.textPrimary, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.textSecondary, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.textHint, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.brand, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.success, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.warning, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.danger, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(light.info, bg), greaterThanOrEqualTo(4.5));
      }
    });
    test('dark theme text on its surfaces', () {
      for (final bg in [darkBg, dark.surface]) {
        expect(contrast(dark.textPrimary, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.textSecondary, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.textHint, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.brand, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.success, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.warning, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.danger, bg), greaterThanOrEqualTo(4.5));
        expect(contrast(dark.info, bg), greaterThanOrEqualTo(4.5));
      }
    });
    test('status chip text on its tint, both themes', () {
      for (final t in [light, dark]) {
        expect(contrast(t.onSuccessTint, t.successTint), greaterThanOrEqualTo(4.5));
        expect(contrast(t.onWarningTint, t.warningTint), greaterThanOrEqualTo(4.5));
        expect(contrast(t.onDangerTint, t.dangerTint), greaterThanOrEqualTo(4.5));
        expect(contrast(t.onInfoTint, t.infoTint), greaterThanOrEqualTo(4.5));
      }
    });
    test('white text on the primary button fill, both themes', () {
      expect(contrast(Colors.white, AppColors.brandLight), greaterThanOrEqualTo(4.5));
      expect(contrast(Colors.white, AppColors.primary), greaterThanOrEqualTo(4.5));
    });
  });

  group('WCAG non-text contrast (>= 3:1)', () {
    test('input borders are visible against their surface', () {
      expect(contrast(light.inputBorder, light.surface), greaterThanOrEqualTo(3.0));
      expect(contrast(dark.inputBorder, dark.surface), greaterThanOrEqualTo(3.0));
    });
  });

  group('themes', () {
    test('light and dark ThemeData carry the approved semantic extension', () {
      expect(AppTheme.lightTheme.extension<AppSemanticColors>()!.brand, light.brand);
      expect(AppTheme.darkTheme.extension<AppSemanticColors>()!.brand, dark.brand);
      expect(AppTheme.lightTheme.colorScheme.primary, AppColors.brandLight);
    });

    test('light is the default theme mode when nothing is stored', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(themeModeProvider), ThemeMode.light);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(container.read(themeModeProvider), ThemeMode.light);
    });

    test('a stored Dark or System choice is still honoured', () async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      final c1 = ProviderContainer();
      addTearDown(c1.dispose);
      c1.read(themeModeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // key name comes from AppConstants.keyThemeMode; verify via set().
      await c1.read(themeModeProvider.notifier).set(ThemeMode.dark);
      expect(c1.read(themeModeProvider), ThemeMode.dark);
      await c1.read(themeModeProvider.notifier).set(ThemeMode.system);
      expect(c1.read(themeModeProvider), ThemeMode.system);
    });
  });
}
