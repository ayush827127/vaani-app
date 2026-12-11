import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/screens/invoice_preview_screen.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/shop.dart';

void main() {
  testWidgets('New Bill from a saved preview resets to the billing shell',
      (tester) async {
    getIt.registerSingleton<ShopRepository>(_FixtureShopRepository());
    addTearDown(() => getIt.reset());
    final root = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: root,
      initialLocation: '/bills',
      routes: [
        ShellRoute(
          builder: (_, __, child) => child,
          routes: [
            GoRoute(
              path: '/bills',
              builder: (context, _) => Scaffold(
                body: TextButton(
                  onPressed: () => context.push('/bills/1'),
                  child: const Text('Open saved bill'),
                ),
              ),
            ),
            GoRoute(
              path: '/billing',
              builder: (_, __) =>
                  const Scaffold(body: Text('Billing catalogue')),
            ),
          ],
        ),
        GoRoute(
          path: '/bills/:id',
          parentNavigatorKey: root,
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => const InvoicePreviewScreen(
                    invoiceData: {
                      'invoiceNumber': 'INV-QA',
                      'invoiceItems': <InvoiceItem>[],
                    },
                  ),
                ),
              ),
              child: const Text('Open preview'),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ));
    await tester.tap(find.text('Open saved bill'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open preview'));
    final newBill = find.text('New Bill');
    for (var attempt = 0; attempt < 8 && newBill.evaluate().isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(newBill, findsOneWidget);
    await tester.ensureVisible(newBill);
    await tester.tap(newBill);
    await tester.pumpAndSettle();
    expect(find.text('Billing catalogue').hitTestable(), findsOneWidget);
    expect(find.byType(InvoicePreviewScreen), findsNothing);
    expect(router.canPop(), isFalse);
  });
}

class _FixtureShopRepository extends ShopRepository {
  @override
  Future<Shop?> getShop() async => null;
}
