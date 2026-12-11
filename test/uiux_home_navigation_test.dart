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
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/home/screens/home_screen.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/invoice.dart';
import 'package:vaani/shared/models/item.dart';
import 'package:vaani/shared/widgets/main_shell.dart';
import 'package:vaani/core/utils/money.dart';

/// UX-1: Home (Option A) + approved navigation. Real screen, real SQLite,
/// synthetic data, Noto fonts for realistic text metrics.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Future<void> load(String family, List<String> files) async {
      final l = FontLoader(family);
      for (final f in files) {
        l.addFont(File('assets/fonts/$f').readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await l.load();
    }
    await load('Roboto', ['NotoSans-Regular.ttf', 'NotoSans-Bold.ttf']);
    await load('Inter', ['NotoSans-Regular.ttf', 'NotoSans-Bold.ttf']);
    await load('Poppins', ['NotoSans-Regular.ttf', 'NotoSans-Bold.ttf']);
    await load('NotoSansDevanagari', ['NotoSansDevanagari-Regular.ttf', 'NotoSansDevanagari-Bold.ttf']);
    final mi = FontLoader('MaterialIcons')
      ..addFont(File('C:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
          .readAsBytes()
          .then((b) => ByteData.view(b.buffer)));
    await mi.load();

    SharedPreferences.setMockInitialValues({'shop_id': 1});
    await DatabaseHelper.openInMemoryForTesting();
    final db = await DatabaseHelper.instance.database;
    final ts = DateTime.now().toIso8601String();
    await db.insert('shops', {'id': 1, 'name': 'QA Test Kirana', 'owner_name': 'QA Owner', 'phone': '9000000555', 'created_at': ts, 'updated_at': ts});
    dotenv.testLoad(fileInput: 'BACKEND_API_BASE_URL=http://127.0.0.1:9');
    if (!getIt.isRegistered<ItemRepository>()) setupDI();
    final now = DateTime.now();
    final items = getIt<ItemRepository>();
    final pen = await items.insertItem(Item(shopId: 1, name: 'Pen', sellingPrice: 12, costPrice: 6, gstRate: 0, stockQuantity: 196, reorderLevel: 5, createdAt: now, updatedAt: now));
    final it = (await items.getAllItems(1)).firstWhere((x) => x.id == pen);
    final inv = getIt<InvoiceRepository>();
    final cart = [CartItem(item: it, quantity: 4)];
    final t = Money.computeInvoice([for (final c in cart) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)]);
    final grand = Money.fromPaise(t.grandTotal);
    await inv.createInvoice(
      invoice: Invoice(
          invoiceNumber: await inv.getNextInvoiceNumber(1),
          shopId: 1,
          customerName: 'Walk-in Customer',
          subtotal: Money.fromPaise(t.subtotal),
          grandTotal: grand,
          receivedAmount: grand,
          pendingAmount: 0,
          status: 'paid',
          createdAt: now),
      cartItems: cart,
      paymentTransactions: const [],
    );
  });

  final errors = <String>[];
  void Function(FlutterErrorDetails)? savedHandler;
  late List<String> visited;

  Future<void> pumpHome(WidgetTester tester,
      {bool dark = false, String lang = 'en', double scale = 1.0, Size size = const Size(360, 800)}) async {
    errors.clear();
    visited = [];
    final previous = FlutterError.onError;
    savedHandler = previous;
    FlutterError.onError = (d) => d.exceptionAsString().contains('overflowed') ? errors.add(d.exceptionAsString()) : previous?.call(d);
    addTearDown(() => FlutterError.onError = previous);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
        for (final p in ['/billing', '/profile', '/bills', '/reports', '/ai-manager', '/inventory/add', '/notifications', '/bills/:id', '/customers'])
          GoRoute(
            path: p,
            builder: (_, s) {
              visited.add(s.uri.toString());
              return Scaffold(body: Text('route ${s.uri}'));
            },
          ),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        routerConfig: router,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        locale: Locale(lang),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> reveal(WidgetTester tester, Finder f) =>
      tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);

  void expectNoOverflow() {
    FlutterError.onError = savedHandler; // restore first so a failure is reported cleanly
    final bad = errors.where((e) => e.contains('overflowed')).toList();
    expect(bad, isEmpty, reason: bad.join('\n---\n'));
  }

  group('Home (Option A)', () {
    testWidgets('has visible New Bill and Speak Bill buttons plus the three quick actions', (tester) async {
      await pumpHome(tester);
      expect(find.text('New Bill'), findsOneWidget);
      expect(find.text('Speak Bill'), findsOneWidget);
      await reveal(tester, find.text('Add Item'));
      expect(find.text('Add Item'), findsOneWidget);
      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('AI Manager'), findsOneWidget);
      // Moved to the bottom bar: no duplicate Bills / Items / Customers tiles.
      expect(find.text('Customers'), findsNothing);
    });

    testWidgets('retains sales, profit, bills, collections, account summary and recent bills', (tester) async {
      await pumpHome(tester);
      expect(find.text("Today's Sales"), findsOneWidget);
      expect(find.text("Today's Profit"), findsWidgets);
      expect(find.text('Bills'), findsOneWidget); // metric tile title
      expect(find.text('Collections'), findsOneWidget);
      await reveal(tester, find.text('Account Summary'));
      expect(find.text('View Ledger'), findsOneWidget);
      await reveal(tester, find.text('Recent bills'));
      expect(find.text('Recent bills'), findsOneWidget);
      expect(find.text('Paid'), findsOneWidget); // status in words, not colour alone
    });

    testWidgets('no drawer and no hamburger menu', (tester) async {
      await pumpHome(tester);
      expect(find.byType(Drawer), findsNothing);
      expect(find.byIcon(Icons.menu), findsNothing);
    });

    testWidgets('buttons and avatar navigate to the existing routes', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('New Bill'));
      await tester.pumpAndSettle();
      expect(visited.last, '/billing');
    });

    testWidgets('avatar opens Profile (with an accessible label) ', (tester) async {
      await pumpHome(tester);
      final avatar = find.bySemanticsLabel('Open profile and settings');
      expect(avatar, findsOneWidget);
      final size = tester.getSize(avatar);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(visited.last, '/profile');
    });

    testWidgets('Reports, AI Manager and Add Item stay reachable', (tester) async {
      for (final entry in {'Reports': '/reports', 'AI Manager': '/ai-manager', 'Add Item': '/inventory/add'}.entries) {
        await pumpHome(tester);
        await reveal(tester, find.text(entry.key));
        await tester.pumpAndSettle();
        await tester.tap(find.text(entry.key), warnIfMissed: false);
        await tester.pumpAndSettle();
        // Module gating is fail-open when no subscription status is cached.
        expect(visited.isNotEmpty ? visited.last : '', entry.value, reason: entry.key);
      }
    });

    testWidgets('a recent bill opens its details', (tester) async {
      await pumpHome(tester);
      await reveal(tester, find.text('Paid'));
      await tester.tap(find.text('Paid'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(visited.last, startsWith('/bills/'));
    });

    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('no layout overflow (${dark ? 'dark' : 'light'}, English, x$scale)', (tester) async {
          await pumpHome(tester, dark: dark, scale: scale);
          expectNoOverflow();
        });
      }
    }

    testWidgets('no layout overflow on a 320 px wide phone at 2.0x', (tester) async {
      await pumpHome(tester, scale: 2.0, size: const Size(320, 568));
      expectNoOverflow();
    });

    testWidgets('Hindi: labels are translated and the layout holds at 2.0x', (tester) async {
      await pumpHome(tester, lang: 'hi', scale: 2.0);
      expect(find.text('New Bill'), findsNothing);
      expect(find.text('Speak Bill'), findsNothing);
      expect(find.text('नया बिल'), findsOneWidget);
      await reveal(tester, find.text('हाल के बिल'));
      expect(find.text('हाल के बिल'), findsOneWidget);
      expectNoOverflow();
    });
  });

  group('Bottom navigation (approved: Home, Bills, Speak, Items, Customers)', () {
    Future<GoRouter> pumpShell(WidgetTester tester, {String lang = 'en', double scale = 1.0}) async {
      errors.clear();
      final previous = FlutterError.onError;
      savedHandler = previous;
      FlutterError.onError = (d) => d.exceptionAsString().contains('overflowed') ? errors.add(d.exceptionAsString()) : previous?.call(d);
      addTearDown(() => FlutterError.onError = previous);
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      final router = GoRouter(initialLocation: '/home', routes: [
        ShellRoute(
          builder: (_, __, child) => MainShell(child: child),
          routes: [
            for (final p in ['/home', '/bills', '/inventory', '/customers', '/billing', '/profile'])
              GoRoute(path: p, builder: (_, s) => Center(child: Text('page ${s.uri.path}'))),
          ],
        ),
      ]);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.lightTheme,
          locale: Locale(lang),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      return router;
    }

    for (final scale in [1.0, 2.0]) {
      testWidgets('bottom navigation leaves the routed body visible at $scale', (tester) async {
        await pumpShell(tester, scale: scale);
        expectNoOverflow();
        expect(find.text('page /home').hitTestable(), findsOneWidget);
        expect(tester.getCenter(find.text('Home')).dy, greaterThan(640));
      });
    }

    testWidgets('shows exactly the five approved destinations, no Profile tab, no drawer', (tester) async {
      await pumpShell(tester);
      for (final l in ['Home', 'Bills', 'Speak', 'Items', 'Customers']) {
        expect(find.text(l), findsOneWidget, reason: l);
      }
      expect(find.text('Profile'), findsNothing);
      expect(find.byType(Drawer), findsNothing);
    });

    testWidgets('each footer tab opens its route and is marked selected', (tester) async {
      final router = await pumpShell(tester);
      for (final e in {'Bills': '/bills', 'Items': '/inventory', 'Customers': '/customers', 'Home': '/home'}.entries) {
        await tester.tap(find.text(e.key));
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, e.value);
        final selected = tester.getSemantics(find.bySemanticsLabel(e.key));
        expect(selected.flagsCollection.isSelected.toString(), contains('isTrue'), reason: e.key);
      }
    });

    testWidgets('every footer target is at least 48 dp tall', (tester) async {
      await pumpShell(tester);
      for (final l in ['Home', 'Bills', 'Items', 'Customers']) {
        expect(tester.getSize(find.bySemanticsLabel(l)).height, greaterThanOrEqualTo(48), reason: l);
      }
    });

    testWidgets('bar fits at 2.0x font in English and Hindi', (tester) async {
      await pumpShell(tester, scale: 2.0);
      FlutterError.onError = savedHandler;
      expect(errors.where((e) => e.contains('overflowed')), isEmpty);
      await pumpShell(tester, lang: 'hi', scale: 2.0);
      FlutterError.onError = savedHandler;
      expect(errors.where((e) => e.contains('overflowed')), isEmpty);
      expect(find.text('बोलें'), findsOneWidget);
    });
  });
}
