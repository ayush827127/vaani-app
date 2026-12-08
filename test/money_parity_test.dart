import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/core/utils/money.dart';

void main() {
  final cases = jsonDecode(File('test/fixtures/invoice_calc_fixtures.json').readAsStringSync()) as List;

  test('QA-FIN-01: 10.01 @5% pays exactly 10.51', () {
    final t = Money.computeInvoice([const MoneyLine(10.01, 1, 5)]);
    expect(t.grandTotal, 1051);
    expect(Money.fromPaise(t.grandTotal), 10.51);
  });

  test('round2 removes sub-paisa residue', () {
    expect(Money.round2(10.5105), 10.51);
    expect(Money.round2(0.005), 0.01);
    expect(Money.round2(10.504999), 10.5);
  });

  test('parity with backend money.js on ${cases.length} fixtures', () {
    for (var i = 0; i < cases.length; i++) {
      final c = cases[i] as Map<String, dynamic>;
      final lines = (c['lines'] as List)
          .map((l) => MoneyLine(l['price'] as num, l['qty'] as num, l['gstRate'] as num))
          .toList();
      final o = (c['opts'] as Map<String, dynamic>?) ?? {};
      final t = Money.computeInvoice(
        lines,
        discountType: (o['discountType'] as String?) ?? 'none',
        discountValue: (o['discountValue'] as num?) ?? 0,
        taxOverrideType: (o['taxOverrideType'] as String?) ?? 'none',
        taxOverrideValue: (o['taxOverrideValue'] as num?) ?? 0,
      );
      final e = c['expect'] as Map<String, dynamic>;
      expect(t.subtotal, e['subtotal'], reason: 'case $i subtotal');
      expect(t.discount, e['discount'], reason: 'case $i discount');
      expect(t.gst, e['gst'], reason: 'case $i gst');
      expect(t.grandTotal, e['grandTotal'], reason: 'case $i grandTotal');
      expect(t.lineTotals, (e['lineTotals'] as List).cast<int>(), reason: 'case $i lines');
      expect(t.taxable, (e['taxable'] as List).cast<int>(), reason: 'case $i taxable');
    }
  });
}
