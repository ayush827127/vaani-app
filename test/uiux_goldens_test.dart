import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/core/theme/app_theme.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/features/billing/widgets/voice_sheet_view.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/models/item.dart';

/// Golden images for the redesigned New Bill card and voice sheet states
/// (light/dark, English/Hindi). Regenerate on purpose with:
///   flutter test --update-goldens test/uiux_goldens_test.dart
void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansTest')
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync())))
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync())));
    await loader.load();
    final dev = FontLoader('NotoSansDeva')
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSansDevanagari-Regular.ttf').readAsBytesSync())));
    try {
      await dev.load();
    } catch (_) {}
  });

  Item item(String name, {int stock = 12, bool inventory = true}) => Item(
        id: 1,
        shopId: 1,
        name: name,
        sellingPrice: 120,
        gstRate: 0,
        costPrice: 1,
        stockQuantity: stock,
        category: 'Grocery',
        inventoryEnabled: inventory,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

  Widget app(Widget child, {required bool dark, required String lang, double w = 360}) {
    ThemeData t(ThemeData base) =>
        base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'NotoSansTest', fontFamilyFallback: const ['NotoSansDeva']));
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: t(AppTheme.lightTheme),
      darkTheme: t(AppTheme.darkTheme),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: Locale(lang),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: SizedBox(width: w - 32, child: child))),
    );
  }

  void screen(WidgetTester tester, double w, double h) {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
  }

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('golden: New Bill cards $mode', (tester) async {
      screen(tester, 360, 420);
      final ext = billingGridMainExtent(1.0);
      Widget card(Item i, int q) => SizedBox(
          height: ext,
          child: ItemGridCard(item: i, cartQty: q, onIncrease: () {}, onDecrease: () {}, onEditPrice: () {}));
      await tester.pumpWidget(app(
        Column(children: [
          Row(children: [
            Expanded(child: card(item('Basmati Rice 1 kg'), 0)),
            const SizedBox(width: 10),
            Expanded(child: card(item('Stitching', inventory: false), 0)),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: card(item('Maggi Noodles'), 3)),
            const SizedBox(width: 10),
            Expanded(child: card(item('Sold-out Soap', stock: 0), 0)),
          ]),
        ]),
        dark: dark,
        lang: 'en',
      ));
      await tester.pump();
      await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/new_bill_cards_$mode.png'));
    });

    for (final lang in ['en', 'hi']) {
      testWidgets('golden: voice sheet states $mode $lang', (tester) async {
        screen(tester, 360, 2200);
        const lines = [
          VoiceLine('Maggi × 3', Icons.shopping_cart_rounded, VoiceLineTone.ok),
          VoiceLine('Payment: UPI', Icons.payment_rounded, VoiceLineTone.ok),
          VoiceLine('Couldn\'t match "zzz" to an item', Icons.help_outline_rounded, VoiceLineTone.error),
        ];
        await tester.pumpWidget(app(
          Column(children: [
            const VoiceSheetView(phase: VoicePhase.listening, transcript: 'teen maggi'),
            const Divider(height: 32),
            VoiceSheetView(
                phase: VoicePhase.review,
                transcript: 'teen maggi upi zzz',
                lines: lines,
                applyCount: 2,
                onApply: () {},
                onSpeakAgain: () {},
                onTranscriptCorrected: (_) {}),
            const Divider(height: 32),
            VoiceSheetView(phase: VoicePhase.offline, transcript: 'teen maggi', onRetry: () {}, onTranscriptCorrected: (_) {}),
            const Divider(height: 32),
            VoiceSheetView(phase: VoicePhase.permissionDenied, onRetry: () {}, onOpenSettings: () {}),
          ]),
          dark: dark,
          lang: lang,
        ));
        await tester.pump();
        await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/voice_states_${mode}_$lang.png'));
      });
    }
  }
}
