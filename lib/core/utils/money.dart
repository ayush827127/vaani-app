// Integer-paise money arithmetic. 1:1 port of backend/src/utils/money.js —
// the parity test (test/money_parity_test.dart) replays fixtures generated
// from the JS module, so the app and the server always agree to the paisa.
//
// POLICY: line = round_half_up(price*qty); discount clamped [0,subtotal] and
// allocated by largest remainder; GST per rate slab on post-discount taxable,
// rounded half-up once per slab; payable = subtotal - discount + gst.
class Money {
  Money._();

  static const int _micro = 1000000;

  /// number -> 1e-6 units (half away from zero at the 6th decimal).
  static int toMicro(num value) {
    if (value.isNaN || value.isInfinite) {
      throw RangeError('not a finite number: $value');
    }
    final s = value.abs().toStringAsFixed(6);
    final parts = s.split('.');
    final micro = int.parse(parts[0]) * _micro + int.parse(parts[1]);
    return value < 0 ? -micro : micro;
  }

  static int _divRoundHalfUp(int num, int den) => (2 * num + den) ~/ (2 * den);

  /// rupees -> integer paise (half-up on the 3rd decimal).
  static int toPaise(num value) {
    final m = toMicro(value);
    final neg = m < 0;
    final p = _divRoundHalfUp(neg ? -m : m, 10000);
    return neg ? -p : p;
  }

  /// integer paise -> rupees (exactly 2 decimals).
  static double fromPaise(int paise) => double.parse((paise / 100).toStringAsFixed(2));

  /// Snaps any rupee amount to a 2-decimal value (kills sub-paisa residue).
  static double round2(num value) => fromPaise(toPaise(value));

  static int rateBp(num rate) => _divRoundHalfUp(toMicro(rate) * 100, _micro);

  static int linePaise(num price, num qty) {
    return _divRoundHalfUp(toMicro(price) * qty.toInt(), 10000);
  }

  static int discountPaise(int subtotal, String type, num value) {
    var d = 0;
    if (type == 'percent') {
      d = _divRoundHalfUp(subtotal * rateBp(value), 10000);
    } else if (type == 'flat') {
      d = toPaise(value);
    }
    if (d < 0) return 0;
    return d > subtotal ? subtotal : d;
  }

  static List<int> allocate(int total, List<int> weights) {
    final sum = weights.fold<int>(0, (a, b) => a + b);
    if (sum == 0 || total == 0) return List<int>.filled(weights.length, 0);
    final floors = <int>[];
    final rems = <MapEntry<int, int>>[];
    for (var i = 0; i < weights.length; i++) {
      final e = total * weights[i];
      final f = e ~/ sum;
      floors.add(f);
      rems.add(MapEntry(i, e - f * sum));
    }
    var left = total - floors.fold<int>(0, (a, b) => a + b);
    rems.sort((a, b) => a.value == b.value ? a.key.compareTo(b.key) : (a.value > b.value ? -1 : 1));
    final out = List<int>.from(floors);
    for (var k = 0; left > 0 && k < rems.length; k++, left--) {
      out[rems[k].key] += 1;
    }
    return out;
  }

  static InvoiceTotals computeInvoice(
    List<MoneyLine> lines, {
    String discountType = 'none',
    num discountValue = 0,
    String taxOverrideType = 'none',
    num taxOverrideValue = 0,
  }) {
    final lineTotals = lines.map((l) => linePaise(l.price, l.qty)).toList();
    final subtotal = lineTotals.fold<int>(0, (a, b) => a + b);
    final discount = discountPaise(subtotal, discountType, discountValue);
    final lineDiscounts = allocate(discount, lineTotals);
    final taxable = <int>[for (var i = 0; i < lineTotals.length; i++) lineTotals[i] - lineDiscounts[i]];
    final taxableTotal = subtotal - discount;

    var gst = 0;
    if (taxOverrideType == 'percent') {
      final v = taxOverrideValue < 0 ? 0 : taxOverrideValue;
      gst = _divRoundHalfUp(taxableTotal * rateBp(v), 10000);
    } else if (taxOverrideType == 'flat') {
      final t = toPaise(taxOverrideValue);
      gst = t < 0 ? 0 : t;
    } else {
      final bySlab = <int, int>{}; // insertion-ordered
      for (var i = 0; i < lines.length; i++) {
        final bp = rateBp(lines[i].gstRate);
        bySlab[bp] = (bySlab[bp] ?? 0) + taxable[i];
      }
      bySlab.forEach((bp, slabTaxable) {
        gst += _divRoundHalfUp(slabTaxable * bp, 10000);
      });
    }
    return InvoiceTotals(
      lineTotals: lineTotals,
      subtotal: subtotal,
      discount: discount,
      taxable: taxable,
      taxableTotal: taxableTotal,
      gst: gst,
      grandTotal: taxableTotal + gst,
    );
  }
}

class MoneyLine {
  final num price;
  final num qty;
  final num gstRate;
  const MoneyLine(this.price, this.qty, this.gstRate);
}

/// All amounts in integer paise.
class InvoiceTotals {
  final List<int> lineTotals;
  final int subtotal;
  final int discount;
  final List<int> taxable;
  final int taxableTotal;
  final int gst;
  final int grandTotal;
  const InvoiceTotals({
    required this.lineTotals,
    required this.subtotal,
    required this.discount,
    required this.taxable,
    required this.taxableTotal,
    required this.gst,
    required this.grandTotal,
  });
}
