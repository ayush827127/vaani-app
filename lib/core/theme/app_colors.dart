import 'package:flutter/material.dart';

class AppColors {
  // Primary
  static const Color primary = Color(0xFF6B21A8);
  static const Color primaryLight = Color(0xFF7C3AED);
  static const Color primaryDark = Color(0xFF4C1D95);

  // Dark surfaces
  static const Color surfaceDark = Color(0xFF1B1840);
  static const Color surfaceVariantDark = Color(0xFF26235A);
  static const Color onSurfaceDark = Color(0xFFFFFFFF);
  static const Color onSurfaceVariantDark = Color(0xFFC4B5FD);

  // Light surfaces
  static const Color backgroundLight = Color(0xFFF8F7FF);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color onBackgroundLight = Color(0xFF1E1B4B);
  static const Color onSurfaceLight = Color(0xFF374151);
  static const Color borderLight = Color(0xFFE5E7EB);

  // Semantic colors
  static const Color success = Color(0xFF16A34A);
  static const Color successLight = Color(0xFFDCFCE7);
  static const Color error = Color(0xFFDC2626);
  static const Color errorLight = Color(0xFFFEE2E2);
  static const Color warning = Color(0xFFEA580C);
  static const Color warningLight = Color(0xFFFED7AA);
  static const Color info = Color(0xFF2563EB);
  static const Color infoLight = Color(0xFFDBEAFE);

  // Chart colors
  static const Color chartLine = Color(0xFF7C3AED);
  static const Color chartFill = Color(0x337C3AED);
  static const Color chartGreen = Color(0xFF16A34A);
  static const Color chartRed = Color(0xFFDC2626);
  static const Color chartOrange = Color(0xFFEA580C);

  // Gradient
  static const LinearGradient splashGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF1E1B4B), Color(0xFF4C1D95)],
  );

  static const LinearGradient cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF2D2B5E), Color(0xFF1E1B4B)],
  );

  // ── Light Theme palette (spec: Razorpay/Vyapar/Material3-style, soft & premium) ──
  static const Color scaffoldLight = Color(0xFFF6F7FB);
  static const Color cardBorderLight = Color(0xFFECECF3);
  static const Color textPrimaryLight = Color(0xFF111827);
  static const Color textSecondaryLight = Color(0xFF6B7280);
  static const Color textHintLight = Color(0xFF9CA3AF);
  static const Color textDisabledLight = Color(0xFFD1D5DB);

  static const Color primaryLightTheme = Color(0xFF7C3AED);
  static const Color primaryDarkLightTheme = Color(0xFF6D28D9);
  /// Approved brand colour for the light theme (7.1:1 on white).
  static const Color brandLight = Color(0xFF6D28D9);

  static const Color successLightTheme = Color(0xFF22C55E);
  static const Color warningLightTheme = Color(0xFFF59E0B);
  static const Color dangerLightTheme = Color(0xFFEF4444);
  static const Color infoLightTheme = Color(0xFF3B82F6);

  static const LinearGradient heroGradientLight = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF8B5CF6), Color(0xFF7C3AED)],
  );

  static const LinearGradient heroGradientDark = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF4C1D95), Color(0xFF6B21A8)],
  );
}

/// Semantic, theme-aware tokens for surfaces/text/status that screens read via
/// `context.colors` instead of hardcoding dark-only [AppColors] constants.
///
/// UI/UX redesign (approved palette): the values below are the approved
/// design-system tokens. Contrast ratios are verified by
/// `test/design_system_tokens_test.dart` (WCAG AA: 4.5:1 text, 3:1 UI).
/// Dark note: filled primary buttons keep the existing deep purple with white
/// text (already AA); [brand] is the lighter accent used for links, active
/// navigation and outlines on dark surfaces.
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  final Color surface;
  final Color surfaceAlt;
  final Color surfaceBorder;
  final Color inputBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color textHint;
  final Color textDisabled;
  final Color divider;
  final Color brand;
  final Color success;
  final Color warning;
  final Color danger;
  final Color info;
  final Color successTint;
  final Color warningTint;
  final Color dangerTint;
  final Color infoTint;
  // Text colour to use ON the matching *Tint fill (chips, banners).
  final Color onSuccessTint;
  final Color onWarningTint;
  final Color onDangerTint;
  final Color onInfoTint;
  final LinearGradient heroGradient;

  const AppSemanticColors({
    required this.surface,
    required this.surfaceAlt,
    required this.surfaceBorder,
    required this.inputBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.textHint,
    required this.textDisabled,
    required this.divider,
    required this.brand,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.successTint,
    required this.warningTint,
    required this.dangerTint,
    required this.infoTint,
    required this.onSuccessTint,
    required this.onWarningTint,
    required this.onDangerTint,
    required this.onInfoTint,
    required this.heroGradient,
  });

  static const dark = AppSemanticColors(
    surface: Color(0xFF26235A),
    surfaceAlt: Color(0xFF2F2C6B),
    surfaceBorder: Color(0xFF3D3B6E),
    inputBorder: Color(0xFF8886B8),
    textPrimary: Color(0xFFF5F3FF),
    textSecondary: Color(0xFFC4B5FD),
    textHint: Color(0xFFA5A3C9),
    textDisabled: Color(0xFF6B6A8F),
    divider: Color(0xFF3D3B6E),
    brand: Color(0xFFA78BFA),
    success: Color(0xFF4ADE80),
    warning: Color(0xFFFBBF24),
    danger: Color(0xFFF87171),
    info: Color(0xFF93C5FD),
    successTint: Color(0xFF14532D),
    warningTint: Color(0xFF78350F),
    dangerTint: Color(0xFF7F1D1D),
    infoTint: Color(0xFF1E3A8A),
    onSuccessTint: Color(0xFF86EFAC),
    onWarningTint: Color(0xFFFDE68A),
    onDangerTint: Color(0xFFFCA5A5),
    onInfoTint: Color(0xFFBFDBFE),
    heroGradient: AppColors.heroGradientDark,
  );

  static const light = AppSemanticColors(
    surface: Colors.white,
    surfaceAlt: Color(0xFFF3F0FF),
    surfaceBorder: AppColors.cardBorderLight,
    inputBorder: Color(0xFF8B91A1),
    textPrimary: AppColors.textPrimaryLight,
    textSecondary: Color(0xFF4B5563),
    textHint: Color(0xFF6B7280),
    textDisabled: Color(0xFF9CA3AF),
    divider: AppColors.borderLight,
    brand: Color(0xFF6D28D9),
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    danger: Color(0xFFB91C1C),
    info: Color(0xFF1D4ED8),
    successTint: Color(0xFFDCFCE7),
    warningTint: Color(0xFFFEF3C7),
    dangerTint: Color(0xFFFEE2E2),
    infoTint: Color(0xFFDBEAFE),
    onSuccessTint: Color(0xFF15803D),
    onWarningTint: Color(0xFFB45309),
    onDangerTint: Color(0xFFB91C1C),
    onInfoTint: Color(0xFF1D4ED8),
    heroGradient: AppColors.heroGradientLight,
  );

  @override
  AppSemanticColors copyWith({
    Color? surface,
    Color? surfaceAlt,
    Color? surfaceBorder,
    Color? inputBorder,
    Color? textPrimary,
    Color? textSecondary,
    Color? textHint,
    Color? textDisabled,
    Color? divider,
    Color? brand,
    Color? success,
    Color? warning,
    Color? danger,
    Color? info,
    Color? successTint,
    Color? warningTint,
    Color? dangerTint,
    Color? infoTint,
    Color? onSuccessTint,
    Color? onWarningTint,
    Color? onDangerTint,
    Color? onInfoTint,
    LinearGradient? heroGradient,
  }) {
    return AppSemanticColors(
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      surfaceBorder: surfaceBorder ?? this.surfaceBorder,
      inputBorder: inputBorder ?? this.inputBorder,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textHint: textHint ?? this.textHint,
      textDisabled: textDisabled ?? this.textDisabled,
      divider: divider ?? this.divider,
      brand: brand ?? this.brand,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      info: info ?? this.info,
      successTint: successTint ?? this.successTint,
      warningTint: warningTint ?? this.warningTint,
      dangerTint: dangerTint ?? this.dangerTint,
      infoTint: infoTint ?? this.infoTint,
      onSuccessTint: onSuccessTint ?? this.onSuccessTint,
      onWarningTint: onWarningTint ?? this.onWarningTint,
      onDangerTint: onDangerTint ?? this.onDangerTint,
      onInfoTint: onInfoTint ?? this.onInfoTint,
      heroGradient: heroGradient ?? this.heroGradient,
    );
  }

  @override
  AppSemanticColors lerp(ThemeExtension<AppSemanticColors>? other, double t) {
    if (other is! AppSemanticColors) return this;
    return t < 0.5 ? this : other;
  }
}

extension AppSemanticColorsX on BuildContext {
  AppSemanticColors get colors => Theme.of(this).extension<AppSemanticColors>() ?? AppSemanticColors.dark;
}
