import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vaani/features/inventory/repositories/item_repository.dart';
import 'package:vaani/features/customers/repositories/customer_repository.dart';
import 'package:vaani/features/billing/widgets/voice_activity_overlay.dart';
import 'package:vaani/shared/models/customer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/features/auth/repositories/shop_repository.dart';
import 'package:vaani/features/billing/providers/billing_providers.dart';
import 'package:vaani/features/billing/utils/billing_entry.dart';
import 'package:vaani/features/subscription/repositories/subscription_repository.dart';
import 'package:vaani/features/subscription/services/subscription_api_client.dart';
import 'package:vaani/core/services/voice_capture.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/features/billing/services/action_executor.dart';
import 'package:vaani/features/billing/services/voice_action_parser.dart';
import 'package:vaani/features/billing/widgets/push_to_talk.dart';
import 'package:vaani/features/billing/widgets/voice_sheet_view.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/cart_item.dart';
import 'package:vaani/shared/models/item.dart';

class _Speech {
  final ready = Completer<void>();
  late VoiceCapture attempt;
  int starts = 0;
  int stops = 0;
  int cancels = 0;

  VoiceCapture capture(ValueChanged<String> onWords, {VoidCallback? onEnded}) {
    return attempt = VoiceCapture(
      start: (capture) async {
        await ready.future;
        if (!capture.canStartListening) return false;
        starts++;
        return true;
      },
      stop: () async => stops++,
      cancel: () async => cancels++,
      onWords: onWords,
      onEnded: onEnded ?? () {},
      onClosed: () {},
      finalWait: const Duration(milliseconds: 80),
    );
  }
}

class _Items extends ItemRepository {
  _Items(this.item);
  final Item item;
  @override
  Future<List<Item>> getAllItems(int shopId) async => [item];
}

class _Customers extends CustomerRepository {
  @override
  Future<List<Customer>> getAllCustomers(int shopId) async => [];
}

void main() {
  testWidgets('tap never captures, each hold waits for release and a final transcript',
      (tester) async {
    final speech = _Speech()..ready.complete();
    final submitted = <String>[];
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PushToTalk(
            label: 'Speak',
            control: 'test',
            createCapture: speech.capture,
            onFinished: submitted.add,
            child: const SizedBox(width: 100, height: 56, child: Text('Speak')),
          ),
        ),
      ),
    ));
    final button = find.text('Speak');
    await tester.tap(button);
    await tester.pump();
    expect(speech.starts, 0);

    for (final text in ['two pens', 'three pens']) {
      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 510));
      expect(speech.starts, submitted.length + 1);
      speech.attempt.result('old partial', isFinal: false);
      await gesture.up();
      await tester.pump();
      expect(submitted, isNot(contains('old partial')));
      await tester.tap(button);
      await tester.pump();
      speech.attempt.result(text, isFinal: true);
      speech.attempt.ended();
      speech.attempt.ended();
      await tester.pump();
      expect(submitted.last, text);
    }
    expect(submitted, ['two pens', 'three pens']);
    expect(speech.stops, 2);


    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 510));
    await gesture.cancel();
    await tester.pump();
    speech.attempt.result('cancelled', isFinal: true);
    await tester.pump();
    expect(speech.cancels, 1);
    expect(submitted, hasLength(2));
  });

  testWidgets('voice tap opens New Bill without capture and stays on an open bill',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    getIt.registerSingleton(SubscriptionRepository(
      SubscriptionApiClient(''), ShopRepository(),
    ));
    addTearDown(() => getIt.unregister<SubscriptionRepository>());
    Widget control(BuildContext context, WidgetRef ref) => Scaffold(
      body: TextButton(
        onPressed: () => openBillFromVoiceTap(context, ref),
        child: const Text('Tap microphone'),
      ),
    );
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => Consumer(builder: (c, ref, _) => control(c, ref))),
      GoRoute(path: '/billing', builder: (_, __) => Consumer(builder: (c, ref, _) => control(c, ref))),
    ]);
    addTearDown(router.dispose);
    final scope = ProviderContainer();
    addTearDown(scope.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: scope,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.tap(find.text('Tap microphone'));
    await tester.pumpAndSettle();
    final bill = router.routerDelegate.currentConfiguration.last;
    expect(bill.matchedLocation, '/billing');
    await tester.tap(find.text('Tap microphone'));
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.last, same(bill));
    expect(scope.read(voiceActivityProvider), isNull);
    expect(scope.read(voiceTriggerProvider), isNull);
  });

  testWidgets('live speech and processing share the panel above the footer',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container, child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: Stack(fit: StackFit.expand, children: [VoiceActivityOverlay()]),
          bottomNavigationBar: SizedBox(height: 64, child: Text('Footer microphone')),
        ),
      ),
    ));
    container.read(voiceActivityProvider.notifier).state =
      const VoiceActivity(VoiceActivityPhase.listening, 'first partial');
    await tester.pump();
    expect(find.text('Listening...'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('first partial')).dy,
        lessThan(tester.getTopLeft(find.text('Footer microphone')).dy));
    container.read(voiceActivityProvider.notifier).state =
      const VoiceActivity(VoiceActivityPhase.processing, 'final command');
    await tester.pump();
    expect(find.text('first partial'), findsNothing);
    expect(find.text('final command'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('clear voice commands apply and uncertain or destructive commands show no modal',
      (tester) async {
    dotenv.testLoad(fileInput: 'BACKEND_API_BASE_URL=');
    SharedPreferences.setMockInitialValues({'shop_id': 1});
    final now = DateTime(2026);
    final light = Item(id: 9, shopId: 1, name: 'Green Laser Light',
      sellingPrice: 250, stockQuantity: 48, inventoryEnabled: true,
      createdAt: now, updatedAt: now);
    getIt.registerSingleton<ItemRepository>(_Items(light));
    getIt.registerSingleton<CustomerRepository>(_Customers());
    getIt.registerSingleton<SubscriptionRepository>(
      SubscriptionRepository(SubscriptionApiClient(''), ShopRepository()),
    );
    addTearDown(() => getIt.reset());
    const tts = MethodChannel('flutter_tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tts, (_) async => 1);
    addTearDown(() => messenger.setMockMethodCallHandler(tts, null));
    final response = Completer<http.Response>();
    var requests = 0;
    final parser = VoiceActionParser('http://localhost', 'synthetic', client: MockClient((_) {
      requests++;
      if (requests == 1) return response.future;
      final actions = switch (requests) {
        2 => '[{"action":"set_quantity","item":"Green Laser","quantity":3}]',
        3 => '[{"action":"increase_quantity","item":"Green Laser","quantity":1}]',
        5 => '[{"action":"unknown_item","item":"Atta"}]',
        _ => '[{"action":"remove_item","item":"Green Laser Light"}]',
      };
      return Future.value(http.Response(jsonEncode({'data': {'text': actions}}), 200));
    }));
    final scope = ProviderContainer();
    addTearDown(scope.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: scope,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Stack(children: [BillingScreen(voiceParser: parser), const VoiceActivityOverlay()]),
      ),
    ));
    await tester.pumpAndSettle();
    void submit(String transcript) {
      scope.read(voiceActivityProvider.notifier).state = VoiceActivity(VoiceActivityPhase.processing, transcript);
      scope.read(voiceTriggerProvider.notifier).state = VoiceBillingEntry(transcript);
    }
    submit('दो पीस ग्रीन लेजर लाइट');
    await tester.pump();
    expect(scope.read(cartProvider), isEmpty);
    expect(find.byType(VoiceSheetView), findsNothing);
    response.complete(http.Response(jsonEncode({'data': {
      'text': '[{"action":"set_quantity","item":"Green Laser Light","quantity":2}]',
    }}), 200));
    await tester.pumpAndSettle();
    expect(scope.read(cartProvider).single.quantity, 2);
    expect(scope.read(cartProvider).single.lineTotal, 500);
    expect(scope.read(voiceActivityProvider), isNull);
    expect(find.byType(VoiceSheetView), findsNothing);
    Future<void> clearMessages() async {
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
      await tester.pumpAndSettle();
    }
    await clearMessages();
    submit('Three green laser');
    await tester.pumpAndSettle();
    // Understood but held back: must not claim it was not understood.
    expect(find.textContaining('Not applied by voice'), findsOneWidget);
    expect(find.textContaining("couldn't understand"), findsNothing);
    expect(scope.read(cartProvider).single.quantity, 2);
    expect(find.byType(VoiceSheetView), findsNothing);
    submit('Increase green laser by one');
    await tester.pumpAndSettle();
    expect(scope.read(cartProvider).single.quantity, 3);
    expect(find.byType(VoiceSheetView), findsNothing);
    submit('Remove the green laser light');
    await tester.pumpAndSettle();
    expect(scope.read(cartProvider).single.quantity, 3);
    expect(find.byType(BottomSheet), findsNothing);
    await clearMessages();
    submit('Two atta');
    await tester.pumpAndSettle();
    expect(find.textContaining('Couldn\'t match "Atta"'), findsOneWidget);
    expect(scope.read(cartProvider).single.quantity, 3);
    expect(requests, 5);
  });

  test('a rate-limited parse is reported as unavailable, not misunderstood', () {
    expect(classifyVoiceFailure('[http-429] Rate limit exceeded.'), VoiceFailure.service);
  });

  testWidgets('release while mic startup awaits permission shows no no-speech alert', (tester) async {
    final speech = _Speech();
    final submitted = <String>[];
    final scope = ProviderContainer();
    addTearDown(scope.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: PushToTalk(
          label: 'Speak', control: 'test', createCapture: speech.capture,
          onFinished: submitted.add,
          child: const SizedBox(width: 56, height: 56, child: Text('Speak')),
        )),
      ),
    ));
    final gesture = await tester.startGesture(tester.getCenter(find.text('Speak')));
    await tester.pump(const Duration(milliseconds: 510));
    expect(scope.read(voiceActivityProvider), isNull);
    await gesture.up();
    speech.ready.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(submitted, isEmpty);
    expect(speech.starts, 0);
  });

  testWidgets('accessibility actions start, finish and cancel without an ordinary tap',
      (tester) async {
    final speech = _Speech()..ready.complete();
    final results = <String>[];
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PushToTalk(
        label: 'Speak',
        control: 'test',
        createCapture: speech.capture,
        onFinished: results.add,
        child: const SizedBox(width: 56, height: 56),
      )),
    )));
    VoidCallback action(String label) {
      final semantics = tester.widget<Semantics>(find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Speak',
      ));
      return semantics.properties.customSemanticsActions!.entries
          .singleWhere((entry) => entry.key.label == label).value;
    }
    action('Start recording without holding')();
    await tester.pump();
    speech.attempt.result('two pens', isFinal: true);
    action('Finish recording')();
    await tester.pump();
    expect(results, ['two pens']);
    action('Start recording without holding')();
    await tester.pump();
    action('Cancel recording')();
    await tester.pump();
    expect(speech.cancels, 1);
    expect(results, ['two pens']);
  });

  testWidgets('a second voice command uses the pushed billing route',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    getIt.registerSingleton(SubscriptionRepository(
      SubscriptionApiClient(''), ShopRepository(),
    ));
    addTearDown(() => getIt.unregister<SubscriptionRepository>());
    final received = <String?>[];
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (context, _) => Consumer(
        builder: (context, ref, _) => Scaffold(
          body: TextButton(
            onPressed: () => openVoiceBilling(context, ref, transcript: 'two pens'),
            child: const Text('Home Speak'),
          ),
        ),
      )),
      GoRoute(path: '/billing', builder: (context, state) {
        received.add((state.extra as VoiceBillingEntry).transcript);
        return Consumer(builder: (context, ref, _) {
          ref.listen(voiceTriggerProvider, (_, entry) {
            if (entry != null) received.add(entry.transcript);
          });
          return Scaffold(body: TextButton(
            onPressed: () => openVoiceBilling(context, ref, transcript: 'three pens'),
            child: const Text('Bill Speak'),
          ));
        });
      }),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.tap(find.text('Home Speak'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bill Speak'));
    await tester.pumpAndSettle();
    expect(received, ['two pens', 'three pens']);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Home Speak'), findsOneWidget);
  });

  test('rapid release during initialization never starts the native mic', () async {
    final speech = _Speech();
    final capture = speech.capture((_) {});
    final start = capture.start();
    final result = capture.finish();
    speech.ready.complete();
    expect(await start, isFalse);
    expect(await result, isEmpty);
    expect(speech.starts, 0);
    expect(speech.stops, 0);
  });

  test('platform endpoint preserves one final for explicit finish and ignores late words', () async {
    final speech = _Speech()..ready.complete();
    var ended = 0;
    final words = <String>[];
    final capture = speech.capture(words.add, onEnded: () => ended++);
    await capture.start();
    capture.result('two', isFinal: false);
    capture.result('two pens', isFinal: true);
    capture.ended();
    capture.ended();
    expect(await capture.finish(), 'two pens');
    capture.result('late', isFinal: true);
    expect(ended, 1);
    expect(words, ['two', 'two pens']);
    expect(speech.stops, 0);
  });

  test('recognizer errors finish without submitting partial or late words', () async {
    final speech = _Speech()..ready.complete();
    final capture = speech.capture((_) {});
    await capture.start();
    capture.result('three', isFinal: false);
    capture.failed('error_language_unavailable');
    capture.result('stale command', isFinal: true);
    expect(await capture.finish(), isEmpty);
    expect(capture.nativeError, 'error_language_unavailable');
  });

  testWidgets('language unavailable is explained on release without opening review',
      (tester) async {
    final speech = _Speech()..ready.complete();
    final results = <String>[];
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PushToTalk(
        label: 'Speak',
        control: 'new_bill',
        createCapture: speech.capture,
        onFinished: results.add,
        child: const SizedBox(width: 56, height: 56, child: Text('Speak')),
      )),
    )));
    final gesture = await tester.startGesture(tester.getCenter(find.text('Speak')));
    await tester.pump(const Duration(milliseconds: 510));
    speech.attempt.failed('error_language_unavailable');
    await gesture.up();
    await tester.pump();
    expect(
      find.textContaining('Android speech recognition is unavailable for this language'),
      findsOneWidget,
    );
    expect(results, isEmpty);
  });

  testWidgets('unfinished recognized text is submitted once on release without a modal',
      (tester) async {
    final speech = _Speech()..ready.complete();
    final results = <String>[];
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PushToTalk(
        label: 'Speak',
        control: 'test',
        createCapture: speech.capture,
        onFinished: results.add,
        child: const SizedBox(width: 56, height: 56, child: Text('Speak')),
      )),
    )));
    final gesture = await tester.startGesture(tester.getCenter(find.text('Speak')));
    await tester.pump(const Duration(milliseconds: 510));
    speech.attempt.result('two pens', isFinal: false);
    expect(results, isEmpty);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(results, ['two pens']);
  });

  test('partial-only recognition and silence cannot submit cart commands', () async {
    for (final hasPartial in [false, true]) {
      final speech = _Speech()..ready.complete();
      final attempt = speech.capture((_) {});
      await attempt.start();
      if (hasPartial) attempt.result('five pens', isFinal: false);
      expect(await attempt.finish(), isEmpty);
      expect(attempt.recoverableTranscript, hasPartial ? 'five pens' : '');
    }
  });

  testWidgets('voice review mutates the live cart only after Apply', (tester) async {
    final now = DateTime(2026);
    final pen = Item(
      id: 1, shopId: 1, name: 'Pen', sellingPrice: 12, costPrice: 0,
      gstRate: 0, stockQuantity: 20, inventoryEnabled: true,
      createdAt: now, updatedAt: now,
    );
    const actions = [SetQuantityAction(itemId: 1, itemName: 'Pen', quantity: 3)];
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Consumer(builder: (context, ref, _) {
          final projection = ActionExecutor.preview(actions, ref.watch(cartProvider), {1: pen});
          final l10n = AppLocalizations.of(context);
          return VoiceSheetView(
            phase: VoicePhase.review,
            lines: voiceLinesFor(l10n, actions),
            applyCount: 1,
            reviewItems: [l10n.voiceActSetQty('Pen', projection.single.quantity)],
            reviewSubtotal: 'INR ${projection.single.lineTotal}',
            onApply: () => ActionExecutor(ref: ref, itemsById: {1: pen}).execute(actions),
          );
        })),
      ),
    ));
    expect(find.textContaining('INR 36'), findsOneWidget);
    expect(container.read(cartProvider), isEmpty);
    final apply = find.widgetWithText(FilledButton, 'Apply 1 change(s)');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pump();
    expect(container.read(cartProvider).single.quantity, 3);
    expect(pen.stockQuantity, 20);
  });

  test('review uses the existing cart limits and money without mutating the draft', () {
    final now = DateTime(2026);
    Item item(int id, String name, double price, int stock) => Item(
      id: id, shopId: 1, name: name, sellingPrice: price, costPrice: 0,
      gstRate: 0, inventoryEnabled: true, stockQuantity: stock,
      createdAt: now, updatedAt: now,
    );
    final pen = item(1, 'Pen', 12, 5);
    final biscuit = item(2, 'Biscuit', 10, 12);
    final original = [CartItem(item: pen, quantity: 2)];
    final draft = ActionExecutor.preview([
      const IncreaseQuantityAction(itemId: 1, itemName: 'Pen', delta: 9),
      const SetQuantityAction(itemId: 2, itemName: 'Biscuit', quantity: 3),
      const UpdatePriceAction(itemId: 1, itemName: 'Pen', price: 11),
      const DecreaseQuantityAction(itemId: 1, itemName: 'Pen', delta: 1),
    ], original, {1: pen, 2: biscuit});
    expect(draft.map((line) => line.quantity), [4, 3]);
    expect(draft.fold<double>(0, (sum, line) => sum + line.lineTotal), 74);
    expect(voiceRequiresConfirmation(
      const [IncreaseQuantityAction(itemId: 1, itemName: 'Pen', delta: 1)],
      original,
      [item(1, 'Pen', 12, 1)],
    ), isTrue);
    expect(original.single.quantity, 2);
    expect(original.single.effectivePrice, 12);
    expect(pen.stockQuantity, 5);
    expect(ActionExecutor.preview([const ClearCartAction()], original, {1: pen}), isEmpty);
    expect(original, hasLength(1));
  });
}
