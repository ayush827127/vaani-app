import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/ai_manager/screens/ai_manager_screen.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/auth/screens/onboarding_screen.dart';
import 'package:vaani/features/billing/repositories/payment_transaction_repository.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/customers/screens/customer_details_screen.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/customers/screens/customer_list_screen.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/notifications/screens/notifications_screen.dart';
import 'package:vaani/features/printer/screens/printer_settings_screen.dart';
import 'package:vaani/features/reports/repositories/report_repository.dart';
import 'package:vaani/features/reports/screens/reports_screen.dart';
import 'package:vaani/l10n/generated/app_localizations_hi.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/customer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final hi = AppLocalizationsHi();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'shop_id': 1});
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime(2026, 12, 10);
    await db.insert('shops', {
      'id': 1,
      'name': 'Synthetic shop',
      'owner_name': 'QA',
      'phone': '9000000000',
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });
    final customers = CustomerRepository();
    await customers.insertCustomer(Customer(
      shopId: 1,
      name: 'Synthetic customer',
      phone: '9000000001',
      totalOutstanding: 500,
      createdAt: now,
      updatedAt: now,
    ));
    getIt.registerSingleton<CustomerRepository>(customers);
    getIt.registerSingleton<ItemRepository>(ItemRepository());
    getIt.registerSingleton<ReportRepository>(ReportRepository());
    getIt.registerSingleton<InvoiceRepository>(InvoiceRepository());
    getIt.registerSingleton<ShopRepository>(ShopRepository());
    getIt.registerSingleton<PaymentTransactionRepository>(
        PaymentTransactionRepository());
  });
  tearDown(() => getIt.reset());

  Future<void> waitIo(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> show(WidgetTester tester, Widget screen,
      {Size size = const Size(320, 800)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => screen),
      GoRoute(
          path: '/login',
          builder: (_, __) => const Scaffold(body: Text('Login sentinel'))),
    ]);
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('hi'),
      theme: AppTheme.darkTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
    )));
    await waitIo(tester);
  }

  testWidgets('customers can reach balance filters at 2x', (tester) async {
    await show(tester, const CustomerListScreen());
    final chips = find.byType(ChoiceChip);
    expect(chips, findsWidgets);
    await tester.ensureVisible(chips.at(1));
    await tester.tap(chips.at(1));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('reports support 2x selection with readable labels',
      (tester) async {
    await show(tester, const ReportsScreen());
    final picker = find.byType(DropdownButton<int>);
    expect(picker, findsOneWidget);
    final labels = [
      hi.tabSales,
      hi.tabItems,
      hi.tabPayments,
      hi.tabCustomers,
      hi.tabInsights,
    ];
    for (var i = 0; i < labels.length; i++) {
      await tester.tap(picker);
      await tester.pumpAndSettle();
      final option = find.text(labels[i]).last;
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButton<int>>(picker).value, i + 1);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('customer due and ledger actions fit at 2x', (tester) async {
    await show(tester, const CustomerDetailsScreen(customerId: 1));
    final ledger = find.widgetWithText(Tab, hi.ledger);
    await tester.ensureVisible(ledger);
    await tester.pumpAndSettle();
    await tester.tap(ledger);
    await tester.pumpAndSettle();
    expect(find.text(hi.noLedgerEntriesYet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Hindi AI suggestions run the matching offline intent',
      (tester) async {
    await show(tester, const AIManagerScreen());
    final suggest = find.widgetWithText(ActionChip, hi.aiSuggestionTopSeller);
    await tester.ensureVisible(suggest);
    await tester.tap(suggest);
    await waitIo(tester);
    expect(find.text(hi.aiNoSales), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('printer paper options remain reachable at 2x', (tester) async {
    await show(tester, const PrinterSettingsScreen());
    await tester.scrollUntilVisible(find.text(hi.printerPaperWidth), 180);
    final wide = find.widgetWithText(ChoiceChip, '80 mm');
    await tester.scrollUntilVisible(wide, 90);
    await tester.pumpAndSettle();
    await tester.tap(wide);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(wide).selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('notifications shows a localized empty state', (tester) async {
    await show(tester, const NotificationsScreen());
    expect(find.text(hi.notificationsEmptyHint), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding reaches login in two steps at landscape 2x',
      (tester) async {
    await show(tester, const OnboardingScreen(), size: const Size(740, 360));
    await tester.tap(find.text(hi.next));
    await tester.pumpAndSettle();
    await tester.tap(find.text(hi.getStarted));
    await tester.pumpAndSettle();
    expect(find.text('Login sentinel'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
