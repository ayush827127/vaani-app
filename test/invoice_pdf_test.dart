import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/features/billing/services/invoice_pdf_helper.dart';
import 'package:vaani/l10n/generated/app_localizations_en.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<int> build(String status, double? pending) async {
    final bytes = await InvoicePdfHelper.buildPdfBytes(
      l10n: AppLocalizationsEn(),
      shop: null,
      invoiceNumber: 'INV-1',
      invoiceDate: DateTime(2026, 12, 7),
      customer: null,
      paymentMode: 'upi',
      status: status,
      items: [(name: 'दूध Milk ₹', qty: 2, price: 25.0, total: 50.0)],
      subtotal: 50,
      gstAmount: 0,
      discountAmount: 0,
      grandTotal: 50,
      pendingAmount: pending,
    );
    return bytes.length;
  }

  test('builds PDF with bundled fonts (₹ and Devanagari) offline', () async {
    expect(await build('paid', 0), greaterThan(1000));
    expect(await build('partial_paid', 20), greaterThan(1000));
  });
}
