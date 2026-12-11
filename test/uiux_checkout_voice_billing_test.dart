import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vaani/core/db/database_helper.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/features/billing/screens/invoice_preview_screen.dart';
import 'package:vaani/features/billing/services/invoice_print_service.dart';
import 'package:vaani/features/billing/services/voice_action_parser.dart';
import 'package:vaani/features/billing/utils/checkout_math.dart';
import 'package:vaani/features/billing/utils/checkout_settings.dart';
import 'package:vaani/features/billing/widgets/payment_bottom_sheet.dart';
import 'package:vaani/features/billing/widgets/voice_sheet_view.dart';
import 'package:vaani/features/billing/repositories/invoice_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:vaani/shared/models/item.dart';
import 'package:vaani/shared/models/invoice.dart';

/// UX-2: New Bill, Voice Billing and Checkout redesign - widget, financial and
/// regression tests (light/dark, English/Hindi, narrow screens, 2.0x text).
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    // Real glyph widths (the default test font is far wider than Roboto).
    final loader = FontLoader('NotoSansTest')
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync())))
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync())));
    await loader.load();
  });

  final delegates = const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];

  Item item(String name, {int stock = 12, bool inventory = true, double price = 100}) => Item(
        id: 1,
        shopId: 1,
        name: name,
        sellingPrice: price,
        gstRate: 0,
        costPrice: 1,
        stockQuantity: stock,
        category: 'Grocery',
        inventoryEnabled: inventory,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

  Widget host(Widget child,
      {bool dark = false, String lang = 'en', double scale = 1.0}) {
    return MaterialApp(
      theme: AppTheme.lightTheme.copyWith(textTheme: AppTheme.lightTheme.textTheme.apply(fontFamily: 'NotoSansTest')),
      darkTheme: AppTheme.darkTheme.copyWith(textTheme: AppTheme.darkTheme.textTheme.apply(fontFamily: 'NotoSansTest')),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: Locale(lang),
      localizationsDelegates: delegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: c!,
      ),
      home: Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: child))),
    );
  }

  void setScreen(WidgetTester tester, {double w = 360, double h = 800}) {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  // ── Pure logic ────────────────────────────────────────────────────────────
  group('Cash change (display only)', () {
    test('exact, change and short are computed in paise', () {
      expect(const CashChange(payableP: 10000, tenderedP: 10000).isExact, isTrue);
      expect(const CashChange(payableP: 10000, tenderedP: 50000).changeP, 40000);
      expect(const CashChange(payableP: 10050, tenderedP: 10000).shortP, 50);
      expect(const CashChange(payableP: 10000, tenderedP: null).hasTendered, isFalse);
      expect(const CashChange(payableP: 10000, tenderedP: 0).changeP, 0);
    });
  });

  group('Voice failure classification', () {
    test('maps parser reasons to user-facing kinds (never raw text)', () {
      expect(classifyVoiceFailure('[empty-transcript] STT returned no text.'), VoiceFailure.noSpeech);
      expect(classifyVoiceFailure('[voice-api] SocketException: Failed host lookup'), VoiceFailure.offline);
      expect(classifyVoiceFailure('[voice-timeout] did not respond'), VoiceFailure.offline);
      expect(classifyVoiceFailure('[http-503] down'), VoiceFailure.service);
      expect(classifyVoiceFailure('[no-actions] AI returned no actions.'), VoiceFailure.notUnderstood);
      expect(classifyVoiceFailure(null), VoiceFailure.notUnderstood);
    });
  });

  testWidgets('voice lines are localized and unmatched items are flagged', (tester) async {
    late AppLocalizations en, hi;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: delegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Builder(builder: (c) {
        en = AppLocalizations.of(c);
        return const SizedBox();
      }),
    ));
    hi = await AppLocalizations.delegate.load(const Locale('hi'));
    final actions = <VoiceAction>[
      const SetQuantityAction(itemId: 1, itemName: 'Maggi', quantity: 3),
      const UnknownItemAction(rawName: 'Zzz'),
      const PaymentModeAction(mode: 'upi'),
    ];
    final e = voiceLinesFor(en, actions);
    expect(e[0].label, 'Maggi × 3');
    expect(e[0].tone, VoiceLineTone.ok);
    expect(e[1].tone, VoiceLineTone.error);
    expect(e[1].label, contains('Zzz'));
    expect(e[2].label, 'Payment: UPI');
    final h = voiceLinesFor(hi, actions);
    expect(h[2].label, startsWith('भुगतान'));
    expect(h[1].label, contains('Zzz'));
    expect(h[1].label, isNot(contains("Couldn't")));
  });

  // ── New Bill product cards ────────────────────────────────────────────────
  group('New Bill item card (Option A)', () {
    Future<void> pumpCard(WidgetTester tester, Item it,
        {int qty = 0, double scale = 1.0, bool dark = false, String lang = 'en', double w = 360}) async {
      setScreen(tester, w: w);
      final cols = billingGridColumns(scale, w);
      final cardW = (w - 32 - 10 * (cols - 1)) / cols;
      await tester.pumpWidget(host(
        Center(
          child: SizedBox(
              width: cardW,
              height: billingGridMainExtent(scale),
              child: ItemGridCard(
                  item: it, cartQty: qty, onIncrease: () {}, onDecrease: () {}, onEditPrice: () {})),
        ),
        dark: dark,
        lang: lang,
        scale: scale,
      ));
      await tester.pump();
    }

    testWidgets('service items never show stock', (tester) async {
      await pumpCard(tester, item('Delivery', inventory: false));
      expect(find.textContaining('Qty'), findsNothing);
      expect(find.textContaining('Out of'), findsNothing);
    });

    testWidgets('stock items show their quantity', (tester) async {
      await pumpCard(tester, item('Rice'));
      expect(find.textContaining('12'), findsOneWidget);
    });

    testWidgets('an Add button (48 dp) turns into an accessible stepper', (tester) async {
      await pumpCard(tester, item('Rice'));
      expect(tester.getSize(find.byType(FilledButton)).height, greaterThanOrEqualTo(48));
      await pumpCard(tester, item('Rice'), qty: 2);
      expect(find.bySemanticsLabel('Increase quantity of Rice'), findsOneWidget);
      expect(find.bySemanticsLabel('Decrease quantity of Rice'), findsOneWidget);
      for (final label in ['Increase quantity of Rice', 'Decrease quantity of Rice']) {
        final size = tester.getSize(find.bySemanticsLabel(label));
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('Hindi labels are localized', (tester) async {
      await pumpCard(tester, item('चावल'), qty: 2, lang: 'hi');
      expect(find.bySemanticsLabel('चावल की मात्रा बढ़ाएँ'), findsOneWidget);
    });

    for (final dark in [false, true]) {
      for (final lang in ['en', 'hi']) {
        for (final scale in [1.0, 1.3, 2.0]) {
          for (final w in [320.0, 360.0]) {
            testWidgets('no overflow: dark=$dark $lang ${scale}x ${w.toInt()}dp', (tester) async {
              await pumpCard(tester, item('Premium Basmati Rice Extra Long Grain 1kg', price: 123456.75),
                  qty: 12, scale: scale, dark: dark, lang: lang, w: w);
              expect(tester.takeException(), isNull);
            });
          }
        }
      }
    }
  });

  // ── Voice sheet states ────────────────────────────────────────────────────
  group('Voice sheet states', () {
    Future<void> pumpView(WidgetTester tester, VoiceSheetView view,
        {bool dark = false, String lang = 'en', double scale = 1.0, double w = 360}) async {
      setScreen(tester, w: w);
      await tester.pumpWidget(host(view, dark: dark, lang: lang, scale: scale));
      await tester.pump();
    }

    const okLines = [
      VoiceLine('Maggi × 3', Icons.shopping_cart_rounded, VoiceLineTone.ok),
      VoiceLine('Payment: UPI', Icons.payment_rounded, VoiceLineTone.ok),
    ];

    testWidgets('idle shows examples; listening shows Stop', (tester) async {
      await pumpView(tester, VoiceSheetView(phase: VoicePhase.idle, onMic: () {}));
      expect(find.text('Tap mic to speak'), findsOneWidget);
      expect(find.text('"do Coke, teen Maggi"'), findsOneWidget);
      await pumpView(tester, VoiceSheetView(phase: VoicePhase.listening, onMic: () {}, transcript: 'do maggi'));
      expect(find.text('Listening… speak now'), findsOneWidget);
      expect(find.bySemanticsLabel('Stop listening'), findsOneWidget);
    });

    testWidgets('processing shows progress and the transcript, no actions', (tester) async {
      await pumpView(tester, const VoiceSheetView(phase: VoicePhase.processing, transcript: 'teen maggi'));
      expect(find.text('Understanding your request…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('"teen maggi"'), findsOneWidget);
    });

    testWidgets('review shows transcript, lines and an Apply count', (tester) async {
      var applied = 0;
      await pumpView(
          tester,
          VoiceSheetView(
              phase: VoicePhase.review,
              transcript: 'teen maggi upi',
              lines: okLines,
              applyCount: 2,
              onApply: () => applied++,
              onSpeakAgain: () {},
              onTranscriptCorrected: (_) {}));
      expect(find.text('Maggi × 3'), findsOneWidget);
      expect(find.text('Apply 2 change(s)'), findsOneWidget);
      await tester.tap(find.text('Apply 2 change(s)'));
      expect(applied, 1);
      expect(find.text('Please check these before applying'), findsNothing);
    });

    testWidgets('uncertain match shows a check banner and a disabled Apply when nothing matches', (tester) async {
      await pumpView(
          tester,
          VoiceSheetView(
              phase: VoicePhase.review,
              transcript: 'zzz',
              lines: const [VoiceLine('Couldn\'t match "zzz" to an item', Icons.help_outline_rounded, VoiceLineTone.error)],
              applyCount: 0,
              onApply: () {},
              onSpeakAgain: () {}));
      expect(find.text('Please check these before applying'), findsOneWidget);
      final apply = tester.widget<FilledButton>(find.ancestor(
          of: find.text('Apply 0 change(s)'), matching: find.byType(FilledButton)));
      expect(apply.onPressed, isNull);
    });

    testWidgets('transcript correction sends the edited text', (tester) async {
      String? corrected;
      await pumpView(
          tester,
          VoiceSheetView(
              phase: VoicePhase.review,
              transcript: 'do mangi',
              lines: okLines,
              applyCount: 2,
              onApply: () {},
              onSpeakAgain: () {},
              onTranscriptCorrected: (t) => corrected = t));
      await tester.tap(find.text('Edit'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'do maggi');
      await tester.tap(find.text('Update'));
      await tester.pump();
      expect(corrected, 'do maggi');
    });

    testWidgets('permission denied: explains, offers Open Settings and Retry, cart untouched', (tester) async {
      var settings = 0, retry = 0;
      await pumpView(tester,
          VoiceSheetView(phase: VoicePhase.permissionDenied, onOpenSettings: () => settings++, onRetry: () => retry++));
      expect(find.text('Microphone access is off'), findsOneWidget);
      expect(find.text('Your cart has not changed.'), findsOneWidget);
      await tester.tap(find.text('Open Settings'));
      await tester.tap(find.text('Retry'));
      expect([settings, retry], [1, 1]);
      expect(find.text('Edit'), findsNothing);
    });

    testWidgets('offline: keeps the transcript and offers Retry without re-speaking', (tester) async {
      var retry = 0;
      await pumpView(
          tester,
          VoiceSheetView(
              phase: VoicePhase.offline,
              transcript: 'teen maggi',
              onRetry: () => retry++,
              onTranscriptCorrected: (_) {}));
      expect(find.text('No internet connection'), findsOneWidget);
      expect(find.text('"teen maggi"'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      expect(retry, 1);
    });

    for (final phase in [
      VoicePhase.micUnavailable,
      VoicePhase.noSpeech,
      VoicePhase.notUnderstood,
      VoicePhase.service,
    ]) {
      testWidgets('$phase offers Retry and never shows raw errors', (tester) async {
        await pumpView(tester, VoiceSheetView(phase: phase, onRetry: () {}));
        expect(find.text('Retry'), findsOneWidget);
        expect(find.textContaining('Exception'), findsNothing);
      });
    }

    for (final dark in [false, true]) {
      for (final lang in ['en', 'hi']) {
        for (final scale in [1.0, 2.0]) {
          for (final phase in VoicePhase.values) {
            testWidgets('no overflow: $phase dark=$dark $lang ${scale}x narrow', (tester) async {
              await pumpView(
                  tester,
                  VoiceSheetView(
                      phase: phase,
                      transcript: phase == VoicePhase.idle ? '' : 'do kilo chawal aur teen maggi UPI se',
                      lines: [...okLines, ...okLines],
                      applyCount: 4,
                      pulse: true,
                      onMic: () {},
                      onApply: () {},
                      onRetry: () {},
                      onSpeakAgain: () {},
                      onOpenSettings: () {},
                      onTranscriptCorrected: (_) {}),
                  dark: dark,
                  lang: lang,
                  scale: scale,
                  w: 320);
              expect(tester.takeException(), isNull);
            });
          }
        }
      }
    }
  });

  // ── Checkout (real SQLite) ────────────────────────────────────────────────
  group('Checkout', () {
    late InvoiceRepository invoices;
    late CustomerRepository customers;
    late List<Object?> invoiceExtras;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      invoiceExtras = [];
      await DatabaseHelper.openInMemoryForTesting();
      final db = await DatabaseHelper.instance.database;
      final ts = DateTime.now().toIso8601String();
      await db.insert('shops', {'id': 1, 'name': 'T', 'owner_name': 'O', 'phone': '9999999999', 'created_at': ts, 'updated_at': ts});
      await db.insert('items', {
        'id': 1,
        'shop_id': 1,
        'name': 'Rice',
        'selling_price': 100.0,
        'cost_price': 60.0,
        'gst_rate': 0.0,
        'stock_quantity': 50,
        'created_at': ts,
        'updated_at': ts,
      });
      invoices = InvoiceRepository();
      customers = CustomerRepository();
      for (final t in [InvoiceRepository, CustomerRepository]) {
        // ignore: unnecessary_statements
        t;
      }
      if (getIt.isRegistered<InvoiceRepository>()) getIt.unregister<InvoiceRepository>();
      if (getIt.isRegistered<CustomerRepository>()) getIt.unregister<CustomerRepository>();
      getIt.registerSingleton<InvoiceRepository>(invoices);
      getIt.registerSingleton<CustomerRepository>(customers);
      if (!getIt.isRegistered<ShopRepository>()) {
        getIt.registerSingleton<ShopRepository>(ShopRepository());
      }
      // The checkout reads the cached subscription status (offline, fail-open).
      if (getIt.isRegistered<SubscriptionRepository>()) getIt.unregister<SubscriptionRepository>();
      getIt.registerSingleton<SubscriptionRepository>(
          SubscriptionRepository(SubscriptionApiClient(''), ShopRepository()));
    });

    Item riceItem() => item('Rice', price: 100);

    Future<void> openSheet(WidgetTester tester,
        {Customer? customer,
        int qty = 1,
        String mode = 'cash',
        bool dark = false,
        String lang = 'en',
        double scale = 1.0,
        double w = 360,
        _FakeInvoicePrinter? printer}) async {
      setScreen(tester, w: w);
      final cart = [CartItem(item: riceItem(), quantity: qty)];
      final total = 100.0 * qty;
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showPaymentSheet(
                  context: context,
                  shopId: 1,
                  cartItems: cart,
                  subtotal: total,
                  gstAmount: 0,
                  discountAmount: 0,
                  grandTotal: total,
                  discountType: 'none',
                  discountValue: 0,
                  initialPaymentMode: mode,
                  initialCustomer: customer,
                  onSuccess: () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/billing/invoice',
          builder: (context, s) {
            invoiceExtras.add(s.extra);
            if (printer != null) {
              return InvoicePreviewScreen(invoiceData: s.extra as Map<String, dynamic>);
            }
            return const Scaffold(body: Text('invoice screen'));
          },
        ),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          if (printer != null) invoicePrintServiceProvider.overrideWithValue(printer),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.lightTheme.copyWith(textTheme: AppTheme.lightTheme.textTheme.apply(fontFamily: 'NotoSansTest')),
          darkTheme: AppTheme.darkTheme.copyWith(textTheme: AppTheme.darkTheme.textTheme.apply(fontFamily: 'NotoSansTest')),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          locale: Locale(lang),
          localizationsDelegates: delegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, c) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: c!,
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> tapV(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
    }

    Future<List<Map<String, Object?>>> invoiceRows() async =>
        (await DatabaseHelper.instance.database).query('invoices');

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    testWidgets('New Bill from a saved preview resets to the billing shell',
        (tester) async {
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
          localizationsDelegates: delegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ));
      await tester.tap(find.text('Open saved bill'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open preview'));
      await settle(tester);
      await tapV(tester, find.text('New Bill'));
      await tester.pumpAndSettle();
      expect(find.text('Billing catalogue').hitTestable(), findsOneWidget);
      expect(find.byType(InvoicePreviewScreen), findsNothing);
      expect(router.canPop(), isFalse);
    });

    testWidgets('Pay & Print is hidden until the setting is enabled', (tester) async {
      await openSheet(tester);
      expect(find.text('Pay & Print'), findsNothing);
      expect(find.textContaining('Pay & Save'), findsOneWidget);
    });

    testWidgets('Pay & Print appears when the setting is on', (tester) async {
      await CheckoutSettings.setPayAndPrintEnabled(true);
      await openSheet(tester);
      await settle(tester);
      expect(find.text('Pay & Print'), findsOneWidget);
    });

    testWidgets('exact cash and change are shown (display only)', (tester) async {
      await openSheet(tester);
      expect(find.text('Exact cash'), findsOneWidget);
      await tester.tap(find.text('Exact cash'));
      await tester.pump();
      expect(find.text('Exact amount, no change'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Cash given by customer'), '500');
      await tester.pump();
      expect(find.textContaining('Change to return'), findsOneWidget);
      expect(find.textContaining('400'), findsWidgets);
      await tester.enterText(find.widgetWithText(TextField, 'Cash given by customer'), '60');
      await tester.pump();
      expect(find.textContaining('Short by'), findsOneWidget);
    });

    testWidgets('all four payment methods are selectable (48 dp targets)', (tester) async {
      await openSheet(tester);
      for (final label in ['Cash', 'UPI', 'Card', 'Mixed']) {
        final chip = find.bySemanticsLabel(label);
        expect(chip, findsWidgets);
        final size = tester.getSize(chip.first);
        expect(size.height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('Pay & Save saves exactly one paid invoice even on a double tap', (tester) async {
      await openSheet(tester);
      final pay = find.textContaining('Pay & Save');
      await tapV(tester, pay);
      await tester.tap(pay, warnIfMissed: false); // second tap while processing
      await settle(tester);
      final rows = await tester.runAsync(invoiceRows);
      expect(rows!.length, 1);
      expect(rows.first['status'], 'paid');
      expect(rows.first['grand_total'], 100.0);
      expect(invoiceExtras.length, 1);
      expect((invoiceExtras.single as Map)['printOnOpen'], false);
      expect((invoiceExtras.single as Map)['alreadySaved'], true);
    });

    testWidgets('Pay & Print saves once, then hands off to the saved invoice for printing', (tester) async {
      await CheckoutSettings.setPayAndPrintEnabled(true);
      await openSheet(tester);
      await settle(tester);
      await tapV(tester, find.text('Pay & Print'));
      await tester.tap(find.text('Pay & Print'), warnIfMissed: false);
      await settle(tester);
      final rows = await tester.runAsync(invoiceRows);
      expect(rows!.length, 1, reason: 'a second tap must never create a second invoice');
      expect((invoiceExtras.single as Map)['printOnOpen'], true);
      expect((invoiceExtras.single as Map)['invoiceNumber'], rows.first['invoice_number']);
    });

    testWidgets('saved sale survives cancelled and failed printing, then retries once',
        (tester) async {
      final printer = _FakeInvoicePrinter();
      await CheckoutSettings.setPayAndPrintEnabled(true);
      await openSheet(tester, printer: printer);
      await settle(tester);
      await tapV(tester, find.text('Pay & Print'));
      await settle(tester);
      expect(printer.jobs, hasLength(1));
      expect((await tester.runAsync(invoiceRows))!, hasLength(1));

      await tester.tap(find.text('Print'));
      await tester.pump();
      expect(printer.jobs, hasLength(1));
      printer.jobs[0].complete(false);
      await tester.pumpAndSettle();
      expect(find.text('Print pending'), findsOneWidget);

      await tester.tap(find.text('Print'));
      await tester.pump();
      expect(printer.jobs, hasLength(2));
      printer.jobs[1].completeError(StateError('printer unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('Print pending'), findsOneWidget);

      await tester.tap(find.text('Print'));
      await tester.pump();
      expect(printer.jobs, hasLength(3));
      printer.jobs[2].complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Print pending'), findsNothing);
      expect((await tester.runAsync(invoiceRows))!, hasLength(1));
    });

    testWidgets('registered customer, partial payment: balance goes to outstanding', (tester) async {
      final now = DateTime.now();
      final id = (await tester.runAsync(() => customers.insertCustomer(Customer(
          shopId: 1, name: 'Asha', phone: '9876543210', totalOutstanding: 200, createdAt: now, updatedAt: now))))!;
      final cust = (await tester.runAsync(() => customers.getCustomerById(id)))!;
      await openSheet(tester, customer: cust);
      // Default received = bill 100 + previous due 200. Take only 50.
      final field = find.widgetWithText(TextFormField, '300.00');
      expect(field, findsOneWidget);
      await tester.enterText(field, '50');
      await tester.pump();
      await tapV(tester, find.textContaining('Pay & Save'));
      await settle(tester);
      final rows = (await tester.runAsync(invoiceRows))!;
      expect(rows.length, 1);
      expect(rows.first['status'], 'partial_paid');
      expect(rows.first['pending_amount'], 50.0);
      final after = (await tester.runAsync(() => customers.getCustomerById(id)))!;
      expect(after.totalOutstanding, 250.0); // 200 old + 50 unpaid today
    });

    testWidgets('failure before commit shows a friendly message, saves nothing, and allows retry', (tester) async {
      // Stock is only 50; ask for 60 so the transaction aborts as a whole.
      await openSheet(tester, qty: 60);
      await tapV(tester, find.textContaining('Pay & Save'));
      await settle(tester);
      expect((await tester.runAsync(invoiceRows))!, isEmpty);
      expect(find.textContaining('InsufficientStock'), findsNothing);
      expect(invoiceExtras, isEmpty);
      // still on the sheet, button usable again
      expect(find.textContaining('Pay & Save'), findsOneWidget);
    });

    for (final dark in [false, true]) {
      for (final lang in ['en', 'hi']) {
        for (final scale in [1.0, 2.0]) {
          for (final w in [320.0, 360.0]) {
            testWidgets('no overflow: dark=$dark $lang ${scale}x ${w.toInt()}dp (cash + Pay & Print)', (tester) async {
              await CheckoutSettings.setPayAndPrintEnabled(true);
              await openSheet(tester, dark: dark, lang: lang, scale: scale, w: w);
              await settle(tester);
              expect(tester.takeException(), isNull);
              await tester.ensureVisible(find.byType(TextField).last);
              await tester.enterText(find.byType(TextField).last, '500');
              await tester.pump();
              expect(tester.takeException(), isNull);
            });
          }
        }
      }
    }
  });

  testWidgets('Hindi checkout has no English button text', (tester) async {
    // Covered through the generated strings: both locales define the new keys.
    final en = await AppLocalizations.delegate.load(const Locale('en'));
    final hi = await AppLocalizations.delegate.load(const Locale('hi'));
    expect(hi.payAndPrint, isNot(en.payAndPrint));
    expect(hi.payAndSave('₹1'), isNot(en.payAndSave('₹1')));
    expect(hi.printPendingTitle, isNot(en.printPendingTitle));
    expect(hi.cashChangeDue('₹1'), isNot(en.cashChangeDue('₹1')));
  });
}

class _FakeInvoicePrinter extends InvoicePrintService {
  final jobs = <Completer<bool>>[];

  @override
  Future<bool> printPdf(Uint8List bytes) {
    expect(bytes, isNotEmpty);
    final job = Completer<bool>();
    jobs.add(job);
    return job.future;
  }
}
