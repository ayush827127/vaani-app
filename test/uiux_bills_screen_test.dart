import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/core/utils/formatters.dart';
import 'package:vaani/features/billing/screens/bill_status_chip.dart';
import 'package:vaani/features/billing/screens/bills_screen.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/invoice.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    for (final family in ['Inter', 'Poppins', 'Roboto', 'NotoSansDevanagari']) {
      final filePrefix =
          family == 'NotoSansDevanagari' ? 'NotoSansDevanagari' : 'NotoSans';
      final loader = FontLoader(family);
      for (final weight in ['Regular', 'Bold']) {
        loader.addFont(File('assets/fonts/$filePrefix-$weight.ttf')
            .readAsBytes()
            .then(ByteData.sublistView));
      }
      await loader.load();
    }
    SharedPreferences.setMockInitialValues({'shop_id': 1});
    dotenv.testLoad(fileInput: 'BACKEND_API_BASE_URL=http://127.0.0.1:9');
    setupDI();
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now();
    await db.insert('shops', {
      'id': 1,
      'name': 'Synthetic shop',
      'owner_name': 'Synthetic owner',
      'phone': '9000000555',
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });
    for (var i = 1; i <= 10; i++) {
      final amount = i * 123.0;
      await db.insert(
          'invoices',
          Invoice(
            id: i,
            shopId: 1,
            invoiceNumber: 'TEST-$i',
            customerName: 'Synthetic customer',
            subtotal: amount,
            grandTotal: amount,
            pendingAmount: i.isEven ? 19 : 0,
            receivedAmount: i.isEven ? amount - 19 : amount,
            paymentMode: i.isEven ? 'Credit' : 'Cash',
            createdAt: DateTime(now.year, now.month, 1, 0, i),
          ).toMap());
    }
  });

  Future<void> pumpBills(
    WidgetTester tester, {
    Size size = const Size(360, 780),
    double scale = 1,
    String language = 'en',
    ThemeMode theme = ThemeMode.light,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = GoRouter(
      initialLocation: '/bills',
      routes: [
        GoRoute(
          path: '/bills',
          builder: (_, __) => const Scaffold(
            body: BillsScreen(),
            bottomNavigationBar: SizedBox(height: 92),
          ),
        ),
        GoRoute(
            path: '/bills/:id',
            builder: (_, state) => Scaffold(
                  body: Text('Invoice ${state.pathParameters['id']}'),
                )),
        GoRoute(
            path: '/billing',
            builder: (_, __) => const Scaffold(body: Text('Billing'))),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: theme,
      locale: Locale(language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          padding: const EdgeInsets.only(top: 24),
        ),
        child: child!,
      ),
    ));
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
      if (find.byType(BillStatusChip).evaluate().isNotEmpty) break;
    }
    expect(find.byType(BillStatusChip), findsWidgets);
  }

  Finder amount(int i) =>
      find.text(AppFormatters.formatCurrency(i * 123.0)).last;

  testWidgets('five complete invoice rows fit and trailing columns align',
      (tester) async {
    await pumpBills(tester);
    final statuses = find.byType(BillStatusChip);
    final arrows = find.byIcon(Icons.chevron_right_rounded);
    final viewport = tester.getRect(find.byType(RefreshIndicator));
    for (var row = 0; row < 5; row++) {
      final rowTarget = find
          .ancestor(of: arrows.at(row), matching: find.byType(InkWell))
          .first;
      final rowBounds = tester.getRect(rowTarget);
      expect(rowBounds.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(rowBounds.height, greaterThanOrEqualTo(48));
      expect(tester.getTopRight(statuses.at(row)).dx,
          tester.getTopRight(amount(10 - row)).dx);
      expect(tester.getTopRight(amount(10 - row)).dx,
          tester.getTopRight(amount(10)).dx);
      expect(tester.getTopRight(arrows.at(row)).dx,
          tester.getTopRight(arrows.first).dx);
    }
    await tester.tap(arrows.first);
    await tester.pumpAndSettle();
    expect(find.text('Invoice 10'), findsOneWidget);
  });

  testWidgets('Hindi dark Bills stays usable at 2x on a narrow phone',
      (tester) async {
    await pumpBills(tester,
        size: const Size(320, 720),
        scale: 2,
        language: 'hi',
        theme: ThemeMode.dark);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('आइटम'), findsWidgets);
    final filter =
        find.ancestor(of: find.text('सभी 10'), matching: find.byType(InkWell));
    expect(tester.getSize(filter.first).height, greaterThanOrEqualTo(48));
  });

  testWidgets('search, payment filters, reset and New Bill still work',
      (tester) async {
    await pumpBills(tester);
    await tester.tap(find.text('Cash 5'));
    await tester.pumpAndSettle();
    expect(find.byType(BillStatusChip), findsNWidgets(5));
    await tester.enterText(find.byType(TextField), 'TEST-7');
    await tester.pumpAndSettle();
    expect(find.byType(BillStatusChip), findsOneWidget);
    expect(amount(7), findsOneWidget);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(BillStatusChip), findsNWidgets(10));
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('Billing'), findsOneWidget);
  });
}
