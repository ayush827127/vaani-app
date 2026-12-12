import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_colors.dart';
import '../../features/printer/providers/printer_provider.dart';
import '../../l10n/l10n_extensions.dart';
import '../../features/billing/utils/billing_entry.dart';
import '../../features/billing/widgets/push_to_talk.dart';

class MainShell extends ConsumerStatefulWidget {
  final Widget child;
  const MainShell({super.key, required this.child});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  // Approved navigation (UI/UX redesign): Home, Bills, Speak, Items,
  // Customers. The old drawer is gone; Profile lives behind the avatar on
  // Home, and Reports / AI Manager are Home quick actions. Speak (slot 2) is
  // the voice button, not a route.
  static const _routes = ['/home', '/bills', '', '/inventory', '/customers'];

  static int _indexFromPath(String path) {
    if (path.startsWith('/home')) return 0;
    // New Bill is part of the billing flow, so Bills stays highlighted.
    if (path.startsWith('/bills') || path.startsWith('/billing')) return 1;
    if (path.startsWith('/inventory')) return 3;
    if (path.startsWith('/customers')) return 4;
    // Profile, Reports, AI Manager and other pushed screens are not footer
    // destinations, so nothing lights up as "current".
    return -1;
  }

  @override
  void initState() {
    super.initState();
    // Trigger printer auto-reconnect on shell load (after first frame)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(printerProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final location = GoRouterState.of(context).uri.path;
    final currentIndex = _indexFromPath(location);

    final navBg = isDark ? AppColors.surfaceVariantDark : Colors.white;
    final shadowColor = isDark
        ? Colors.black.withValues(alpha: 0.35)
        : Colors.black.withValues(alpha: 0.08);

    void onTap(int index) {
      final route = _routes[index];
      // Switching between footer tabs uses go() — each tap replaces the
      // shell's current location rather than stacking, so bouncing between
      // tabs can never build a deep or duplicated back stack.
      if (route.isNotEmpty) context.go(route);
    }

    return Scaffold(
      body: widget.child,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: navBg,
          border: Border(top: BorderSide(color: context.colors.divider)),
          boxShadow: [BoxShadow(color: shadowColor, blurRadius: 12)],
        ),
        child: SafeArea(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Row(
              children: [
                ShellNavItem(icon: Icons.home_rounded,          label: l10n.home,      index: 0, current: currentIndex, onTap: onTap, cs: cs),
                ShellNavItem(icon: Icons.receipt_long_rounded,  label: l10n.navBills,  index: 1, current: currentIndex, onTap: onTap, cs: cs),
                _VoiceFAB(label: l10n.speakNav),
                ShellNavItem(icon: Icons.inventory_2_rounded,   label: l10n.items,     index: 3, current: currentIndex, onTap: onTap, cs: cs),
                ShellNavItem(icon: Icons.people_alt_rounded,    label: l10n.customers, index: 4, current: currentIndex, onTap: onTap, cs: cs),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

@visibleForTesting
class ShellNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final int index;
  final int current;
  final void Function(int) onTap;
  final ColorScheme cs;

  const ShellNavItem({
    required this.icon,
    required this.label,
    required this.index,
    required this.current,
    required this.onTap,
    required this.cs,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = current == index;
    final activeColor = context.colors.brand;
    final inactiveColor = context.colors.textSecondary;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: label,
        excludeSemantics: true,
        child: InkWell(
        onTap: () => onTap(index),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: isActive ? activeColor : inactiveColor, size: 24),
            const SizedBox(height: 4),
            // QA-A11Y-01: the bar is a fixed 64dp strip of five slots; at a
            // large system font a word like "Customers" ran past its slot.
            // Cap the scaling and shrink-to-fit rather than overflow.
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: isActive ? activeColor : inactiveColor,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
        ),
        ),
      ),
    );
  }
}

// ─────────────────────────── Voice FAB ───────────────────────────

class _VoiceFAB extends ConsumerStatefulWidget {
  final String label;
  const _VoiceFAB({required this.label});

  @override
  ConsumerState<_VoiceFAB> createState() => _VoiceFABState();
}

class _VoiceFABState extends ConsumerState<_VoiceFAB>
    with TickerProviderStateMixin {
  // Ripple: continuous ring expansion while recording (2 s per cycle)
  late final AnimationController _ripple;
  // Scale: button grows on press (180 ms), shrinks on release
  late final AnimationController _scale;
  // Fade: aura fades in on press (350 ms), fades out on release
  late final AnimationController _fade;

  late final Animation<double> _scaleAnim;
  late final Listenable _allAnims;

  // Button base diameter — 21% larger than the original 48 px
  static const double _kFab = 52.0;
  // Maximum press scale factor (1.0 → 1.25 while held, per spec)
  static const double _kScaleMax = 1.25;
  // Aura rings: expand from button radius out to this maximum (~2.25× the button diameter)
  static const double _kRingMaxRadius = 130.0;

  @override
  void initState() {
    super.initState();

    _ripple = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );

    _scale = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _scaleAnim = Tween<double>(begin: 1.0, end: _kScaleMax).animate(
      CurvedAnimation(parent: _scale, curve: Curves.easeOutCubic),
    );

    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );

    _allAnims = Listenable.merge([_ripple, _scale, _fade]);
  }

  @override
  void dispose() {
    _ripple.dispose();
    _scale.dispose();
    _fade.dispose();
    super.dispose();
  }

  // ─── gesture handlers ───────────────────────────────────────────

  void _recordingChanged(bool recording) {
    if (recording) {
      _scale.forward();
      _ripple..reset()..repeat();
      _fade.forward();
    } else {
      _scale.reverse();
      _ripple.stop();
      _fade.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const ringColor = AppColors.primaryLight;

    return Expanded(
      child: Semantics(
        button: true,
        label: widget.label,
        excludeSemantics: true,
        onTap: () => openVoiceBilling(context, ref),
        child: PushToTalk(
        onRecordingChanged: _recordingChanged,
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openVoiceBilling(context, ref),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedBuilder(
              animation: _allAnims,
              builder: (_, __) {
                final fadeVal = _fade.value;
                final scaleVal = _scaleAnim.value;
                final btnSize = _kFab * scaleVal;

                // Breathing glow: base shadow + pulsing intensification during recording
                final pulse = 0.5 + 0.5 * math.sin(_ripple.value * 2 * math.pi);
                final glowAlpha = 0.32 + 0.32 * fadeVal * pulse;
                final glowBlur = 10.0 + 22.0 * fadeVal * (0.6 + 0.4 * pulse);
                final glowSpread = 1.5 * fadeVal * pulse;

                return Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    // Aura rings painted via CustomPainter — zero widget allocation per ring
                    CustomPaint(
                      painter: _AuraPainter(
                        ripple: _ripple.value,
                        fade: fadeVal,
                        color: ringColor,
                      ),
                      size: Size.zero,
                    ),
                    // Mic FAB button
                    Container(
                      width: btnSize,
                      height: btnSize,
                      decoration: BoxDecoration(
                        gradient: isDark
                            ? const LinearGradient(
                                colors: [AppColors.primaryLight, AppColors.primary],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              )
                            : AppColors.heroGradientLight,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF7C3AED).withValues(alpha: glowAlpha),
                            blurRadius: glowBlur,
                            spreadRadius: glowSpread,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.mic_rounded, color: Colors.white, size: 26),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 2),
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  widget.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: context.colors.brand,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
        ),
      ),
    );
  }
}

// ─────────────────────── Aura ring painter ───────────────────────

class _AuraPainter extends CustomPainter {
  final double ripple;
  final double fade;
  final Color color;

  static const double _kStartR = _VoiceFABState._kFab / 2;   // button radius
  static const double _kEndR   = _VoiceFABState._kRingMaxRadius;

  _AuraPainter({
    required this.ripple,
    required this.fade,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (fade <= 0.01) return;

    // ── Layer 1: inner breathing glow (soft halo around the button) ──────
    // Pulses slightly in size with the ripple cycle so it feels "alive"
    final breathe = 0.5 + 0.5 * math.sin(ripple * 2 * math.pi);
    final glowR = _kStartR * (1.15 + 0.18 * breathe);
    final glowAlpha = 0.30 * fade;
    canvas.drawCircle(
      Offset.zero,
      glowR,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: glowAlpha),
            color.withValues(alpha: glowAlpha * 0.45),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: glowR)),
    );

    // ── Layer 2: three staggered expanding rings ──────────────────────────
    for (final phase in [0.0, 0.34, 0.67]) {
      final p = (ripple + phase) % 1.0;
      final t = Curves.easeOutCubic.transform(p);
      final r = _kStartR + (_kEndR - _kStartR) * t;
      final alpha = (1.0 - t) * fade;

      // Ring-band gradient: transparent core → peak at ~55% radius → fade out
      canvas.drawCircle(
        Offset.zero,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: 0.0),
              color.withValues(alpha: alpha * 0.14),
              color.withValues(alpha: alpha * 0.85),
              color.withValues(alpha: alpha * 0.22),
              color.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.38, 0.56, 0.76, 1.0],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
      );
    }
  }

  @override
  bool shouldRepaint(_AuraPainter old) =>
      old.ripple != ripple || old.fade != fade;
}
