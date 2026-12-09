import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/core/utils/friendly_error.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/widgets/quantity_stepper.dart';
import 'package:vaani/shared/widgets/state_views.dart';
import 'package:vaani/shared/widgets/status_chip.dart';

Widget _host(Widget child, {ThemeData? theme, Locale locale = const Locale('en'), double scale = 1.0, Size size = const Size(360, 640)}) {
  return MaterialApp(
    theme: theme ?? AppTheme.lightTheme,
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
      child: Scaffold(body: Center(child: SizedBox(width: size.width - 32, child: child))),
    ),
  );
}

void main() {
  group('StatusChip', () {
    for (final themeName in ['light', 'dark']) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('renders words without overflow ($themeName, x$scale)', (tester) async {
          await tester.pumpWidget(_host(
            const Wrap(spacing: 6, runSpacing: 6, children: [
              StatusChip(label: 'Part returned', tone: StatusTone.warning, icon: Icons.undo_rounded),
              StatusChip(label: 'Cancelled', tone: StatusTone.danger),
              StatusChip(label: 'Paid', tone: StatusTone.success),
            ]),
            theme: themeName == 'light' ? AppTheme.lightTheme : AppTheme.darkTheme,
            scale: scale,
          ));
          expect(find.text('Part returned'), findsOneWidget);
          expect(tester.takeException(), isNull);
          // Minimum height, not fixed: chip must be at least 24 and may grow.
          expect(tester.getSize(find.byType(StatusChip).first).height, greaterThanOrEqualTo(24));
        });
      }
    }

    testWidgets('long Hindi label wraps instead of overflowing at 2.0x', (tester) async {
      await tester.pumpWidget(_host(
        const StatusChip(label: 'आंशिक वापसी और वापस की गई राशि', tone: StatusTone.warning),
        locale: const Locale('hi'),
        scale: 2.0,
        size: const Size(320, 568),
      ));
      expect(tester.takeException(), isNull);
    });
  });

  group('QuantityStepper', () {
    testWidgets('touch targets are at least 48 x 48 dp and fire callbacks', (tester) async {
      var inc = 0, dec = 0;
      await tester.pumpWidget(_host(QuantityStepper(
        value: 2,
        onIncrement: () => inc++,
        onDecrement: () => dec++,
        incrementLabel: 'Increase quantity',
        decrementLabel: 'Decrease quantity',
      )));
      final plus = find.bySemanticsLabel('Increase quantity');
      final minus = find.bySemanticsLabel('Decrease quantity');
      expect(plus, findsOneWidget);
      expect(minus, findsOneWidget);
      for (final f in [plus, minus]) {
        final size = tester.getSize(f);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      await tester.tap(plus);
      await tester.tap(minus);
      expect(inc, 1);
      expect(dec, 1);
    });

    testWidgets('disabled minus does not fire', (tester) async {
      var dec = 0;
      await tester.pumpWidget(_host(QuantityStepper(
        value: 0,
        onIncrement: () {},
        onDecrement: null,
        incrementLabel: 'Increase quantity',
        decrementLabel: 'Decrease quantity',
      )));
      await tester.tap(find.bySemanticsLabel('Decrease quantity'), warnIfMissed: false);
      expect(dec, 0);
    });
  });

  group('State views', () {
    testWidgets('EmptyView shows message and one action', (tester) async {
      var tapped = false;
      await tester.pumpWidget(_host(EmptyView(
        icon: Icons.receipt_long_rounded,
        message: 'No bills yet',
        actionLabel: 'New Bill',
        onAction: () => tapped = true,
      )));
      expect(find.text('No bills yet'), findsOneWidget);
      await tester.tap(find.text('New Bill'));
      expect(tapped, isTrue);
    });

    testWidgets('ErrorView never shows the raw exception text', (tester) async {
      await tester.pumpWidget(_host(ErrorView(
        error: _FakeNotLinkedToBackendException(),
        onRetry: () {},
      )));
      expect(find.textContaining('NotLinkedToBackendException'), findsNothing);
      expect(find.textContaining("isn't connected to your cloud account"), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('ErrorView is localized in Hindi and survives 2.0x font', (tester) async {
      await tester.pumpWidget(_host(const ErrorView(error: SocketException('Failed host lookup')),
          locale: const Locale('hi'), scale: 2.0, size: const Size(320, 568)));
      expect(find.textContaining('SocketException'), findsNothing);
      expect(find.textContaining('इंटरनेट नहीं है'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('friendlyErrorMessage', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final hi = lookupAppLocalizations(const Locale('hi'));

    test('maps known failure classes to plain language', () {
      expect(friendlyErrorMessage(en, _FakeNotLinkedToBackendException()), en.errNotLinked);
      expect(friendlyErrorMessage(en, const SocketException('x')), en.errNetwork);
      expect(friendlyErrorMessage(en, TimeoutException('slow')), en.errTimeout);
      expect(friendlyErrorMessage(en, 'Internal Server Error'), en.errServer);
    });

    test('unknown errors fall back to a generic sentence, never the raw text', () {
      final msg = friendlyErrorMessage(en, StateError('LateInitializationError: field _x at 0x7f'));
      expect(msg, en.errGeneric);
      expect(msg.contains('LateInitialization'), isFalse);
      expect(friendlyErrorMessage(en, null), en.errGeneric);
    });

    test('Hindi messages exist and differ from English', () {
      expect(friendlyErrorMessage(hi, const SocketException('x')), hi.errNetwork);
      expect(hi.errNetwork, isNot(en.errNetwork));
    });
  });
}

class _FakeNotLinkedToBackendException implements Exception {}
