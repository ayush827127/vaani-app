import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/features/billing/widgets/payment_bottom_sheet.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/item.dart';

/// UX-2: the real New Bill screen on a real in-memory database.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    dotenv.testLoad(fileInput: 'BACKEND_API_BASE_URL=');
    final loader = FontLoader('NotoSansTest')
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync())))
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync())));
    await loader.load();
  });

  late ProviderContainer container;

  setUp(() async {
    // flutter_tts has no platform implementation in tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (call) async => 1);
    SharedPreferences.setMockInitialValues({'shop_id': 1});
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final ts = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': ts, 'updated_at': ts});
    final items = ItemRepository();
    final now = DateTime.now();
    await items.insertItem(Item(
        shopId: 1, name: 'Biscuit', sellingPrice: 30, costPrice: 12, gstRate: 0, stockQuantity: 97, createdAt: now, updatedAt: now));
    await items.insertItem(Item(
        shopId: 1, name: 'Stitching', sellingPrice: 50, costPrice: 0, gstRate: 0, stockQuantity: 0,
        itemType: ItemType.service, inventoryEnabled: false, createdAt: now, updatedAt: now));
    void reg<T extends Object>(T v) {
      if (getIt.isRegistered<T>()) getIt.unregister<T>();
      getIt.registerSingleton<T>(v);
    }
    reg<ItemRepository>(items);
    reg<CustomerRepository>(CustomerRepository());
    reg<SubscriptionRepository>(SubscriptionRepository(SubscriptionApiClient(''), ShopRepository()));
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  Future<void> pumpBill(WidgetTester tester,
      {bool dark = false, String lang = 'en', double scale = 1.0, double w = 360, double h = 800, bool withPhoneInsets = false}) async {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: Center(child: ElevatedButton(onPressed: () => context.push('/billing'), child: const Text('open bill'))),
        ),
      ),
      GoRoute(
        path: '/billing',
        builder: (_, __) => withPhoneInsets
            ? const Scaffold(
                body: BillingScreen(),
                bottomNavigationBar: SizedBox(height: 92),
              )
            : const BillingScreen(),
      ),
      GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Text('home'))),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        theme: AppTheme.lightTheme.copyWith(textTheme: AppTheme.lightTheme.textTheme.apply(fontFamily: 'NotoSansTest')),
        darkTheme: AppTheme.darkTheme.copyWith(textTheme: AppTheme.darkTheme.textTheme.apply(fontFamily: 'NotoSansTest')),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(lang),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, c) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              padding: withPhoneInsets ? const EdgeInsets.only(top: 24) : null,
            ),
          child: c!,
        ),
      ),
    ));
    await tester.tap(find.text('open bill'));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  testWidgets('catalogue shows items; service shows no stock, stock item shows Qty', (tester) async {
    await pumpBill(tester);
    expect(find.text('Biscuit'), findsOneWidget);
    expect(find.text('Stitching'), findsOneWidget);
    expect(find.textContaining('97'), findsOneWidget);
  });

  testWidgets('checkout and New Bill keep the same customer after switching',
      (tester) async {
    final now = DateTime.now();
    final customers = getIt<CustomerRepository>();
    await tester.runAsync(() async {
      for (final (name, due) in [('First Customer', 5.0), ('Second Customer', 8.0)]) {
        await customers.insertCustomer(Customer(
          shopId: 1, name: name, totalOutstanding: due, createdAt: now, updatedAt: now,
        ));
      }
    });
    await pumpBill(tester, w: 320, h: 720);
    expect(tester.widget<TextField>(find.byType(TextField)).decoration!.filled, false);

    Future<void> tapAndLoad(Finder target, Finder result) async {
      await tester.tap(target);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 80));
        if (result.hitTestable().evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(result, findsOneWidget);
    }

    final sheet = find.byType(PaymentBottomSheet);
    final receiveField = find.descendant(of: sheet, matching: find.byType(TextFormField));
    await tapAndLoad(find.text('Walk-in'), find.text('First Customer'));
    await tester.tap(find.text('First Customer'));
    await tester.pumpAndSettle();
    expect(find.text('First Customer'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
    await tester.pump();
    final checkout = find.widgetWithText(FilledButton, 'Pay ₹30.00');
    await tapAndLoad(checkout, sheet);
    expect(tester.widget<TextFormField>(receiveField).controller!.text, '35.00');
    expect(tester.getCenter(receiveField).dy,
        closeTo(tester.getCenter(find.text('Receive Amount')).dy, 1));
    expect(tester.getSize(receiveField).height, greaterThanOrEqualTo(48));

    final search = find.widgetWithText(TextField, 'Search customer...');
    await tapAndLoad(find.text('Change'), search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(search, 'Second');
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text('Second Customer')).dy, lessThan(440));
    await tester.tap(find.text('Second Customer'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(receiveField).controller!.text, '38.00');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Second Customer'), findsOneWidget);
    expect(container.read(cartProvider).length, 1);
    await tapAndLoad(checkout, sheet);
    expect(tester.widget<TextFormField>(receiveField).controller!.text, '38.00');
  });

  testWidgets('six cards and their Add targets fit above the footer on a 360 ? 780 phone',
      (tester) async {
    await tester.runAsync(() async {
      final repository = getIt<ItemRepository>();
      final now = DateTime.now();
      for (var i = 0; i < 4; i++) {
        await repository.insertItem(Item(
          shopId: 1, name: 'Product $i', category: 'Grocery', sellingPrice: 25,
          stockQuantity: 10, createdAt: now, updatedAt: now,
        ));
      }
    });
    await pumpBill(tester, h: 780, withPhoneInsets: true);
    final grid = find.byType(GridView);
    final cards = find.byType(ItemGridCard);
    final viewport = tester.getRect(grid);
    expect(cards, findsNWidgets(6));
    for (var i = 0; i < 6; i++) {
      final card = cards.at(i);
      final rect = tester.getRect(card);
      final add = find.descendant(of: card, matching: find.widgetWithText(FilledButton, 'Add'));
      expect(rect.top, greaterThanOrEqualTo(viewport.top));
      expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
      if (i.isOdd) {
        expect(rect.top, tester.getTopLeft(cards.at(i - 1)).dy);
        expect(rect.left, greaterThan(tester.getTopLeft(cards.at(i - 1)).dx));
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add puts the item in the cart; stepper then controls it; bar shows the total', (tester) async {
    await pumpBill(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
    await tester.pump();
    expect(container.read(cartProvider).length, 1);
    await tester.tap(find.bySemanticsLabel(RegExp('Increase quantity of')).first);
    await tester.pump();
    expect(container.read(cartProvider).first.quantity, 2);
    expect(find.textContaining('60'), findsWidgets); // 2 x 30 in the bottom bar
    expect(find.text('1 item \u00B7 2 units'), findsOneWidget);
    final amount = find.text('₹60.00');
    final pay = find.widgetWithText(FilledButton, 'Pay ₹60.00');
    expect(tester.getTopRight(amount).dx, closeTo(tester.getTopRight(pay).dx, 0.1));

    final discount = find.widgetWithText(OutlinedButton, 'Add Discount');
    final tax = find.widgetWithText(OutlinedButton, 'Tax: ₹0.00');
    expect(tester.getSize(discount).width, closeTo(tester.getSize(tax).width, 0.1));
    final paymentModes = ['Cash', 'UPI', 'Card', 'Credit'].map(
      (label) => find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    );
    for (final mode in paymentModes) {
      expect(tester.getSize(mode).width, closeTo(tester.getSize(paymentModes.first).width, 0.1));
      expect(tester.getSize(mode).height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.bySemanticsLabel(RegExp('Decrease quantity of')).first);
    await tester.pump();
    expect(container.read(cartProvider).first.quantity, 1);
    expect(find.text('1 item \u00B7 1 unit'), findsOneWidget);
  });

  testWidgets('Grid/List choice persists across visits', (tester) async {
    await pumpBill(tester);
    await tester.tap(find.bySemanticsLabel('List'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getBool('billing_grid_view'), false);
    expect(find.byType(ItemListTile), findsWidgets);
    // Leave and come back: the list view is restored.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open bill'));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.byType(ItemListTile), findsWidgets);
    expect(find.byType(ItemGridCard), findsNothing);
  });

  testWidgets('leaving an empty bill needs no confirmation', (tester) async {
    await pumpBill(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('open bill'), findsOneWidget);
  });

  testWidgets('an unfinished bill asks before leaving; Keep editing stays, cart untouched', (tester) async {
    await pumpBill(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Leave this bill?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Leave this bill?'), findsNothing);
    expect(find.byType(BillingScreen), findsOneWidget);
    expect(container.read(cartProvider).length, 1);
  });

  testWidgets('system Back is guarded too; Leave keeps items, Discard clears them', (tester) async {
    await pumpBill(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Add').first);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave this bill?'), findsOneWidget);
    await tester.tap(find.text('Leave, keep items'));
    await tester.pumpAndSettle();
    expect(find.text('open bill'), findsOneWidget);
    expect(container.read(cartProvider).length, 1, reason: 'items are kept as a draft');

    await tester.tap(find.text('open bill'));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard bill'));
    await tester.pumpAndSettle();
    expect(container.read(cartProvider), isEmpty);
    expect(find.text('open bill'), findsOneWidget);
  });

  testWidgets('Hindi: leave dialog and Add are localized', (tester) async {
    await pumpBill(tester, lang: 'hi');
    await tester.tap(find.widgetWithText(FilledButton, 'जोड़ें').first);
    await tester.pump();
    await tester.tap(find.byTooltip('Back').evaluate().isNotEmpty ? find.byTooltip('Back') : find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('यह बिल छोड़ें?'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    for (final lang in ['en', 'hi']) {
      for (final scale in [1.0, 1.3, 2.0]) {
        for (final w in [320.0, 360.0]) {
          testWidgets('no overflow with items in the cart: dark=$dark $lang ${scale}x ${w.toInt()}dp', (tester) async {
            final details = <FlutterErrorDetails>[];
            final prev = FlutterError.onError;
            FlutterError.onError = details.add;
            addTearDown(() => FlutterError.onError = prev);
            await pumpBill(tester, dark: dark, lang: lang, scale: scale, w: w);
            expect(details, isEmpty);
            await tester.tap(find.byType(FilledButton).first);
            await tester.pump();
            await tester.pump();
            FlutterError.onError = prev;
            expect(details.map((d) => d.toString().split('\n').take(30).join('\n')).join('\n----\n'), isEmpty);
          });
        }
      }
    }
  }
}
