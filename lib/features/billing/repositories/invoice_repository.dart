import '../../../core/utils/money.dart';
import 'package:sqflite/sqflite.dart';
import '../../../core/db/database_helper.dart';
import '../../../core/utils/constants.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/cart_item.dart';

/// Thrown by [InvoiceRepository.createInvoice] when a cart item would drive
/// a item's stock below zero — the transaction is rolled back (sqflite
/// rolls back automatically on any thrown error inside `db.transaction`), so
/// nothing about the sale is partially committed. Every earlier stock check
/// (manual +/- buttons, voice quantity actions) is UI-level and can go stale
/// between being shown and checkout actually running; this is the last line
/// of defense that always sees the real row at the moment of the write.
class InsufficientStockException implements Exception {
  final String itemName;
  final int available;
  final int requested;
  const InsufficientStockException({
    required this.itemName,
    required this.available,
    required this.requested,
  });
  @override
  String toString() =>
      'Insufficient stock for $itemName: only $available available, $requested requested';
}

/// A payment ledger row to record alongside the invoice it belongs to — see
/// [InvoiceRepository.createInvoice]'s `paymentTransactions` parameter. Left
/// without an `invoiceId` because that id doesn't exist until the invoice
/// insert happens inside the same transaction.
class PendingPaymentTxn {
  final String type;
  final double amount;
  final String paymentMode;
  const PendingPaymentTxn({
    required this.type,
    required this.amount,
    required this.paymentMode,
  });
}

/// One invoice's share of a standalone payment collection (see
/// [InvoiceRepository.collectPayment]) — the new payment fields for that
/// invoice, plus how much of the collected amount was allocated to it.
class InvoicePaymentAllocation {
  final int invoiceId;
  final double allocated;
  final double newReceivedAmount;
  final double newPendingAmount;
  final String newStatus;
  const InvoicePaymentAllocation({
    required this.invoiceId,
    required this.allocated,
    required this.newReceivedAmount,
    required this.newPendingAmount,
    required this.newStatus,
  });
}

class InvoiceRepository {
  final DatabaseHelper _db = DatabaseHelper.instance;

  Future<String> getNextInvoiceNumber(int shopId) async {
    return _nextInvoiceNumberOn(await _db.database, shopId);
  }

  Future<String> _nextInvoiceNumberOn(DatabaseExecutor db, int shopId) async {
    final now = DateTime.now();
    final ym = '${now.year}${now.month.toString().padLeft(2, '0')}';
    final result = await db.rawQuery('''
      SELECT MAX(CAST(SUBSTR(invoice_number, 12) AS INTEGER)) as max_seq
      FROM invoices
      WHERE shop_id = ? AND SUBSTR(invoice_number, 5, 6) = ?
    ''', [shopId, ym]);
    final maxSeq = result.first['max_seq'] as int? ?? 0;
    final nextSeq = (maxSeq + 1).toString().padLeft(6, '0');
    return 'INV-$ym-$nextSeq';
  }

  /// Creates the invoice, its items, deducts stock, and — when [customerId]
  /// is set — updates that customer's outstanding/advance balance and
  /// inserts [paymentTransactions], all inside the same database
  /// transaction. Previously the balance update and ledger inserts happened
  /// as separate calls made by the caller *after* this returned; a crash or
  /// kill between this method committing and those calls running could
  /// leave stock deducted and the invoice recorded with no matching balance
  /// change or ledger entry (or, on a retry, double-apply them). Passing
  /// everything in up front makes the whole checkout one atomic unit.
  Future<Invoice> createInvoice({
    required Invoice invoice,
    required List<CartItem> cartItems,
    int? customerId,
    double? newOutstanding,
    double? newAdvanceBalance,
    List<PendingPaymentTxn> paymentTransactions = const [],
  }) async {
    final db = await _db.database;
    late Invoice savedInvoice;

    await db.transaction((txn) async {
      // Insert invoice
      final invoiceMap = invoice.toMap()..remove('id');
      final invoiceId = await txn.insert('invoices', invoiceMap);

      double totalCost = 0;
      int totalItems = 0;

      // Discount is applied at invoice level, not per line, but GST must be
      // charged on the post-discount taxable value (not the sticker price) —
      // so each line's own discount share is derived from its share of the
      // pre-discount subtotal and only then taxed at that line's GST rate.
      final totals = Money.computeInvoice(
        [for (final c in cartItems) MoneyLine(c.effectivePrice, c.quantity, c.item.gstRate)],
        discountType: invoice.discountType,
        discountValue: invoice.discountValue,
        taxOverrideType: invoice.taxOverrideType,
        taxOverrideValue: invoice.taxOverrideValue,
      );
      var lineIdx = 0;

      // Insert items + deduct stock
      for (final item in cartItems) {
        // Paise-exact line total and the line's share of tax (display value;
        // the invoice-level GST is the per-slab figure in the invoice row).
        final lineTotal = Money.fromPaise(totals.lineTotals[lineIdx]);
        final gstAmt = Money.round2(Money.fromPaise(totals.taxable[lineIdx]) * item.item.gstRate / 100);
        lineIdx++;

        await txn.insert('invoice_items', {
          'invoice_id': invoiceId,
          'item_id': item.item.id,
          'item_name': item.item.name,
          'item_type': item.item.itemType.dbValue,
          'inventory_tracked': item.item.inventoryEnabled ? 1 : 0,
          'quantity': item.quantity,
          'selling_price': item.effectivePrice,
          'gst_rate': item.item.gstRate,
          'gst_amount': gstAmt,
          'line_total': lineTotal,
          'returned_quantity': 0,
          'cost_price': item.item.costPrice,
        });

        // Services (inventoryEnabled == false) never touch stock: no
        // validation, no deduction, no inventory_transactions row — this is
        // the one gate that decides it, independent of item_type. See the
        // matching note on Item.inventoryEnabled.
        if (item.item.inventoryEnabled) {
          // Get current stock
          final stockRows = await txn.query('items',
              columns: ['stock_quantity'], where: 'id = ?', whereArgs: [item.item.id]);
          if (stockRows.isEmpty) {
            throw InsufficientStockException(
              itemName: item.item.name,
              available: 0,
              requested: item.quantity,
            );
          }
          final stockBefore = stockRows.first['stock_quantity'] as int;
          final stockAfter = stockBefore - item.quantity;
          if (stockAfter < 0) {
            // Every earlier check (manual buttons, voice actions) is UI-level
            // and can be stale by the time checkout actually runs — this is
            // the one point that always sees the real row, so it's the one
            // that must actually refuse rather than just warn.
            throw InsufficientStockException(
              itemName: item.item.name,
              available: stockBefore,
              requested: item.quantity,
            );
          }

          // Deduct stock
          await txn.update(
            'items',
            {'stock_quantity': stockAfter, 'updated_at': DateTime.now().toIso8601String()},
            where: 'id = ?',
            whereArgs: [item.item.id],
          );

          // Inventory transaction
          await txn.insert('inventory_transactions', {
            'item_id': item.item.id,
            'invoice_id': invoiceId,
            'type': AppConstants.txnSale,
            'quantity_change': -item.quantity,
            'stock_before': stockBefore,
            'stock_after': stockAfter,
            'created_at': DateTime.now().toIso8601String(),
          });
        }

        totalCost += item.quantity * item.item.costPrice;
        totalItems += item.quantity;
      }

      // Update customer stats
      if (customerId != null) {
        await txn.rawUpdate('''
          UPDATE customers SET
            total_purchases = ROUND(total_purchases + ?, 2),
            total_bills = total_bills + 1,
            last_visit = ?,
            updated_at = ?
          WHERE id = ?
        ''', [
          invoice.grandTotal,
          DateTime.now().toIso8601String(),
          DateTime.now().toIso8601String(),
          customerId,
        ]);
      }

      // Update sales_summary
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final existing = await txn.query('sales_summary', where: 'date = ?', whereArgs: [today]);
      if (existing.isEmpty) {
        await txn.insert('sales_summary', {
          'date': today,
          'total_sales': invoice.grandTotal,
          'total_cost': Money.round2(totalCost),
          'total_profit': Money.round2(invoice.grandTotal - totalCost),
          'total_bills': 1,
          'total_items_sold': totalItems,
          'updated_at': DateTime.now().toIso8601String(),
        });
      } else {
        await txn.rawUpdate('''
          UPDATE sales_summary SET
            total_sales = ROUND(total_sales + ?, 2),
            total_cost = ROUND(total_cost + ?, 2),
            total_profit = ROUND(total_profit + ?, 2),
            total_bills = total_bills + 1,
            total_items_sold = total_items_sold + ?,
            updated_at = ?
          WHERE date = ?
        ''', [
          invoice.grandTotal,
          Money.round2(totalCost),
          Money.round2(invoice.grandTotal - totalCost),
          totalItems,
          DateTime.now().toIso8601String(),
          today,
        ]);
      }

      // Outstanding/advance balance + payment ledger — same transaction as
      // everything above (see the method doc comment for why).
      if (customerId != null && (newOutstanding != null || newAdvanceBalance != null)) {
        await txn.update(
          'customers',
          {
            if (newOutstanding != null)
              'total_outstanding': newOutstanding < 0 ? 0.0 : Money.round2(newOutstanding),
            if (newAdvanceBalance != null)
              'advance_balance': newAdvanceBalance < 0 ? 0.0 : Money.round2(newAdvanceBalance),
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [customerId],
        );
      }

      for (final p in paymentTransactions) {
        if (p.type == 'outstanding_collection' && customerId != null) {
          // Excess cash on this bill that pays down OLD dues. The customer's
          // total was already reduced above, but until now none of the old
          // invoices were marked paid — they kept showing their full pending
          // amount, so they were offered again for collection (double-
          // counting the same money) and the invoice list disagreed with the
          // customer balance. Settle the oldest unpaid invoices first, one
          // ledger row per invoice; whatever is left over (a due that has
          // no invoice, e.g. a "Give Credit" entry) is recorded with no
          // invoice.
          var remaining = p.amount;
          final oldInvoices = await txn.query(
            'invoices',
            where: 'customer_id = ? AND pending_amount > 0.005 AND id != ? '
                "AND status != 'cancelled' AND deleted_at IS NULL",
            whereArgs: [customerId, invoiceId],
            orderBy: 'created_at ASC, id ASC',
          );
          final stamp = DateTime.now().toIso8601String();
          for (final row in oldInvoices) {
            if (remaining <= 0.005) break;
            final pending = (row['pending_amount'] as num).toDouble();
            final received = (row['received_amount'] as num).toDouble();
            final applied = remaining < pending ? remaining : pending;
            final newPending = Money.round2(pending - applied);
            await txn.update(
              'invoices',
              {
                'received_amount': Money.round2(received + applied),
                'pending_amount': newPending,
                'status': newPending <= 0
                    ? AppConstants.statusPaid
                    : AppConstants.statusPartialPaid,
                'updated_at': stamp,
              },
              where: 'id = ?',
              whereArgs: [row['id']],
            );
            await txn.insert('payment_transactions', {
              'shop_id': invoice.shopId,
              'customer_id': customerId,
              'invoice_id': row['id'],
              'type': 'outstanding_collection',
              'amount': Money.round2(applied),
              'payment_mode': p.paymentMode,
              'notes': null,
              'created_at': stamp,
              'updated_at': stamp,
            });
            remaining = Money.round2(remaining - applied);
          }
          if (remaining > 0.005) {
            await txn.insert('payment_transactions', {
              'shop_id': invoice.shopId,
              'customer_id': customerId,
              'invoice_id': null,
              'type': 'outstanding_collection',
              'amount': remaining,
              'payment_mode': p.paymentMode,
              'notes': null,
              'created_at': stamp,
              'updated_at': stamp,
            });
          }
          continue;
        }
        await txn.insert('payment_transactions', {
          'shop_id': invoice.shopId,
          'customer_id': customerId,
          'invoice_id': invoiceId,
          'type': p.type,
          'amount': p.amount,
          'payment_mode': p.paymentMode,
          'notes': null,
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        });
      }

      // A ledger row for the pending (unpaid) portion of this bill, purely
      // additive to what already happens above — nothing here changes any
      // existing field or the cash-side payment rows just inserted. This is
      // what lets the customer ledger (customer_details_screen.dart) show a
      // complete, accurate running balance from payment_transactions alone,
      // rather than needing to separately reason about every invoice's
      // current pendingAmount. Reversed by _reverseInvoiceItems below via a
      // matching 'invoice_due_reversal' row if the bill is later voided/
      // returned before being fully paid.
      if (customerId != null && invoice.pendingAmount > 0) {
        await txn.insert('payment_transactions', {
          'shop_id': invoice.shopId,
          'customer_id': customerId,
          'invoice_id': invoiceId,
          'type': 'invoice_due',
          'amount': invoice.pendingAmount,
          'payment_mode': 'adjustment',
          'notes': null,
          'created_at': DateTime.now().toIso8601String(),
          'updated_at': DateTime.now().toIso8601String(),
        });
      }

      // toMap() always contains an 'id' key (null for a new invoice), so
      // the old containsKey('id') check was always true and this returned
      // the caller's id-less invoice — anything using the returned invoice
      // (PDF, void, share) had no id to work with.
      savedInvoice = invoice.id != null
          ? invoice
          : Invoice.fromMap({...invoice.toMap(), 'id': invoiceId});
    });

    return savedInvoice;
  }

  Future<List<({String type, DateTime at, double? amount, String? mode})>>
      getFinancialEvents(int invoiceId) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT type, created_at, amount, payment_mode FROM payment_transactions
      WHERE invoice_id = ? AND deleted_at IS NULL AND type IN
        ('bill_payment', 'advance_used', 'outstanding_collection', 'refund')
      UNION ALL
      SELECT type, created_at, NULL, NULL FROM (
        SELECT type, created_at FROM inventory_transactions
        WHERE invoice_id = ? AND type IN ('return', 'void')
        UNION
        SELECT CASE WHEN notes LIKE 'Items returned against %' THEN 'return'
          ELSE 'void' END, created_at FROM payment_transactions
        WHERE invoice_id = ? AND deleted_at IS NULL
          AND type IN ('refund', 'invoice_due_reversal')
          AND (notes LIKE 'Items returned against %' OR notes LIKE 'Invoice % voided')
      )
    ''', [invoiceId, invoiceId, invoiceId]);
    return [
      for (final row in rows)
        if (DateTime.tryParse(row['created_at'] as String) case final DateTime at)
          (
            type: row['type'] as String,
            at: at,
            amount: (row['amount'] as num?)?.toDouble(),
            mode: row['payment_mode'] as String?,
          ),
    ]..sort((a, b) => a.at.compareTo(b.at));
  }

  // Full returns and voids share a stored status. Use the return label only
  // when the recorded return movements account for every unit.
  static const _returnState = '''
    CASE
      WHEN status = 'cancelled' AND
        (SELECT COALESCE(SUM(quantity_change), 0) FROM inventory_transactions
          WHERE invoice_id = invoices.id AND type = 'return') =
        (SELECT SUM(quantity) FROM invoice_items WHERE invoice_id = invoices.id)
        AND NOT EXISTS (SELECT 1 FROM inventory_transactions
          WHERE invoice_id = invoices.id AND type = 'void') THEN 'returned'
      WHEN status <> 'cancelled' AND EXISTS (SELECT 1 FROM invoice_items
        WHERE invoice_id = invoices.id AND returned_quantity > 0) THEN 'partial'
      ELSE NULL END AS return_state
  ''';

  Future<Invoice?> getInvoiceById(int id) async {
    final db = await _db.database;
    final rows = await db.rawQuery('SELECT invoices.*, $_returnState FROM invoices WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    final itemRows = await db.query('invoice_items', where: 'invoice_id = ?', whereArgs: [id]);
    final items = itemRows.map(InvoiceItem.fromMap).toList();
    return Invoice.fromMap(rows.first, items: items);
  }

  Future<List<Invoice>> getInvoicesByShop(int shopId, {int limit = 20, int offset = 0}) async {
    final db = await _db.database;
    final rows = await db.query(
      'invoices',
      where: 'shop_id = ? AND deleted_at IS NULL',
      whereArgs: [shopId],
      orderBy: 'created_at DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map((r) => Invoice.fromMap(r)).toList();
  }

  /// Same as [getInvoicesByShop], but each Invoice's [Invoice.itemCount] is
  /// populated via a COUNT subquery — for list screens (Home, Bills) that
  /// want to show "N items" per row without an N+1 query per invoice or
  /// loading every line item.
  Future<List<Invoice>> getInvoicesByShopWithItemCounts(int shopId,
      {int limit = 20, int offset = 0}) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT invoices.*, $_returnState,
        (SELECT COUNT(*) FROM invoice_items WHERE invoice_items.invoice_id = invoices.id) AS item_count
      FROM invoices
      WHERE shop_id = ? AND deleted_at IS NULL
      ORDER BY created_at DESC
      LIMIT ? OFFSET ?
    ''', [shopId, limit, offset]);
    return rows.map((r) => Invoice.fromMap(r)).toList();
  }

  Future<List<Invoice>> getInvoicesByCustomer(int customerId) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT invoices.*, $_returnState FROM invoices
      WHERE customer_id = ? AND deleted_at IS NULL
      ORDER BY created_at DESC
    ''', [customerId]);
    return rows.map((r) => Invoice.fromMap(r)).toList();
  }

  /// How many invoices (voice- and manually-created TOGETHER) this shop has
  /// made since the start of the current calendar month, for the plan's
  /// combined invoiceMonthlyLimit — see SubscriptionStatus.invoiceMonthlyLimit
  /// and the isVoiceCreated field doc comment on Invoice (no longer
  /// counted separately by origin; both count against the same cap). This
  /// is the *local* count (instant, works offline) used for checkout's
  /// pre-check; the backend independently re-derives the same number from
  /// synced data as the authoritative backstop for the voice-parse path —
  /// see invoiceQuota.js. There's no backend-authoritative mirror for a
  /// manually-created invoice specifically, since those only ever reach
  /// the backend through the batch /sync endpoint (see
  /// payment_bottom_sheet.dart's call site for the full reasoning).
  Future<int> countInvoicesThisMonth(int shopId) async {
    final db = await _db.database;
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1).toIso8601String();
    final result = await db.rawQuery(
      'SELECT COUNT(*) as c FROM invoices '
      'WHERE shop_id = ? AND deleted_at IS NULL AND created_at >= ?',
      [shopId, monthStart],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<void> updateInvoicePayment(
    int invoiceId, {
    required double receivedAmount,
    required double pendingAmount,
    required String status,
  }) async {
    final db = await _db.database;
    await db.update(
      'invoices',
      {
        'received_amount': receivedAmount,
        'pending_amount': pendingAmount,
        'status': status,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [invoiceId],
    );
  }

  /// Records a standalone payment collection (collect_payment_sheet.dart) —
  /// an advance deposit, or an outstanding-balance collection allocated
  /// across one or more invoices — atomically: every invoice's payment
  /// fields, every matching ledger row, and the customer's resulting
  /// outstanding/advance balance are all written in one transaction. This
  /// used to be a loop of separate repository calls (updateInvoicePayment,
  /// then a ledger insert, per invoice, then a final balance update); a
  /// crash partway through could leave an invoice marked paid with no
  /// ledger row for it, or a ledger row recorded against a balance that
  /// was never actually updated.
  /// [transactionDate] is the ledger entry's own record date — defaults to
  /// now, but the Collect Payment sheet lets the user pick an earlier one
  /// for a backdated "You Got" entry. It only stamps created_at on the new
  /// payment_transactions rows; updated_at on invoices/customers always
  /// uses the real current time (that's genuinely when the row changed,
  /// backdating the entry doesn't rewrite history for sync purposes).
  Future<void> collectPayment({
    required int shopId,
    required int customerId,
    required double newOutstanding,
    required double newAdvanceBalance,
    required String paymentMode,
    double? advanceDepositAmount,
    List<InvoicePaymentAllocation> invoiceAllocations = const [],
    double? generalCollectionAmount,
    DateTime? transactionDate,
  }) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final now = DateTime.now().toIso8601String();
      final entryDate = (transactionDate ?? DateTime.now()).toIso8601String();

      if (advanceDepositAmount != null && advanceDepositAmount > 0) {
        await txn.insert('payment_transactions', {
          'shop_id': shopId,
          'customer_id': customerId,
          'invoice_id': null,
          'type': 'advance_deposit',
          'amount': advanceDepositAmount,
          'payment_mode': paymentMode,
          'notes': null,
          'created_at': entryDate,
          'updated_at': now,
        });
      }

      // Collecting against the customer's aggregate outstanding with no
      // specific invoice behind it — e.g. paying down a "Give Credit" ledger
      // entry, which has no invoice to allocate against at all (see
      // CollectPaymentSheet's _generalCollectionCtrl).
      if (generalCollectionAmount != null && generalCollectionAmount > 0) {
        await txn.insert('payment_transactions', {
          'shop_id': shopId,
          'customer_id': customerId,
          'invoice_id': null,
          'type': 'outstanding_collection',
          'amount': generalCollectionAmount,
          'payment_mode': paymentMode,
          'notes': null,
          'created_at': entryDate,
          'updated_at': now,
        });
      }

      for (final alloc in invoiceAllocations) {
        await txn.update(
          'invoices',
          {
            'received_amount': alloc.newReceivedAmount,
            'pending_amount': alloc.newPendingAmount,
            'status': alloc.newStatus,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [alloc.invoiceId],
        );
        await txn.insert('payment_transactions', {
          'shop_id': shopId,
          'customer_id': customerId,
          'invoice_id': alloc.invoiceId,
          'type': 'outstanding_collection',
          'amount': alloc.allocated,
          'payment_mode': paymentMode,
          'notes': null,
          'created_at': entryDate,
          'updated_at': now,
        });
      }

      await txn.update(
        'customers',
        {
          'total_outstanding': newOutstanding < 0 ? 0.0 : Money.round2(newOutstanding),
          'advance_balance': newAdvanceBalance < 0 ? 0.0 : Money.round2(newAdvanceBalance),
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [customerId],
      );
    });
  }

  /// The other half of the customer ledger, mirroring [collectPayment]'s
  /// atomicity: records a khata-style "You Gave" entry — goods or cash
  /// given to a customer on credit with no formal invoice (give_credit_
  /// sheet.dart) — as a 'manual_credit' ledger row and increases the
  /// customer's outstanding balance, in one transaction.
  /// [transactionDate] — see the matching note on [collectPayment].
  Future<void> giveCredit({
    required int shopId,
    required int customerId,
    required double amount,
    required double newOutstanding,
    String? notes,
    DateTime? transactionDate,
  }) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final now = DateTime.now().toIso8601String();
      final entryDate = (transactionDate ?? DateTime.now()).toIso8601String();
      await txn.insert('payment_transactions', {
        'shop_id': shopId,
        'customer_id': customerId,
        'invoice_id': null,
        'type': 'manual_credit',
        'amount': amount,
        'payment_mode': 'adjustment',
        'notes': notes,
        'created_at': entryDate,
        'updated_at': now,
      });
      await txn.update(
        'customers',
        {
          'total_outstanding': newOutstanding < 0 ? 0.0 : Money.round2(newOutstanding),
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [customerId],
      );
    });
  }

  Future<List<Invoice>> getOutstandingInvoicesByCustomer(int customerId) async {
    final db = await _db.database;
    final rows = await db.query(
      'invoices',
      where: "customer_id = ? AND deleted_at IS NULL AND status IN ('partial_paid', 'pending')",
      whereArgs: [customerId],
      orderBy: 'created_at ASC',
    );
    return rows.map((r) => Invoice.fromMap(r)).toList();
  }

  Future<int> getTodayBillCount(int shopId) async {
    final db = await _db.database;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final result = await db.rawQuery('''
      SELECT COUNT(*) as cnt FROM invoices
      WHERE shop_id = ? AND DATE(created_at) = ?
    ''', [shopId, today]);
    return result.first['cnt'] as int? ?? 0;
  }

  /// All invoices for [shopId] updated since [since] (or all, if null), each
  /// with its items batch-loaded — used for cloud sync.
  Future<List<Invoice>> getInvoicesUpdatedSince(int shopId, DateTime? since) async {
    final db = await _db.database;
    // Invoices the server already refused ('conflict') are NOT re-sent
    // automatically (that would just be refused again and spam the user);
    // they stay on the device until the user retries/resolves them, which
    // flips them back to 'pending' and bumps updated_at.
    final invoiceRows = since == null
        ? await db.query('invoices',
            where: "shop_id = ? AND sync_status != 'conflict'", whereArgs: [shopId])
        : await db.query(
            'invoices',
            where: "shop_id = ? AND updated_at > ? AND sync_status != 'conflict'",
            whereArgs: [shopId, since.toIso8601String()],
          );
    if (invoiceRows.isEmpty) return [];

    final ids = invoiceRows.map((r) => r['id'] as int).toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    final itemRows = await db.rawQuery(
      'SELECT * FROM invoice_items WHERE invoice_id IN ($placeholders)',
      ids,
    );
    final itemsByInvoiceId = <int, List<InvoiceItem>>{};
    for (final row in itemRows) {
      final invoiceId = row['invoice_id'] as int;
      itemsByInvoiceId.putIfAbsent(invoiceId, () => []).add(InvoiceItem.fromMap(row));
    }

    return invoiceRows
        .map((r) => Invoice.fromMap(r, items: itemsByInvoiceId[r['id'] as int] ?? []))
        .toList();
  }

  /// Writes a cloud-pulled invoice straight into the row matching its exact
  /// [invoice.id] — see the matching note on
  /// ItemRepository.upsertFromCloud(). Items are wholesale-replaced
  /// (delete-then-plain-insert): nothing else references invoice_items.id,
  /// so there's no need to preserve or match the cloud's own item ids —
  /// letting SQLite assign fresh ones locally is simpler and just as correct.
  Future<void> upsertFromCloud(Invoice invoice) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      // invoice_number is UNIQUE on this device and the insert below is
      // INSERT OR REPLACE: a pulled invoice that carries the same NUMBER as a
      // DIFFERENT local invoice (two phones billing the same shop offline)
      // would silently DELETE that local bill - or abort the whole pull on
      // its foreign keys and wedge sync forever. Move the local bill out of
      // the way first: an unsynced one gets the next free number and is
      // re-queued (the server has not accepted it, so nothing is lost); a
      // synced one is renamed the way the server's own repair does.
      final clash = await txn.query('invoices',
          columns: ['id', 'shop_id', 'sync_status'],
          where: 'invoice_number = ? AND id <> ?',
          whereArgs: [invoice.invoiceNumber, invoice.id]);
      for (final row in clash) {
        final clashId = row['id'] as int;
        final unsynced = (row['sync_status'] as String?) != 'synced';
        final newNumber = unsynced
            ? await _nextInvoiceNumberOn(txn, row['shop_id'] as int)
            : '${invoice.invoiceNumber}-D$clashId';
        await txn.update(
          'invoices',
          {
            'invoice_number': newNumber,
            if (unsynced) ...{
              'sync_status': 'pending',
              'sync_error_code': null,
              'sync_error_message': null,
              'conflict_at': null,
              'updated_at': DateTime.now().toIso8601String(),
            },
          },
          where: 'id = ?',
          whereArgs: [clashId],
        );
      }
      // The local return audit is not part of the sync payload: keep it
      // when a pull replaces this row.
      final audit = await txn.query('invoices',
          columns: ['original_grand_total', 'original_received_amount', 'refunded_amount'],
          where: 'id = ?', whereArgs: [invoice.id]);
      final map = invoice.toMap();
      // Merge local and cloud audit monotonically: originals are set once (local wins), refunded
      // only ever grows - a pull can never erase or shrink the payment history.
      final localAudit = audit.isNotEmpty ? audit.first : const <String, Object?>{};
      map['original_grand_total'] = localAudit['original_grand_total'] ?? invoice.originalGrandTotal;
      map['original_received_amount'] = localAudit['original_received_amount'] ?? invoice.originalReceivedAmount;
      final localRefunded = (localAudit['refunded_amount'] as num?)?.toDouble() ?? 0;
      map['refunded_amount'] = localRefunded > invoice.refundedAmount ? localRefunded : invoice.refundedAmount;
      map['deleted_at'] = invoice.deletedAt?.toIso8601String();
      // A bill that came down from the cloud is, by definition, on the server.
      map['sync_status'] = 'synced';
      await txn.insert('invoices', map, conflictAlgorithm: ConflictAlgorithm.replace);

      await txn.delete('invoice_items', where: 'invoice_id = ?', whereArgs: [invoice.id]);
      for (final item in invoice.items) {
        await txn.insert('invoice_items', {
          'invoice_id': invoice.id,
          'item_id': item.itemId,
          'item_name': item.itemName,
          'item_type': item.itemType.dbValue,
          'inventory_tracked': item.inventoryTracked ? 1 : 0,
          'quantity': item.quantity,
          'selling_price': item.sellingPrice,
          'gst_rate': item.gstRate,
          'gst_amount': item.gstAmount,
          'line_total': item.lineTotal,
          'returned_quantity': item.returnedQuantity,
          'cost_price': item.costPrice,
        });
      }
    });
  }

  /// What a returned/cancelled bill was worth and had received before any
  /// reversal, and how much has been handed or credited back since (QA-RET-04).
  /// Null originals = the bill was never returned or voided.
  Future<({double? originalGrandTotal, double? originalReceived, double refunded})> getReturnAudit(int invoiceId) async {
    final db = await _db.database;
    final r = await db.query('invoices',
        columns: ['original_grand_total', 'original_received_amount', 'refunded_amount'],
        where: 'id = ?', whereArgs: [invoiceId]);
    if (r.isEmpty) return (originalGrandTotal: null, originalReceived: null, refunded: 0.0);
    return (
      originalGrandTotal: (r.first['original_grand_total'] as num?)?.toDouble(),
      originalReceived: (r.first['original_received_amount'] as num?)?.toDouble(),
      refunded: (r.first['refunded_amount'] as num?)?.toDouble() ?? 0.0,
    );
  }

  // -- Cloud-sync state ------------------------------------------------------

  /// Marks invoices the server accepted. Quiet (no updated_at bump) so it is
  /// not itself picked up as a change to push.
  Future<void> markInvoicesSynced(Iterable<int> ids) async {
    if (ids.isEmpty) return;
    final db = await _db.database;
    final ph = List.filled(ids.length, '?').join(',');
    await db.rawUpdate(
      "UPDATE invoices SET sync_status = 'synced', sync_error_code = NULL, "
      "sync_error_message = NULL, conflict_at = NULL WHERE id IN ($ph)",
      ids.toList(),
    );
  }

  /// Records that the server refused this invoice. The invoice and its
  /// stock/ledger effects stay exactly as they are on this device.
  Future<void> markInvoiceConflict(int id, {required String code, required String message}) async {
    final db = await _db.database;
    await db.update(
      'invoices',
      {
        'sync_status': 'conflict',
        'sync_error_code': code,
        'sync_error_message': message,
        'conflict_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Invoices stuck in conflict, newest first.
  Future<List<Invoice>> getConflictInvoices(int shopId) async {
    final db = await _db.database;
    final rows = await db.query('invoices',
        where: "shop_id = ? AND sync_status = 'conflict'",
        whereArgs: [shopId],
        orderBy: 'created_at DESC');
    return rows.map((r) => Invoice.fromMap(r)).toList();
  }

  Future<int> countConflictInvoices(int shopId) async {
    final db = await _db.database;
    final r = await db.rawQuery(
        "SELECT COUNT(*) AS c FROM invoices WHERE shop_id = ? AND sync_status = 'conflict'",
        [shopId]);
    return (r.first['c'] as int?) ?? 0;
  }

  /// Puts a conflicted invoice back in the push queue (user tapped Retry,
  /// e.g. after upgrading the plan). updated_at is bumped so the sync cursor
  /// picks it up regardless of how old the invoice is.
  Future<void> retrySync(int id) async {
    final db = await _db.database;
    await db.update(
      'invoices',
      {
        'sync_status': 'pending',
        'sync_error_code': null,
        'sync_error_message': null,
        'conflict_at': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> retryAllConflicts(int shopId) async {
    final db = await _db.database;
    return db.update(
      'invoices',
      {
        'sync_status': 'pending',
        'sync_error_code': null,
        'sync_error_message': null,
        'conflict_at': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: "shop_id = ? AND sync_status = 'conflict'",
      whereArgs: [shopId],
    );
  }

  /// Resolution for DUPLICATE_NUMBER: gives the invoice the next free number
  /// on this device and re-queues it. Returns the new number.
  Future<String> renumberAndRetry(int id, int shopId) async {
    final db = await _db.database;
    final newNumber = await getNextInvoiceNumber(shopId);
    await db.update(
      'invoices',
      {
        'invoice_number': newNumber,
        'sync_status': 'pending',
        'sync_error_code': null,
        'sync_error_message': null,
        'conflict_at': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    return newNumber;
  }

  /// Cancels an invoice entirely: reverses whatever stock hasn't already
  /// been returned, refunds any money already collected for it back onto
  /// the customer's advance balance (the shop still needs to hand back cash
  /// if it was physically taken — this just keeps the ledger correct),
  /// reverses the customer's purchase/outstanding stats, and backs the
  /// day's sales_summary totals out. No-ops if already cancelled.
  Future<void> voidInvoice(int invoiceId) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final invRows = await txn.query('invoices', where: 'id = ?', whereArgs: [invoiceId]);
      if (invRows.isEmpty) return;
      final invoice = Invoice.fromMap(invRows.first);
      if (invoice.status == AppConstants.statusCancelled) return;

      final itemRows = await txn.query('invoice_items', where: 'invoice_id = ?', whereArgs: [invoiceId]);
      final reversals = <int, int>{}; // invoice_item id -> qty to reverse
      for (final row in itemRows) {
        final id = row['id'] as int;
        final qty = row['quantity'] as int;
        final returned = row['returned_quantity'] as int? ?? 0;
        final remaining = qty - returned;
        if (remaining > 0) reversals[id] = remaining;
      }

      await _reverseInvoiceItems(
        txn: txn,
        invoice: invoice,
        itemRows: itemRows,
        reversals: reversals,
        reason: AppConstants.txnVoid,
        note: 'Invoice ${invoice.invoiceNumber} voided',
      );

      await txn.update(
        'invoices',
        {
          'status': AppConstants.statusCancelled,
          'pending_amount': 0,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [invoiceId],
      );

      if (invoice.customerId != null) {
        await txn.rawUpdate(
          'UPDATE customers SET total_bills = MAX(0, total_bills - 1) WHERE id = ?',
          [invoice.customerId],
        );
      }
    });
  }

  /// Returns specific quantities of specific invoice lines (a partial or, if
  /// every remaining unit is included, effectively full return). [returns]
  /// maps invoice_item id -> quantity to return. Reverses stock for the
  /// returned units, shrinks the invoice's subtotal/GST/grand total by their
  /// (discount-adjusted) value, recomputes received/pending/status against
  /// what's already been collected, and adjusts the customer's ledger.
  /// If every line ends up fully returned the invoice is marked cancelled,
  /// same as [voidInvoice].
  Future<void> returnItems(int invoiceId, Map<int, int> returns) async {
    if (returns.isEmpty || returns.values.every((q) => q <= 0)) return;
    // A second submission for the same invoice while one is still running
    // (double tap, retry) is dropped instead of returning the units twice.
    if (!_returnsInFlight.add(invoiceId)) return;
    try {
      await _returnItemsLocked(invoiceId, returns);
    } finally {
      _returnsInFlight.remove(invoiceId);
    }
  }

  final Set<int> _returnsInFlight = <int>{};

  Future<void> _returnItemsLocked(int invoiceId, Map<int, int> returns) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final invRows = await txn.query('invoices', where: 'id = ?', whereArgs: [invoiceId]);
      if (invRows.isEmpty) return;
      final invoice = Invoice.fromMap(invRows.first);
      if (invoice.status == AppConstants.statusCancelled) return;

      final itemRows = await txn.query('invoice_items', where: 'invoice_id = ?', whereArgs: [invoiceId]);

      // Clamp each requested return to what's actually still returnable.
      final reversals = <int, int>{};
      for (final row in itemRows) {
        final id = row['id'] as int;
        final requested = returns[id];
        if (requested == null || requested <= 0) continue;
        final qty = row['quantity'] as int;
        final returned = row['returned_quantity'] as int? ?? 0;
        final remaining = qty - returned;
        final toReturn = requested > remaining ? remaining : requested;
        if (toReturn > 0) reversals[id] = toReturn;
      }
      if (reversals.isEmpty) return;

      await _reverseInvoiceItems(
        txn: txn,
        invoice: invoice,
        itemRows: itemRows,
        reversals: reversals,
        reason: AppConstants.txnReturn,
        note: 'Items returned against ${invoice.invoiceNumber}',
      );

      // If every line is now fully returned, treat the bill as cancelled.
      final refreshedItems = await txn.query('invoice_items', where: 'invoice_id = ?', whereArgs: [invoiceId]);
      final fullyReturned = refreshedItems.every(
          (r) => (r['returned_quantity'] as int? ?? 0) >= (r['quantity'] as int));
      if (fullyReturned) {
        await txn.update(
          'invoices',
          {
            'status': AppConstants.statusCancelled,
            'pending_amount': 0,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [invoiceId],
        );
        if (invoice.customerId != null) {
          await txn.rawUpdate(
            'UPDATE customers SET total_bills = MAX(0, total_bills - 1) WHERE id = ?',
            [invoice.customerId],
          );
        }
      }
    });
  }

  static InvoiceTotals reversalTotals(
    Invoice invoice, Iterable<InvoiceItem> items, Map<int, int> reversals,
  ) {
    final remainingLines = <MoneyLine>[];
    for (final item in items) {
      final left = item.remainingQuantity - (reversals[item.id] ?? 0);
      if (left <= 0) continue;
      remainingLines.add(MoneyLine(item.sellingPrice, left, item.gstRate));
    }
    final oldSubtotalPaise = Money.toPaise(invoice.subtotal);
    final newSubtotalPaise = remainingLines.fold<int>(
        0, (a, l) => a + Money.linePaise(l.price, l.qty));
    // Flat discounts / flat tax overrides are prorated by the value that
    // remains; percentage ones are re-derived exactly from the remainder.
    num proratedFlat(num flat) => oldSubtotalPaise <= 0
        ? 0
        : Money.fromPaise(
            (Money.toPaise(flat) * newSubtotalPaise * 2 + oldSubtotalPaise) ~/
                (2 * oldSubtotalPaise));
    return Money.computeInvoice(
      remainingLines,
      discountType: invoice.discountType,
      discountValue:
          invoice.discountType == 'flat' ? proratedFlat(invoice.discountAmount) : invoice.discountValue,
      taxOverrideType: invoice.taxOverrideType,
      taxOverrideValue: invoice.taxOverrideType == 'flat'
          ? proratedFlat(invoice.gstAmount)
          : invoice.taxOverrideValue,
    );
  }

  /// Shared reversal engine for [voidInvoice] and [returnItems]: puts stock
  /// back, shrinks the invoice's own totals, reconciles received/pending
  /// against money already collected (refunding any now-excess amount to
  /// the customer's advance balance), reverses the customer's purchase
  /// total and outstanding by the same amount, and backs the reversed
  /// portion out of that day's sales_summary row.
  Future<void> _reverseInvoiceItems({
    required Transaction txn,
    required Invoice invoice,
    required List<Map<String, Object?>> itemRows,
    required Map<int, int> reversals,
    required String reason,
    required String note,
  }) async {
    final now = DateTime.now().toIso8601String();
    double reversedCost = 0;
    int reversedQtyTotal = 0;

    for (final row in itemRows) {
      final invoiceItemId = row['id'] as int;
      final qtyToReverse = reversals[invoiceItemId];
      if (qtyToReverse == null || qtyToReverse <= 0) continue;

      final itemId = row['item_id'] as int;
      final costPrice = (row['cost_price'] as num?)?.toDouble() ?? 0;
      final returnedSoFar = row['returned_quantity'] as int? ?? 0;
      // Whether THIS line actually deducted stock at sale time — not the
      // item's current inventoryEnabled, which may have changed since (e.g.
      // switched product→service, or vice versa). Using the live flag here
      // would either skip restoring stock that really was deducted, or
      // "restore" stock that was never touched in the first place.
      final wasInventoryTracked = (row['inventory_tracked'] as int? ?? 1) == 1;

      reversedCost += costPrice * qtyToReverse;
      reversedQtyTotal += qtyToReverse;

      // Put stock back — only for lines that actually took stock out.
      if (wasInventoryTracked) {
        final stockRows = await txn.query('items', columns: ['stock_quantity'], where: 'id = ?', whereArgs: [itemId]);
        if (stockRows.isNotEmpty) {
          final stockBefore = stockRows.first['stock_quantity'] as int;
          final stockAfter = stockBefore + qtyToReverse;
          await txn.update(
            'items',
            {'stock_quantity': stockAfter, 'updated_at': now},
            where: 'id = ?',
            whereArgs: [itemId],
          );
          await txn.insert('inventory_transactions', {
            'item_id': itemId,
            'invoice_id': invoice.id,
            'type': reason,
            'quantity_change': qtyToReverse,
            'stock_before': stockBefore,
            'stock_after': stockAfter,
            'notes': note,
            'created_at': now,
          });
        }
      }

      await txn.update(
        'invoice_items',
        {'returned_quantity': returnedSoFar + qtyToReverse},
        where: 'id = ?',
        whereArgs: [invoiceItemId],
      );
    }

    if (reversedQtyTotal == 0) return;

    // QA-RET-01: recompute the whole invoice from what REMAINS, in integer
    // paise with the same engine used at billing time, instead of subtracting
    // floating-point slices. The result is a pure function of the remaining
    // quantities, so successive/cumulative returns cannot drift and always
    // satisfy grand = subtotal - discount + GST (which the server re-checks).
    final remTotals = reversalTotals(
      invoice, itemRows.map(InvoiceItem.fromMap), reversals,
    );
    final reversedTotal = Money.fromPaise(
        Money.toPaise(invoice.grandTotal) - remTotals.grandTotal);
    final newSubtotal = Money.fromPaise(remTotals.subtotal);
    final newDiscountAmount = Money.fromPaise(remTotals.discount);
    final newGstAmount = Money.fromPaise(remTotals.gst);
    final newGrandTotal = Money.fromPaise(remTotals.grandTotal);

    // invoice.receivedAmount is the running total already credited to this
    // invoice (set at creation, and kept current by both
    // InvoiceRepository.updateInvoicePayment and this same method) — using
    // it directly, rather than re-summing the payment ledger, is what keeps
    // a second reversal on the same invoice from re-refunding money a prior
    // reversal already refunded.
    final alreadyReceived = invoice.receivedAmount;

    double newReceived;
    double newPending;
    double refundToAdvance = 0;
    if (alreadyReceived >= newGrandTotal) {
      newReceived = newGrandTotal;
      newPending = 0;
      refundToAdvance = Money.round2(alreadyReceived - newGrandTotal);
    } else {
      newReceived = alreadyReceived;
      newPending = Money.round2(newGrandTotal - alreadyReceived);
    }
    final newStatus = newPending <= 0
        ? AppConstants.statusPaid
        : (newReceived > 0 ? AppConstants.statusPartialPaid : AppConstants.statusPending);

    // QA-RET-04: keep the bill's pre-return value and what was paid on it
    // (first reversal only), and add up everything handed/credited back.
    final givenBack = Money.round2(alreadyReceived - newReceived);
    final auditRow = await txn.query('invoices',
        columns: ['original_grand_total', 'refunded_amount'], where: 'id = ?', whereArgs: [invoice.id]);
    final hasOriginal = auditRow.isNotEmpty && auditRow.first['original_grand_total'] != null;
    final refundedBefore = (auditRow.isNotEmpty ? (auditRow.first['refunded_amount'] as num?) : null)?.toDouble() ?? 0;

    await txn.update(
      'invoices',
      {
        'subtotal': newSubtotal,
        'discount_amount': newDiscountAmount,
        'gst_amount': newGstAmount,
        'grand_total': newGrandTotal,
        'received_amount': newReceived,
        'pending_amount': newPending,
        'status': newStatus,
        if (!hasOriginal) 'original_grand_total': invoice.grandTotal,
        if (!hasOriginal) 'original_received_amount': invoice.receivedAmount,
        'refunded_amount': Money.round2(refundedBefore + givenBack),
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [invoice.id],
    );

    if (invoice.customerId != null) {
      final custRows = await txn.query('customers', where: 'id = ?', whereArgs: [invoice.customerId]);
      if (custRows.isNotEmpty) {
        final customer = Customer.fromMap(custRows.first);
        final outstandingDrop = invoice.pendingAmount - newPending;
        final newOutstanding = Money.round2(
            (customer.totalOutstanding - outstandingDrop).clamp(0.0, double.infinity));
        final newAdvance = Money.round2(customer.advanceBalance + refundToAdvance);
        final newTotalPurchases = Money.round2(
            (customer.totalPurchases - reversedTotal).clamp(0.0, double.infinity));

        await txn.update(
          'customers',
          {
            'total_outstanding': newOutstanding,
            'advance_balance': newAdvance,
            'total_purchases': newTotalPurchases,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [invoice.customerId],
        );

        if (refundToAdvance > 0) {
          await txn.insert('payment_transactions', {
            'shop_id': invoice.shopId,
            'customer_id': invoice.customerId,
            'invoice_id': invoice.id,
            'type': 'refund',
            'amount': refundToAdvance,
            'payment_mode': 'adjustment',
            'notes': note,
            'created_at': now,
          });
        }

        // Matching write-off for the 'invoice_due' row createInvoice() may
        // have recorded for this bill — keeps the ledger's running balance
        // correct when a void/return shrinks or clears an unpaid due,
        // rather than leaving that due looking permanently outstanding.
        if (outstandingDrop > 0) {
          await txn.insert('payment_transactions', {
            'shop_id': invoice.shopId,
            'customer_id': invoice.customerId,
            'invoice_id': invoice.id,
            'type': 'invoice_due_reversal',
            'amount': outstandingDrop,
            'payment_mode': 'adjustment',
            'notes': note,
            'created_at': now,
          });
        }
      }
    }

    // Back the reversed portion out of that day's sales_summary row.
    final dateStr = invoice.createdAt.toIso8601String().substring(0, 10);
    final reversedProfit = reversedTotal - reversedCost;
    await txn.rawUpdate('''
      UPDATE sales_summary SET
        total_sales = MAX(0, total_sales - ?),
        total_cost = MAX(0, total_cost - ?),
        total_profit = total_profit - ?,
        total_items_sold = MAX(0, total_items_sold - ?),
        updated_at = ?
      WHERE date = ?
    ''', [reversedTotal, reversedCost, reversedProfit, reversedQtyTotal, now, dateStr]);
  }
}
