import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/inventory/repositories/category_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/inventory/screens/add_item_screen.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late ItemRepository items;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'shop_id': 1});
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final now = DateTime(2026, 12, 10).toIso8601String();
    await db.insert('shops', {
      'id': 1,
      'name': 'Synthetic inventory',
      'owner_name': 'Test',
      'phone': '9000000000',
      'created_at': now,
      'updated_at': now,
    });
    items = ItemRepository();
    getIt.registerSingleton<ItemRepository>(items);
    getIt.registerSingleton<CategoryRepository>(CategoryRepository());
  });
  tearDown(() => getIt.reset());

  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, {required bool hindi}) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
                body: TextButton(
                    onPressed: () => context.push('/add'),
                    child: const Text('Open')),
              )),
      GoRoute(path: '/add', builder: (_, __) => const AddItemScreen()),
    ]);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      locale: Locale(hindi ? 'hi' : 'en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: hindi ? AppTheme.darkTheme : AppTheme.lightTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
    ));
    await tester.tap(find.text('Open'));
    await settleIo(tester);
  }

  testWidgets('full editor saves an item and its opening stock',
      (tester) async {
    await open(tester, hindi: false);
    final l10n = AppLocalizations.of(tester.element(find.byType(AddItemScreen)));

    Finder input(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    Future<void> fill(String label, String value) async {
      final field = input(label);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      tester.testTextInput.hide();
      await tester.pump();
    }

    final next = find.widgetWithText(ElevatedButton, l10n.continueLabel);
    expect(find.text(l10n.priceInformationLabel), findsOneWidget);
    expect(find.widgetWithText(TextButton, l10n.moreOptionsLabel), findsNothing);
    await tester.tap(next);
    await tester.pump();
    expect(find.text(l10n.itemNameRequiredError), findsOneWidget);
    await fill(l10n.itemName, 'Synthetic Tea');
    await fill(l10n.sellingPriceCurrency, '30');
    await tester.tap(next);
    await tester.pumpAndSettle();
    await fill(l10n.initialStockLabel, '12');
    await tester.tap(next);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, l10n.saveItem));
    await settleIo(tester);
    final saved = (await tester.runAsync(() => items.getAllItems(1)))!.single;
    expect(saved.name, 'Synthetic Tea');
    expect(saved.sellingPrice, 30);
    expect(saved.stockQuantity, 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Hindi full editor opens directly at 2x in dark theme',
      (tester) async {
    await open(tester, hindi: true);
    final l10n = AppLocalizations.of(tester.element(find.byType(AddItemScreen)));
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.priceInformationLabel), findsOneWidget);
    expect(find.widgetWithText(TextButton, l10n.moreOptionsLabel), findsNothing);
    await expectLater(find.byType(AddItemScreen),
        matchesGoldenFile('goldens/full_item_hi_dark.png'));
  });
}
