import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/features/billing/screens/billing_screen.dart';
import 'package:vaani/l10n/generated/app_localizations.dart';
import 'package:vaani/shared/widgets/main_shell.dart' show ShellNavItem;
import 'package:vaani/shared/models/item.dart';

/// P1 QA-A11Y-01: the billing grid must stay usable (no overflow, controls
/// reachable) when the user raises the system font size.
void main() {
  // flutter_test's default font (Ahem) draws every glyph as a full-em square -
  // far wider than real text - so layouts must be measured with a real font.
  // Noto Sans is slightly WIDER than the Roboto Android renders, i.e. this is
  // the conservative choice.
  setUpAll(() async {
    final loader = FontLoader('NotoSansTest')
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Regular.ttf').readAsBytesSync())))
      ..addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoSans-Bold.ttf').readAsBytesSync())));
    await loader.load();
  });

  Item item(String name, {int stock = 12, String? category = 'Grocery', bool inventory = true}) => Item(
        id: 1,
        shopId: 1,
        name: name,
        sellingPrice: 1234.5,
        gstRate: 5,
        costPrice: 1,
        stockQuantity: stock,
        category: category,
        inventoryEnabled: inventory,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );

  // Phone-sized screen; same maths the real grid uses (2 columns, 16 padding, 10 gap).
  Future<void> pumpCard(
    WidgetTester tester, {
    required Item it,
    required double textScale,
    int cartQty = 0,
    double? overridePrice,
    double screenW = 360,
    VoidCallback? onIncrease,
  }) async {
    final cols = billingGridColumns(textScale, screenW);
    final cardW = (screenW - 32 - 10 * (cols - 1)) / cols;
    final cardH = billingGridMainExtent(textScale);
    tester.view.physicalSize = Size(screenW, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'NotoSansTest'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: Size(screenW, 800), textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: cardW,
              height: cardH,
              child: ItemGridCard(
                item: it,
                cartQty: cartQty,
                overridePrice: overridePrice,
                onIncrease: onIncrease ?? () {},
                onDecrease: () {},
                onEditPrice: () {},
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
  }

  test('the grid row grows with the text size (minimum-height model) and never below the 48 dp control', () {
    expect(billingGridMainExtent(1.0), greaterThanOrEqualTo(48 + 60));
    expect(billingGridMainExtent(1.3), greaterThan(billingGridMainExtent(1.0)));
    expect(billingGridMainExtent(2.0), greaterThan(billingGridMainExtent(1.3)));
    expect(billingGridMainExtent(5.0), billingGridMainExtent(3.0)); // capped at 3.0x (beyond the 2.0x requirement)
    expect(billingGridColumns(1.0, 360), 2);
    expect(billingGridColumns(1.8, 360), 1);
    expect(billingGridColumns(1.0, 280), 1);
  });

  final scales = [1.0, 1.3, 1.5, 1.8, 2.0, 3.0];
  final cases = <String, Item>{
    'short name': item('Rice'),
    'very long name': item('Premium Basmati Rice Extra Long Grain Aged 1kg Family Pack'),
    'out of stock': item('Maggi', stock: 0),
    'service (no stock badge)': item('Delivery', inventory: false),
  };

  for (final scale in scales) {
    for (final e in cases.entries) {
      for (final inCart in [false, true]) {
        testWidgets('no overflow at ${scale}x font: ${e.key}${inCart ? ' (in cart, edited price)' : ''}',
            (tester) async {
          await pumpCard(tester,
              it: e.value, textScale: scale, cartQty: inCart ? 12 : 0, overridePrice: inCart ? 99999.99 : null);
          expect(tester.takeException(), isNull, reason: 'layout overflow at ${scale}x');
          // the +/- controls are still on screen and tappable-sized
          final card = tester.getRect(find.byType(ItemGridCard));
          final icons = inCart ? [Icons.add_rounded, Icons.remove_rounded] : [Icons.add_rounded];
          for (final icon in icons) {
            final r = tester.getRect(find.byIcon(icon));
            expect(card.contains(r.center), isTrue, reason: '$icon fell outside its card at ${scale}x');
          }
          // every control is a 48 x 48 dp (minimum) touch target. A button's own
          // InkWell is only the drawn shape; its padded tap target is the button.
          final drawnShapes = find
              .descendant(of: find.byWidgetPredicate((w) => w is ButtonStyleButton), matching: find.byType(InkWell))
              .evaluate()
              .toSet();
          final targets = [
            ...find.byType(InkWell).evaluate().where((b) => !drawnShapes.contains(b)),
            ...find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate(),
          ];
          for (final b in targets) {
            final size = tester.getSize(find.byWidget(b.widget));
            if (b.widget is InkWell && (b.widget as InkWell).onTap == null) continue;
            expect(size.height, greaterThanOrEqualTo(47.9), reason: 'touch target height ${size.height}');
          }
        });
      }
    }
  }

  testWidgets('Add spans the card and takes taps over 48 dp', (tester) async {
    var adds = 0;
    await pumpCard(tester, it: item('Rice'), textScale: 1.0, cartQty: 0, onIncrease: () => adds++);
    final card = tester.getRect(find.byType(ItemGridCard));
    final add = tester.getRect(find.byWidgetPredicate((w) => w is ButtonStyleButton));
    expect(add.width, greaterThan(card.width - 20));
    await tester.tapAt(Offset(add.center.dx, add.top + 2));
    await tester.tapAt(Offset(add.center.dx, add.bottom - 2));
    expect(adds, 2);
  });

  navTests();

  testWidgets('also holds on a narrow 320dp phone at 1.8x', (tester) async {
    await pumpCard(tester,
        it: item('Premium Basmati Rice Extra Long 1kg'), textScale: 1.8, cartQty: 3, overridePrice: 1234.5, screenW: 320);
    expect(tester.takeException(), isNull);
  });
  // Device finding (QA-A11Y-01, List view at 1.8x): the price + stock badge row
  // overflowed by up to 11px. The row now wraps and the tile clamps text scale.
  for (final scale in [1.0, 1.3, 1.8, 2.0]) {
    for (final w in [320.0, 360.0, 411.0]) {
      testWidgets('ItemListTile has no overflow at ${scale}x on ${w.toInt()}dp (in cart, edited price)', (tester) async {
        tester.view.physicalSize = Size(w, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: 'NotoSansTest'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(size: Size(w, 800), textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ItemListTile(
                  item: item('Basmati Rice 1kg Premium Long Grain', stock: 5000),
                  cartQty: 3,
                  overridePrice: 1234.5,
                  onIncrease: () {},
                  onDecrease: () {},
                  onEditPrice: () {},
                ),
              ),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  }
}

/// Bottom navigation labels at large fonts (same QA-A11Y-01 finding).
void navTests() {
  for (final scale in [1.0, 1.3, 1.8, 2.0, 3.0]) {
    testWidgets('bottom-nav label fits its slot at ${scale}x font', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'NotoSansTest'),
        home: MediaQuery(
          data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            bottomNavigationBar: SizedBox(
              height: 64,
              child: Row(children: [
                for (final (i, label) in ['Home', 'Items', 'Customers', 'Profile'].indexed)
                  ShellNavItem(icon: Icons.home, label: label, index: i, current: 0, onTap: (_) {}, cs: const ColorScheme.light()),
              ]),
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      final slot = 360 / 4;
      final visible = tester.getSize(find.byType(FittedBox).at(2)); // "Customers"
      expect(visible.width, lessThanOrEqualTo(slot));
    });
  }

}
