import '../../core/utils/money.dart';
import 'item.dart';

class CartItem {
  final Item item;
  int quantity;
  double? overridePrice;

  CartItem({required this.item, this.quantity = 1, this.overridePrice});

  double get effectivePrice => overridePrice ?? item.sellingPrice;
  // Rounded to whole paise exactly like the server (Money.linePaise).
  double get lineTotal => Money.fromPaise(Money.linePaise(effectivePrice, quantity));
  // Display-only per-line GST; invoice GST is computed per slab by Money.computeInvoice.
  double get gstAmount => Money.round2(lineTotal * item.gstRate / 100);
  double get lineTotalWithGst => lineTotal + gstAmount;

  CartItem copyWith({int? quantity, double? overridePrice, bool clearPrice = false}) =>
      CartItem(
        item: item,
        quantity: quantity ?? this.quantity,
        overridePrice: clearPrice ? null : (overridePrice ?? this.overridePrice),
      );
}
