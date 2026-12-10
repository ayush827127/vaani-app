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

  testWidgets('quick add saves opening stock through the existing repository',
      (tester) async {
    await open(tester, hindi: false);
    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(3));
    final save = find.widgetWithText(FilledButton, 'Save Item');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    expect(find.text('Item name is required.'), findsOneWidget);
    await tester.enterText(fields.at(0), 'Synthetic Tea');
    await tester.enterText(fields.at(1), '30');
    await tester.enterText(fields.at(2), '12');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await settleIo(tester);
    final saved = (await tester.runAsync(() => items.getAllItems(1)))!.single;
    expect(saved.name, 'Synthetic Tea');
    expect(saved.sellingPrice, 30);
    expect(saved.stockQuantity, 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Hindi quick add renders at 2x and keeps the full editor',
      (tester) async {
    await open(tester, hindi: true);
    final l10n =
        AppLocalizations.of(tester.element(find.byType(AddItemScreen)));
    expect(tester.takeException(), isNull);
    await expectLater(find.byType(AddItemScreen),
        matchesGoldenFile('goldens/quick_item_hi_dark.png'));
    final more = find.widgetWithText(TextButton, l10n.moreOptionsLabel);
    await tester.ensureVisible(more);
    await tester.tap(more);
    await settleIo(tester);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text(l10n.priceInformationLabel), findsOneWidget);
  });
}
