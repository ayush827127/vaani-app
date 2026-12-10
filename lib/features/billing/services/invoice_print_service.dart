import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

final invoicePrintServiceProvider = Provider<InvoicePrintService>(
  (ref) => const InvoicePrintService(),
);

class InvoicePrintService {
  const InvoicePrintService();

  Future<bool> printPdf(Uint8List bytes) =>
      Printing.layoutPdf(onLayout: (_) async => bytes);
}
