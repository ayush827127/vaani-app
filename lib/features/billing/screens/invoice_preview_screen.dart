import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import 'package:printing/printing.dart' show PdfPreview;
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../shared/widgets/shop_logo_image.dart';
import '../services/invoice_download_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/di/injector.dart';
import '../../../shared/models/cart_item.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/invoice.dart';
import '../repositories/invoice_repository.dart';
import '../../auth/repositories/shop_repository.dart';
import '../../../shared/models/shop.dart';
import '../../../l10n/l10n_extensions.dart';
import '../../printer/providers/printer_provider.dart';
import '../services/invoice_pdf_helper.dart';
import '../services/invoice_print_service.dart';

class InvoicePreviewScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic>? invoiceData;
  final bool showSavedPdf;
  const InvoicePreviewScreen({
    super.key,
    this.invoiceData,
    this.showSavedPdf = false,
  });

  @override
  ConsumerState<InvoicePreviewScreen> createState() => _InvoicePreviewScreenState();
}

class _InvoicePreviewScreenState extends ConsumerState<InvoicePreviewScreen> {
  bool _isSaving = false;
  bool _isSaved = false;
  // Pay & Print: the sale is already committed when this screen opens, so a
  // failed/cancelled print only leaves a retryable "Print pending" notice.
  bool _printPending = false;
  bool _printAttempted = false;
  bool _printing = false;
  bool _busy = false;
  Shop? _shop;
  String _invoiceNumber = '';

  List<CartItem> get _cart => (widget.invoiceData?['cart'] as List<CartItem>?) ?? [];
  List<InvoiceItem>? get _invoiceItems => widget.invoiceData?['invoiceItems'] as List<InvoiceItem>?;
  bool get _isViewMode => _invoiceItems != null;
  Customer? get _customer => widget.invoiceData?['customer'] as Customer?;
  DateTime get _invoiceDate => (widget.invoiceData?['invoiceDate'] as DateTime?) ?? DateTime.now();
  double get _subtotal => (widget.invoiceData?['subtotal'] as double?) ?? 0;
  double get _gstAmount => (widget.invoiceData?['gstAmount'] as double?) ?? 0;
  double get _discountAmount => (widget.invoiceData?['discountAmount'] as double?) ?? 0;
  double get _grandTotal => (widget.invoiceData?['grandTotal'] as double?) ?? 0;
  String get _discountType => (widget.invoiceData?['discountType'] as String?) ?? 'none';
  double get _discountValue => (widget.invoiceData?['discountValue'] as double?) ?? 0;
  String get _paymentMode => (widget.invoiceData?['paymentMode'] as String?) ?? 'cash';
  // True when the invoice was already committed by the checkout sheet.
  bool get _fromCheckout => widget.invoiceData?['alreadySaved'] == true;
  String get _status => (widget.invoiceData?['status'] as String?) ?? AppConstants.statusPaid;
  double get _pendingAmount => (widget.invoiceData?['pendingAmount'] as double?) ?? 0;
  double get _previousDue => (widget.invoiceData?['previousDue'] as double?) ?? 0;
  int get _shopId => (widget.invoiceData?['shopId'] as int?) ?? 1;

  List<({String name, int qty, double price, double total})> get _lineItems {
    final saved = _invoiceItems;
    if (saved != null) {
      return saved
          .map((it) => (name: it.itemName, qty: it.quantity, price: it.sellingPrice, total: it.lineTotal))
          .toList();
    }
    return _cart
        .map((c) => (name: c.item.name, qty: c.quantity, price: c.effectivePrice, total: c.lineTotal))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final shop = await getIt<ShopRepository>().getShop();
    final existingNum = widget.invoiceData?['invoiceNumber'] as String?;
    final num = existingNum ?? await getIt<InvoiceRepository>().getNextInvoiceNumber(_shopId);
    if (!mounted) return;
    setState(() {
      _shop = shop;
      _invoiceNumber = num;
      if (_isViewMode || _fromCheckout) _isSaved = true;
    });
    // Build the PDF in the background right away so Share / Download / Print
    // are instant by the time the user taps them.
    _pdfFuture = _generatePdf();
    _pdfFuture!.catchError((_) => Uint8List(0));
    if (widget.invoiceData?['printOnOpen'] == true && !_printAttempted) {
      _printAttempted = true;
      _runPrintAfterSave();
    }
  }

  Future<void> _runPrintAfterSave() async {
    final ok = await _printSafely();
    if (mounted) setState(() => _printPending = !ok);
  }

  /// Never throws: any printing failure is reported as "not printed" only.
  Future<bool> _printSafely() async {
    _printing = true;
    try {
      return await _printInvoice();
    } catch (e) {
      debugPrint('[Invoice] print failed: $e');
      return false;
    } finally {
      _printing = false;
    }
  }

  Future<void> _retryPrint() async {
    if (_printing) return;
    await _runPrintAfterSave();
  }

  // Cached PDF — generated once, reused by Share, Download and Print.
  Future<Uint8List>? _pdfFuture;
  Future<Uint8List> _pdfBytes() => _pdfFuture ??= _generatePdf();
  Future<Uint8List> _generatePdf() => InvoicePdfHelper.buildPdfBytes(
        l10n: context.l10n,
        shop: _shop,
        invoiceNumber: _invoiceNumber,
        invoiceDate: _invoiceDate,
        customer: _customer,
        paymentMode: _paymentMode,
        status: _status,
        items: _lineItems,
        subtotal: _subtotal,
        gstAmount: _gstAmount,
        discountAmount: _discountAmount,
        grandTotal: _grandTotal,
        previousDue: _previousDue,
        pendingAmount: _pendingAmount,
      );

  Future<void> _saveInvoice() async {
    setState(() => _isSaving = true);
    final invoice = Invoice(
      invoiceNumber: _invoiceNumber,
      shopId: _shopId,
      customerId: _customer?.id,
      customerName: _customer?.name ?? AppConstants.defaultCustomerName,
      subtotal: _subtotal,
      discountType: _discountType,
      discountValue: _discountValue,
      discountAmount: _discountAmount,
      gstAmount: _gstAmount,
      grandTotal: _grandTotal,
      // A "paid" bill must carry what was paid, or the server's integrity
      // check (received + pending == total) rightly rejects it.
      receivedAmount: _grandTotal,
      paymentMode: _paymentMode,
      status: AppConstants.statusPaid,
      createdAt: DateTime.now(),
    );
    await getIt<InvoiceRepository>().createInvoice(
      invoice: invoice,
      cartItems: _cart,
      customerId: _customer?.id,
    );
    setState(() {
      _isSaving = false;
      _isSaved = true;
    });
    _tryAutoPrint(invoice);
  }

  PrintInvoiceData _printData() {
    return PrintInvoiceData(
      shopName: _shop?.name ?? '',
      shopAddress: _shop?.address,
      shopPhone: _shop?.phone,
      shopGstNumber: _shop?.gstNumber,
      customerName: _customer?.name,
      customerPhone: _customer?.phone,
      invoiceNumber: _invoiceNumber,
      invoiceDate: _invoiceDate,
      items: _cart.isNotEmpty
          ? _cart
              .map((c) => PrintLineItem(
                    name: c.item.name,
                    quantity: c.quantity,
                    price: c.effectivePrice,
                    total: c.lineTotal,
                  ))
              .toList()
          : (_invoiceItems ?? [])
              .map((it) => PrintLineItem(
                    name: it.itemName,
                    quantity: it.quantity,
                    price: it.sellingPrice,
                    total: it.lineTotal,
                  ))
              .toList(),
      subtotal: _subtotal,
      gstAmount: _gstAmount,
      discountAmount: _discountAmount,
      grandTotal: _grandTotal,
      paymentMode: _paymentMode,
      upiId: _shop?.upiId,
    );
  }

  void _tryAutoPrint(Invoice invoice) {
    final printerState = ref.read(printerProvider);
    if (!printerState.isConnected) return;
    if (!printerState.settings.autoPrint) return;
    final data = _printData();

    ref.read(printerProvider.notifier).printInvoice(data).then((ok) {
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Invoice saved. Printer connection lost.'),
          behavior: SnackBarBehavior.floating,
        ));
      }
    });
  }

  /// Thermal printer when one is connected, otherwise the system print
  /// dialog with the A4 PDF (existing behaviour, unchanged).
  Future<bool> _printInvoice() async {
    if (ref.read(printerProvider).isConnected) {
      final ok = await ref.read(printerProvider.notifier).printInvoice(_printData());
      if (ok) return true;
      if (!mounted) return false;
      _snack(context.l10n.printPendingTitle);
    }
    final bytes = await _pdfBytes();
    return ref.read(invoicePrintServiceProvider).printPdf(bytes);
  }

  String get _safeFileName =>
      'invoice_${_invoiceNumber.replaceAll(RegExp(r'[/\\:*?"<>|]'), '-')}.pdf';

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Saves the PDF to the public Downloads folder (Android MediaStore) so it
  /// shows up in the file manager, then offers to open it.
  Future<void> _downloadPdf() async {
    final errorMessage = context.l10n.errGeneric;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _pdfBytes();
      var saved = await InvoiceDownloadService.savePdf(bytes, _safeFileName);
      if (saved == null && Platform.isAndroid) {
        // Last resort: let the user pick a location with the system picker.
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Save invoice',
          fileName: _safeFileName,
          bytes: bytes,
          type: FileType.custom,
          allowedExtensions: const ['pdf'],
        );
        if (path != null) saved = SavedDownload(path, _safeFileName);
      }
      if (!mounted) return;
      if (saved == null) {
        _snack(errorMessage);
        return;
      }
      final done = saved;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${done.name} saved to Downloads'),
        backgroundColor: context.colors.success,
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(
          label: 'Open File',
          textColor: Colors.white,
          onPressed: () async {
            final ok = await InvoiceDownloadService.open(done);
            if (!ok) _snack(errorMessage);
          },
        ),
      ));
    } catch (_) {
      _snack(errorMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A friendly, invoice-specific message that goes out with the PDF.
  String get _shareMessage {
    final shopName = (_shop?.name.isNotEmpty ?? false) ? _shop!.name : 'our store';
    final custName = _customer?.name;
    final greeting = (custName != null && custName.isNotEmpty) ? 'Hello $custName,' : 'Hello,';
    final date = AppFormatters.formatDate(_invoiceDate);
    final b = StringBuffer()
      ..writeln(greeting)
      ..writeln()
      ..writeln('Thank you for shopping at $shopName! '
          'Please find your invoice $_invoiceNumber dated $date for '
          '${AppFormatters.formatCurrency(_grandTotal)} attached.');
    if (_pendingAmount > 0.005) {
      b.writeln();
      b.writeln('Balance due on this invoice: ${AppFormatters.formatCurrency(_pendingAmount)}.');
    } else if (_status == AppConstants.statusPaid) {
      b.writeln();
      b.writeln('Payment received in full — thank you!');
    }
    b
      ..writeln()
      ..write('We look forward to serving you again.\n— $shopName');
    return b.toString();
  }

  Future<void> _shareInvoice() async {
    final errorMessage = context.l10n.errGeneric;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _pdfBytes();
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$_safeFileName');
      await file.writeAsBytes(bytes);
      if (!mounted) return;
      // Standard native share: the PDF plus a message and subject. Apps that
      // support text with attachments (e.g. email) use them; others may
      // show only the PDF.
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        text: _shareMessage,
        subject: 'Invoice $_invoiceNumber',
      ));
    } catch (_) {
      _snack(errorMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Plain-text invoice details for chat/SMS — an optional, separate action.
  String get _summaryText {
    final fmt = AppFormatters.formatCurrency;
    final shopName = (_shop?.name.isNotEmpty ?? false) ? _shop!.name : 'Invoice';
    final b = StringBuffer();
    b.writeln('*$shopName*');
    if (_shop?.phone.isNotEmpty ?? false) b.writeln('Phone: ${_shop!.phone}');
    b.writeln();
    b.writeln('Invoice: $_invoiceNumber');
    b.writeln('Date: ${AppFormatters.formatDate(_invoiceDate)} ${AppFormatters.formatTime(_invoiceDate)}');
    b.writeln('Customer: ${_customer?.name ?? 'Walk-in Customer'}');
    b.writeln();
    for (final it in _lineItems) {
      b.writeln('${it.name}  ${it.qty} x ${fmt(it.price)} = ${fmt(it.total)}');
    }
    b.writeln();
    b.writeln('Subtotal: ${fmt(_subtotal)}');
    if (_discountAmount > 0) b.writeln('Discount: -${fmt(_discountAmount)}');
    if (_gstAmount > 0) b.writeln('GST: ${fmt(_gstAmount)}');
    b.writeln('*Total: ${fmt(_grandTotal)}*');
    if (_pendingAmount > 0.005) {
      b.writeln('Paid: ${fmt((_grandTotal - _pendingAmount).clamp(0, _grandTotal).toDouble())}');
      b.writeln('Balance due: ${fmt(_pendingAmount)}');
    } else if (_status == AppConstants.statusPaid) {
      b.writeln('Status: Paid');
    }
    b.writeln();
    b.write('Thank you for shopping with us!');
    return b.toString();
  }

  Future<void> _shareSummary() async {
    final errorMessage = context.l10n.errGeneric;
    try {
      await SharePlus.instance.share(ShareParams(
        text: _summaryText,
        subject: 'Invoice $_invoiceNumber',
      ));
    } catch (_) {
      _snack(errorMessage);
    }
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  String get _statusText {
    switch (_status) {
      case 'paid':
        return 'PAID';
      case 'partial_paid':
        return 'PARTIAL';
      case 'cancelled':
        return 'CANCELLED';
      default:
        return 'PENDING';
    }
  }

  bool get _owesMoney =>
      _status != AppConstants.statusPaid && _status != 'cancelled' && _pendingAmount > 0.005;

  // Same rule as the PDF: UPI invoices carry the QR (balance if owed,
  // otherwise the total, labelled as already paid).
  bool get _showQr =>
      _paymentMode == 'upi' && _status != 'cancelled' && (_shop?.upiId?.isNotEmpty ?? false);

  double get _qrAmount => _owesMoney ? _pendingAmount : _grandTotal;

  Widget _kv(AppSemanticColors c, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 62,
                child: Text(label, style: TextStyle(color: c.textSecondary, fontSize: 11.5))),
            Text(': ', style: TextStyle(color: c.textSecondary, fontSize: 11.5)),
            Expanded(child: Text(value, style: TextStyle(color: c.textPrimary, fontSize: 11.5))),
          ],
        ),
      );

  Widget _sum(AppSemanticColors c, String label, String value,
      {bool bold = false, double size = 12.5, Color? color}) {
    final st = TextStyle(
        color: color ?? c.textPrimary,
        fontSize: size,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label, style: st), const SizedBox(width: 12), Text(value, style: st)],
      ),
    );
  }

  Widget _cell(AppSemanticColors c, String t,
      {bool bold = false, TextAlign align = TextAlign.left, bool header = false}) =>
      Container(
        color: header ? c.surfaceBorder.withValues(alpha: 0.5) : null,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Text(t,
            textAlign: align,
            style: TextStyle(
                color: c.textPrimary,
                fontSize: 11.5,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
      );

  /// Mirrors the PDF layout (see InvoicePdfHelper) section for section.
  Widget _invoiceCard(BuildContext context) {
    final c = context.colors;
    final l10n = context.l10n;
    final fmt = AppFormatters.formatCurrency;
    final shop = _shop;
    final items = _lineItems;
    final date = _invoiceDate;
    final logo = resolveShopLogoImage(logoPath: shop?.logoPath, logoUrl: shop?.logoUrl, size: 70);
    final grey = TextStyle(color: c.textSecondary, fontSize: 11.5);
    Widget center(String t, [TextStyle? st]) =>
        Text(t, textAlign: TextAlign.center, style: st ?? grey);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (logo != null) ...[
            Center(child: ClipOval(child: SizedBox(width: 70, height: 70, child: logo))),
            const SizedBox(height: 8),
          ],
          center(shop?.name ?? l10n.shopFallback,
              TextStyle(color: c.textPrimary, fontSize: 20, fontWeight: FontWeight.w800)),
          if (shop != null && shop.ownerName.isNotEmpty)
            center(shop.ownerName, TextStyle(color: c.textPrimary, fontSize: 12.5)),
          if (shop?.address != null && shop!.address!.isNotEmpty) center('Address: ${shop.address}'),
          if (shop != null && shop.phone.isNotEmpty) center('Phone: ${shop.phone}'),
          if (shop?.gstNumber != null && shop!.gstNumber!.isNotEmpty) center('GSTIN: ${shop.gstNumber}'),
          const SizedBox(height: 10),
          Divider(color: c.textSecondary, thickness: 1.5, height: 1.5),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(children: [
                  _kv(c, 'Invoice No', _invoiceNumber),
                  _kv(c, 'Date', AppFormatters.formatDate(date)),
                  _kv(c, 'Time', AppFormatters.formatTime(date)),
                ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(children: [
                  _kv(c, 'Customer', _customer?.name ?? l10n.walkInCustomer),
                  if (_customer?.phone != null) _kv(c, 'Phone', _customer!.phone!),
                  _kv(c, 'Payment', localizedPaymentMode(l10n, _paymentMode)),
                  _kv(c, 'Status', _statusText),
                ]),
              ),
            ],
          ),
          Divider(color: c.divider, height: 16),
          Table(
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder.all(color: c.surfaceBorder, width: 0.6),
            columnWidths: const {
              0: FlexColumnWidth(4),
              1: FixedColumnWidth(34),
              2: FixedColumnWidth(66),
              3: FixedColumnWidth(70),
            },
            children: [
              TableRow(children: [
                _cell(c, l10n.itemHeader, bold: true, header: true),
                _cell(c, l10n.qtyHeader, bold: true, header: true, align: TextAlign.center),
                _cell(c, l10n.rateHeader, bold: true, header: true, align: TextAlign.right),
                _cell(c, l10n.totalHeader, bold: true, header: true, align: TextAlign.right),
              ]),
              for (final it in items)
                TableRow(children: [
                  _cell(c, it.name),
                  _cell(c, '${it.qty}', align: TextAlign.center),
                  _cell(c, fmt(it.price), align: TextAlign.right),
                  _cell(c, fmt(it.total), align: TextAlign.right),
                ]),
            ],
          ),
          Divider(color: c.divider, height: 16),
          _sum(c, l10n.subtotal, fmt(_subtotal)),
          if (_discountAmount > 0) _sum(c, l10n.discount, '-${fmt(_discountAmount)}'),
          if (_gstAmount > 0) _sum(c, l10n.gst, fmt(_gstAmount)),
          Divider(color: c.textSecondary, height: 14),
          _sum(c, l10n.grandTotal, fmt(_grandTotal), bold: true, size: 15),
          if (_pendingAmount > 0.005) ...[
            _sum(c, 'Paid', fmt((_grandTotal - _pendingAmount).clamp(0, _grandTotal).toDouble())),
            _sum(c, 'Balance Due', fmt(_pendingAmount), bold: true, color: c.danger),
          ],
          if (_previousDue > 0) ...[
            _sum(c, l10n.previousDue, fmt(_previousDue)),
            _sum(c, l10n.totalPayableLabel, fmt(_grandTotal + _previousDue), bold: true, size: 15),
          ],
          const SizedBox(height: 6),
          Divider(color: c.textSecondary, thickness: 1.5, height: 1.5),
          if (_showQr) ...[
            const SizedBox(height: 10),
            center(_owesMoney ? l10n.scanToPayUpi : 'Paid via UPI',
                TextStyle(color: c.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(4),
                child: QrImageView(
                  data:
                      'upi://pay?pa=${shop!.upiId}&pn=${Uri.encodeComponent(shop.name)}&am=${_qrAmount.toStringAsFixed(2)}&cu=INR',
                  size: 110,
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
            const SizedBox(height: 4),
            center(shop.upiId ?? ''),
            center('${_owesMoney ? 'Amount due' : 'Amount paid'}: ${fmt(_qrAmount)}',
                TextStyle(color: c.textPrimary, fontSize: 11.5)),
          ],
          const SizedBox(height: 12),
          center(_pdfThanks(l10n.thankYouShopping),
              TextStyle(color: c.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w700)),
          center('Visit us again!'),
          const SizedBox(height: 4),
          center(l10n.generatedByVaani, TextStyle(color: c.textHint, fontSize: 10)),
        ],
      ),
    );
  }

  String _pdfThanks(String t) =>
      t.replaceAll(RegExp(r'[\u{10000}-\u{10FFFF}☀-➿️]', unicode: true), '').trim();

  /// Share / Download / Print in one row: equal widths, labels scale down
  /// on narrow screens instead of wrapping.
  Widget _actionBar(BuildContext context) {
    final l10n = context.l10n;
    final ready = _shop != null && _invoiceNumber.isNotEmpty;
    Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: OutlinedButton(
            onPressed: ready && !_busy ? onTap : null,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
              minimumSize: const Size(0, 48),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 18),
                const SizedBox(width: 6),
                Text(label, maxLines: 1),
              ]),
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.colors.surfaceBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_printPending && _isSaved)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: context.colors.warningTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.print_disabled_rounded, size: 20, color: context.colors.onWarningTint),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l10n.printPendingTitle,
                          style: TextStyle(
                              color: context.colors.onWarningTint, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(l10n.printPendingBody,
                          style: TextStyle(color: context.colors.onWarningTint, fontSize: 13)),
                    ]),
                  ),
                ]),
              ),
            if (!_isSaved)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveInvoice,
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Text(l10n.confirmSaveInvoice),
                ),
              )
            else ...[
              Row(children: [
                action(Icons.share_rounded, l10n.invShare, _shareInvoice),
                const SizedBox(width: 8),
                action(Icons.download_rounded, l10n.download, _downloadPdf),
                const SizedBox(width: 8),
                action(Icons.print_rounded, l10n.invPrint, _retryPrint),
              ]),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: ready && !_busy ? _shareSummary : null,
                icon: const Icon(Icons.notes_rounded, size: 18),
                label: Text(l10n.invShareSummary),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    if (_fromCheckout && context.canPop()) {
                      context.pop();
                    } else if (_isViewMode) {
                      context.go('/billing');
                    } else {
                      context.push('/billing');
                    }
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(l10n.newBill),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ready = _shop != null && _invoiceNumber.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.invoicePreview),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ready
                ? widget.showSavedPdf
                    ? PdfPreview(
                        build: (_) => _pdfBytes(),
                        allowSharing: false,
                        allowPrinting: false,
                        canChangePageFormat: false,
                        canChangeOrientation: false,
                        canDebug: false,
                        maxPageWidth: 700,
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: _invoiceCard(context),
                          ),
                        ),
                      )
                : const Center(child: CircularProgressIndicator(color: AppColors.primaryLight)),
          ),
          _actionBar(context),
        ],
      ),
    );
  }
}
