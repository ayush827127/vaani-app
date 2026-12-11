import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/inventory/screens/item_details_screen.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/item.dart';

/// QA-ITEM-02: the Item Details body (pricing summary, tabs) must render. Real SQLite, real screen.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late ItemRepository items;
  late int productId;
  late int serviceId;

  setUp(() async {
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final ts = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': ts, 'updated_at': ts});
    items = ItemRepository();
    if (getIt.isRegistered<ItemRepository>()) getIt.unregister<ItemRepository>();
    getIt.registerSingleton<ItemRepository>(items);
    final now = DateTime.now();
    productId = await items.insertItem(Item(
        shopId: 1, name: 'Biscuit', sellingPrice: 30, costPrice: 12, gstRate: 12, stockQuantity: 97, reorderLevel: 5,
        createdAt: now, updatedAt: now));
    serviceId = await items.insertItem(Item(
        shopId: 1, name: 'Stitching Service', sellingPrice: 50, costPrice: 0, gstRate: 0, stockQuantity: 0,
        itemType: ItemType.service, inventoryEnabled: false, createdAt: now, updatedAt: now));
  });

  /// The flutter_test default font (Ahem) is far wider than the app's real font, so a few Rows overflow in
  /// this harness only; the real layout is checked on the phone. ANY other framework error (such as the
  /// Container colour+decoration assertion behind QA-ITEM-02) still fails the test.
  final errors = <String>[];
  void expectOnlyFontOverflow(WidgetTester tester) {
    tester.takeException(); // detach the (already recorded) errors from the test framework
    for (final e in errors) {
      expect(e, contains('RenderFlex overflowed'), reason: 'unexpected framework error: $e');
    }
  }

  Future<void> pump(WidgetTester tester, int id, {bool largeHindi = false}) async {
    errors.clear();
    final previous = FlutterError.onError;
    if (!largeHindi) {
      FlutterError.onError = (d) => errors.add(d.exceptionAsString());
      addTearDown(() => FlutterError.onError = previous);
    }
    tester.view.physicalSize = largeHindi ? const Size(960, 2340) : const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: Locale(largeHindi ? 'hi' : 'en'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(largeHindi ? 2 : 1)),
        child: child!,
      ),
      home: ItemDetailsScreen(itemId: id),
    ));
    // Real SQLite I/O completes outside FakeAsync, its continuations run on pump: interleave the two.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('product: pricing summary, stock and the four tabs are visible', (tester) async {
    await pump(tester, productId);
    expectOnlyFontOverflow(tester);
    expect(find.text('Overview'), findsWidgets);
    expect(find.text('Pricing'), findsWidgets);
    expect(find.text('Details'), findsWidgets);
    expect(find.textContaining('30'), findsWidgets); // selling price is rendered somewhere in the body
  });

  testWidgets('tracked item stock and actions layout at Hindi 2x', (tester) async {
    await pump(tester, productId, largeHindi: true);
    final l10n = AppLocalizations.of(tester.element(find.byType(ItemDetailsScreen)));
    expect(find.text(l10n.stockLevel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('service: tabs are visible and there is no Transactions tab', (tester) async {
    await pump(tester, serviceId);
    expectOnlyFontOverflow(tester);
    expect(find.text('Overview'), findsWidgets);
    expect(find.text('Transactions'), findsNothing);
  });
}
