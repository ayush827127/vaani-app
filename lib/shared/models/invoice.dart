import 'item.dart';

class InvoiceItem {
  final int? id;
  final int invoiceId;
  final int itemId;
  final String itemName;
  // Snapshotted at sale time, same reasoning as costPrice below — a bill
  // stays historically accurate even if the item is later retyped (e.g.
  // product → service) or deleted. Defaults to product: every line ever
  // created before this field existed really was a physical product.
  final ItemType itemType;
  // Whether THIS line actually deducted stock at sale time — see the
  // matching note in database_helper.dart's v14 migration. Void/return read
  // this, not the item's current inventoryEnabled, to decide whether to
  // restore stock.
  final bool inventoryTracked;
  final int quantity;
  final double sellingPrice;
  final double gstRate;
  final double gstAmount;
  final double lineTotal;
  // How many of [quantity] have already been reversed via a return or void.
  final int returnedQuantity;
  // Item cost at the time of sale — snapshotted so profit reports and
  // later void/return reversals stay accurate even if the item's cost is
  // edited afterwards.
  final double costPrice;

  const InvoiceItem({
    this.id,
    required this.invoiceId,
    required this.itemId,
    required this.itemName,
    this.itemType = ItemType.product,
    this.inventoryTracked = true,
    required this.quantity,
    required this.sellingPrice,
    this.gstRate = 0,
    this.gstAmount = 0,
    required this.lineTotal,
    this.returnedQuantity = 0,
    this.costPrice = 0,
  });

  int get remainingQuantity => quantity - returnedQuantity;

  Map<String, dynamic> toMap() => {
        'id': id,
        'invoice_id': invoiceId,
        'item_id': itemId,
        'item_name': itemName,
        'item_type': itemType.dbValue,
        'inventory_tracked': inventoryTracked ? 1 : 0,
        'quantity': quantity,
        'selling_price': sellingPrice,
        'gst_rate': gstRate,
        'gst_amount': gstAmount,
        'line_total': lineTotal,
        'returned_quantity': returnedQuantity,
        'cost_price': costPrice,
      };

  factory InvoiceItem.fromMap(Map<String, dynamic> map) => InvoiceItem(
        id: map['id'] as int?,
        invoiceId: map['invoice_id'] as int,
        itemId: map['item_id'] as int,
        itemName: map['item_name'] as String,
        itemType: ItemType.fromDbValue(map['item_type'] as String?),
        inventoryTracked: (map['inventory_tracked'] as int? ?? 1) == 1,
        quantity: map['quantity'] as int,
        sellingPrice: (map['selling_price'] as num).toDouble(),
        gstRate: (map['gst_rate'] as num?)?.toDouble() ?? 0,
        gstAmount: (map['gst_amount'] as num?)?.toDouble() ?? 0,
        lineTotal: (map['line_total'] as num).toDouble(),
        returnedQuantity: map['returned_quantity'] as int? ?? 0,
        costPrice: (map['cost_price'] as num?)?.toDouble() ?? 0,
      );
}

class Invoice {
  final int? id;
  final String invoiceNumber;
  final int shopId;
  final int? customerId;
  final String customerName;
  final double subtotal;
  final String discountType;
  final double discountValue;
  final double discountAmount;
  final double gstAmount;
  final double grandTotal;
  final double receivedAmount;
  final double pendingAmount;
  // The customer's total_outstanding at the moment this bill was created,
  // BEFORE this bill's own due was added to it — snapshotted so the
  // generated bill/receipt can show it, since it changes over time and the
  // live figure shown during checkout would otherwise be lost. 0 for a
  // walk-in sale and for any invoice created before this field existed.
  final double previousDue;
  final String paymentMode;
  final String status;
  final String? notes;
  // Whether this invoice was created via voice billing — purely
  // informational/analytics now. Voice and manually-created invoices both
  // count equally against the plan's combined invoiceMonthlyLimit (see
  // InvoiceRepository.countInvoicesThisMonth), so this field no longer
  // drives quota logic by itself. Never set by any path other than
  // checkout actually originating from a voice-populated cart.
  final bool isVoiceCreated;
  final DateTime? deletedAt;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final List<InvoiceItem> items;
  // Display-only, not a stored column — populated by
  // InvoiceRepository.getInvoicesByShopWithItemCounts() via a COUNT
  // subquery so list screens can show "N items" without loading full line
  // items (or an N+1 query) for every row. Null anywhere else, including
  // after toMap()/fromMap() round-trips through the normal invoices table.
  final int? itemCount;
  final String? returnState;
  // 1 = totals produced by the integer-paise engine (Money), so the server
  // may verify them exactly; 0 = legacy invoice (server only checks identities).
  final int calcVersion;
  // Bill-level manual tax override ('none' | 'percent' | 'flat') the totals
  // were computed with - needed so the server can reproduce the GST.
  final String taxOverrideType;
  final double taxOverrideValue;
  // Cloud sync state: 'pending', 'synced', or 'conflict' (the server refused
  // it - it stays on this device, visible and retryable, never silently
  // dropped). Not written by toMap(): managed only through InvoiceRepository.
  final String syncStatus;
  final String? syncErrorCode;
  final String? syncErrorMessage;
  final DateTime? conflictAt;

  // Return/cancellation audit (QA-RET-04): what the bill was worth and had received before the first
  // return or cancellation, and everything handed or credited back since. Not written by toMap()
  // (managed by InvoiceRepository so a stale write can never erase it); synced to the server.
  final double? originalGrandTotal;
  final double? originalReceivedAmount;
  final double refundedAmount;

  bool get hasSyncConflict => syncStatus == 'conflict';

  const Invoice({
    this.id,
    required this.invoiceNumber,
    required this.shopId,
    this.customerId,
    this.customerName = 'Walk-in Customer',
    required this.subtotal,
    this.discountType = 'none',
    this.discountValue = 0,
    this.discountAmount = 0,
    this.gstAmount = 0,
    required this.grandTotal,
    this.receivedAmount = 0,
    this.pendingAmount = 0,
    this.previousDue = 0,
    this.paymentMode = 'cash',
    this.status = 'paid',
    this.notes,
    this.isVoiceCreated = false,
    this.deletedAt,
    required this.createdAt,
    this.updatedAt,
    this.items = const [],
    this.itemCount,
    this.returnState,
    this.calcVersion = 0,
    this.taxOverrideType = 'none',
    this.taxOverrideValue = 0,
    this.syncStatus = 'pending',
    this.syncErrorCode,
    this.syncErrorMessage,
    this.conflictAt,
    this.originalGrandTotal,
    this.originalReceivedAmount,
    this.refundedAmount = 0,
  });

  // deleted_at is deliberately excluded — see the matching note on
  // Item.toMap(). It's written only by InvoiceRepository.upsertFromCloud().
  Map<String, dynamic> toMap() => {
        'id': id,
        'invoice_number': invoiceNumber,
        'shop_id': shopId,
        'customer_id': customerId,
        'customer_name': customerName,
        'subtotal': subtotal,
        'discount_type': discountType,
        'discount_value': discountValue,
        'discount_amount': discountAmount,
        'gst_amount': gstAmount,
        'grand_total': grandTotal,
        'received_amount': receivedAmount,
        'pending_amount': pendingAmount,
        'previous_due': previousDue,
        'payment_mode': paymentMode,
        'status': status,
        'notes': notes,
        'is_voice_created': isVoiceCreated ? 1 : 0,
        'calc_version': calcVersion,
        'tax_override_type': taxOverrideType,
        'tax_override_value': taxOverrideValue,
        'created_at': createdAt.toIso8601String(),
        'updated_at': (updatedAt ?? createdAt).toIso8601String(),
      };

  factory Invoice.fromMap(Map<String, dynamic> map, {List<InvoiceItem> items = const []}) => Invoice(
        id: map['id'] as int?,
        invoiceNumber: map['invoice_number'] as String,
        shopId: map['shop_id'] as int,
        customerId: map['customer_id'] as int?,
        customerName: map['customer_name'] as String? ?? 'Walk-in Customer',
        subtotal: (map['subtotal'] as num).toDouble(),
        discountType: map['discount_type'] as String? ?? 'none',
        discountValue: (map['discount_value'] as num?)?.toDouble() ?? 0,
        discountAmount: (map['discount_amount'] as num?)?.toDouble() ?? 0,
        gstAmount: (map['gst_amount'] as num?)?.toDouble() ?? 0,
        grandTotal: (map['grand_total'] as num).toDouble(),
        receivedAmount: (map['received_amount'] as num?)?.toDouble() ?? 0,
        pendingAmount: (map['pending_amount'] as num?)?.toDouble() ?? 0,
        previousDue: (map['previous_due'] as num?)?.toDouble() ?? 0,
        paymentMode: map['payment_mode'] as String? ?? 'cash',
        status: map['status'] as String? ?? 'paid',
        notes: map['notes'] as String?,
        isVoiceCreated: (map['is_voice_created'] as int? ?? 0) == 1,
        itemCount: map['item_count'] as int?,
        returnState: map['return_state'] as String?,
        calcVersion: map['calc_version'] as int? ?? 0,
        taxOverrideType: map['tax_override_type'] as String? ?? 'none',
        taxOverrideValue: (map['tax_override_value'] as num?)?.toDouble() ?? 0,
        syncStatus: map['sync_status'] as String? ?? 'pending',
        syncErrorCode: map['sync_error_code'] as String?,
        syncErrorMessage: map['sync_error_message'] as String?,
        conflictAt: map['conflict_at'] != null ? DateTime.tryParse(map['conflict_at'] as String) : null,
        originalGrandTotal: (map['original_grand_total'] as num?)?.toDouble(),
        originalReceivedAmount: (map['original_received_amount'] as num?)?.toDouble(),
        refundedAmount: (map['refunded_amount'] as num?)?.toDouble() ?? 0,
        deletedAt: map['deleted_at'] != null ? DateTime.parse(map['deleted_at'] as String) : null,
        createdAt: DateTime.parse(map['created_at'] as String),
        updatedAt: map['updated_at'] != null
            ? DateTime.tryParse(map['updated_at'] as String)
            : null,
        items: items,
      );
}
