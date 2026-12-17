import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/services/voice_capture.dart';
import 'package:vaani/core/utils/constants.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/l10n/generated/app_localizations_en.dart';
import 'package:vaani/l10n/generated/app_localizations_hi.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/item.dart';

class _Items extends ItemRepository {
  @override
  Future<List<Item>> getAllItems(int shopId) async => [];
}

class _Customers extends CustomerRepository {
  @override
  Future<List<Customer>> getAllCustomers(int shopId) async => [];
}

VoiceCapture _capture() => VoiceCapture(
      start: (_) async => true,
      stop: () async {},
      cancel: () async {},
      onClosed: () {},
      onWords: (_) {},
      onEnded: () {},
    );

void main() {
  // QA-VOICE-104: Android reported "done" without ever sending a final result,
  // and every command then waited the whole 4 s backstop.
  for (final endedBeforeRelease in [true, false]) {
    test('a finished recognizer does not hold the command (ended '
        '${endedBeforeRelease ? 'before' : 'after'} release)', () async {
      final capture = _capture();
      await capture.start();
      capture.result('two pens', isFinal: false);
      if (endedBeforeRelease) capture.ended();
      final watch = Stopwatch()..start();
      final finished = capture.finish();
      if (!endedBeforeRelease) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        capture.ended();
      }
      expect(await finished, isEmpty);
      expect(capture.recoverableTranscript, 'two pens');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  }

  test('a final result just after "done" is still preferred', () async {
    final capture = _capture();
    await capture.start();
    capture.result('two', isFinal: false);
    capture.ended();
    final finished = capture.finish();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    capture.result('two pens', isFinal: true);
    expect(await finished, 'two pens');
  });

  // QA-NAV-101
  testWidgets('system back on an empty New Bill with nothing below goes Home',
      (tester) async {
    dotenv.testLoad(fileInput: 'BACKEND_API_BASE_URL=');
    SharedPreferences.setMockInitialValues({'shop_id': 1});
    getIt.registerSingleton<ItemRepository>(_Items());
    getIt.registerSingleton<CustomerRepository>(_Customers());
    getIt.registerSingleton<SubscriptionRepository>(
      SubscriptionRepository(SubscriptionApiClient(''), ShopRepository()),
    );
    addTearDown(() => getIt.reset());
    final router = GoRouter(initialLocation: '/billing', routes: [
      ShellRoute(builder: (_, __, child) => child, routes: [
        GoRoute(path: '/home', builder: (_, __) => const Text('HOME')),
        GoRoute(path: '/billing', builder: (_, __) => const BillingScreen()),
      ]),
    ]);
    addTearDown(router.dispose);
    // Android 13+ only delivers system back to Flutter if the framework has
    // said it will handle it; otherwise the app just closes.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final handlesBack = <bool>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
        handlesBack.add(call.arguments as bool);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ));
    await tester.pumpAndSettle();
    expect(handlesBack.lastOrNull, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
  });

  // QA-VER-101
  test('the version shown in the app matches pubspec.yaml', () {
    final version = RegExp(r'^version: ([^+\s]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())!
        .group(1)!;
    expect(AppConstants.appVersion, version);
    for (final l10n in [AppLocalizationsEn(), AppLocalizationsHi()]) {
      expect(l10n.appFooter(version), contains('v$version'));
    }
    final splash = File('lib/features/auth/screens/splash_screen.dart').readAsStringSync();
    expect(splash, contains('AppConstants.appVersion'));
  });
}
