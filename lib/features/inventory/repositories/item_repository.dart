import 'package:sqflite/sqflite.dart';
import '../../../core/db/database_helper.dart';
import '../../../core/utils/constants.dart';
import '../../../shared/models/item.dart';
import '../../../shared/models/item_image.dart';

class ItemRepository {
  final DatabaseHelper _db = DatabaseHelper.instance;

  Future<List<Item>> getAllItems(int shopId) async {
    final db = await _db.database;
    final rows = await db.query(
      'items',
      where: 'shop_id = ? AND is_active = 1',
      whereArgs: [shopId],
      orderBy: 'name ASC',
    );
    return _withAliases(db, rows);
  }

  /// Builds Items for [rows] with ONE aliases query instead of one query per
  /// item (QA-PERF-02: 1,010 sequential queries made New Bill take ~10 s).
  Future<List<Item>> _withAliases(Database db, List<Map<String, Object?>> rows) async {
    if (rows.isEmpty) return <Item>[];
    final byItem = <int, List<String>>{};
    // Chunked IN-lists stay under SQLite's variable limit; the common case
    // (< 900 rows) is a single query.
    for (var start = 0; start < rows.length; start += 900) {
      final end = start + 900 > rows.length ? rows.length : start + 900;
      final ids = [for (var i = start; i < end; i++) rows[i]['id'] as int];
      final placeholders = List.filled(ids.length, '?').join(',');
      final aliasRows = await db.rawQuery(
          'SELECT item_id, alias FROM item_aliases WHERE item_id IN ($placeholders)', ids);
      for (final r in aliasRows) {
        (byItem[r['item_id'] as int] ??= <String>[]).add(r['alias'] as String);
      }
    }
    return [
      for (final row in rows)
        Item.fromMap(row, aliases: byItem[row['id'] as int] ?? const <String>[]),
    ];
  }

  Future<List<Item>> getLowStockItems(int shopId) async {
    final db = await _db.database;
    // stock_quantity > 0 matches Item.isLowStock and the Inventory
    // screen's own "low stock" filter — without it, out-of-stock items were
    // double-counted here (once as "low stock" on the dashboard, again as
    // "out of stock" on the Inventory screen), inflating the dashboard's count.
    final rows = await db.rawQuery(
      'SELECT * FROM items WHERE shop_id = ? AND is_active = 1 AND stock_quantity > 0 AND stock_quantity <= reorder_level ORDER BY stock_quantity ASC',
      [shopId],
    );
    return _withAliases(db, rows);
  }

  /// Case-insensitive exact-name match — used to match a bulk-import sheet
  /// row or an OCR-scanned purchase-bill line against the existing catalog,
  /// where there's no SKU/barcode to go on, just whatever name was typed or
  /// printed.
  Future<Item?> getItemByName(int shopId, String name) async {
    final db = await _db.database;
    final rows = await db.query(
      'items',
      where: 'shop_id = ? AND is_active = 1 AND LOWER(name) = ?',
      whereArgs: [shopId, name.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final id = rows.first['id'] as int;
    final aliases = await _getAliases(id);
    return Item.fromMap(rows.first, aliases: aliases);
  }

  Future<Item?> getItemBySku(int shopId, String sku) async {
    final db = await _db.database;
    final rows = await db.query(
      'items',
      where: 'shop_id = ? AND is_active = 1 AND LOWER(sku) = ?',
      whereArgs: [shopId, sku.toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final id = rows.first['id'] as int;
    final aliases = await _getAliases(id);
    return Item.fromMap(rows.first, aliases: aliases);
  }

  Future<Item?> getItemByBarcode(int shopId, String barcode) async {
    final db = await _db.database;
    // Normalize: trim whitespace and line endings so scanner output matches stored value.
    final normalized = barcode.trim().replaceAll(RegExp(r'[\r\n\t]'), '').toLowerCase();
    final rows = await db.query(
      'items',
      where: 'shop_id = ? AND is_active = 1 AND LOWER(barcode) = ?',
      whereArgs: [shopId, normalized],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final id = rows.first['id'] as int;
      final aliases = await _getAliases(id);
      return Item.fromMap(rows.first, aliases: aliases);
    }
    // Fall back to SKU for backward compatibility.
    return getItemBySku(shopId, normalized);
  }

  /// Returns true if the barcode is not already used by any active item.
  Future<bool> isBarcodeUnique(String barcode, {int? excludeItemId}) async {
    final db = await _db.database;
    final where = excludeItemId != null
        ? 'is_active = 1 AND LOWER(barcode) = ? AND id != ?'
        : 'is_active = 1 AND LOWER(barcode) = ?';
    final args = excludeItemId != null
        ? [barcode.toLowerCase(), excludeItemId]
        : [barcode.toLowerCase()];
    final rows = await db.query('items', where: where, whereArgs: args, limit: 1);
    return rows.isEmpty;
  }

  /// Generates a globally unique VAI-prefixed barcode (e.g. VAI000001).
  Future<String> generateUniqueBarcode() async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      "SELECT barcode FROM items WHERE barcode LIKE 'VAI%' ORDER BY barcode DESC LIMIT 1",
    );
    int next = 1;
    if (rows.isNotEmpty) {
      final existing = rows.first['barcode'] as String?;
      if (existing != null && existing.length > 3) {
        next = (int.tryParse(existing.substring(3)) ?? 0) + 1;
      }
    }
    String candidate;
    do {
      candidate = 'VAI${next.toString().padLeft(6, '0')}';
      if (await isBarcodeUnique(candidate)) break;
      next++;
    } while (true);
    return candidate;
  }

  Future<Item?> getItemById(int id) async {
    final db = await _db.database;
    final rows = await db.query('items', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    final aliases = await _getAliases(id);
    return Item.fromMap(rows.first, aliases: aliases);
  }

  Future<List<Item>> searchItems(int shopId, String query) async {
    final db = await _db.database;
    final pattern = '%${query.toLowerCase()}%';
    final rows = await db.rawQuery('''
      SELECT DISTINCT p.* FROM items p
      LEFT JOIN item_aliases a ON p.id = a.item_id
      WHERE p.shop_id = ? AND p.is_active = 1
        AND (LOWER(p.name) LIKE ?
          OR LOWER(a.alias) LIKE ?
          OR LOWER(p.sku) LIKE ?
          OR LOWER(p.barcode) LIKE ?)
      ORDER BY p.name ASC
      LIMIT 20
    ''', [shopId, pattern, pattern, pattern, pattern]);
    final items = <Item>[];
    for (final row in rows) {
      final aliases = await _getAliases(row['id'] as int);
      items.add(Item.fromMap(row, aliases: aliases));
    }
    return items;
  }

  Future<List<Item>> searchByAlias(int shopId, String alias) async {
    final db = await _db.database;
    final pattern = '%${alias.toLowerCase()}%';
    final rows = await db.rawQuery('''
      SELECT DISTINCT p.* FROM items p
      JOIN item_aliases a ON p.id = a.item_id
      WHERE p.shop_id = ? AND p.is_active = 1
        AND LOWER(a.alias) LIKE ?
      LIMIT 5
    ''', [shopId, pattern]);
    final items = <Item>[];
    for (final row in rows) {
      final al = await _getAliases(row['id'] as int);
      items.add(Item.fromMap(row, aliases: al));
    }
    return items;
  }

  Future<int> insertItem(Item item) async {
    final db = await _db.database;
    final map = item.toMap()..remove('id');
    final id = await db.insert('items', map);
    // Insert aliases
    for (final alias in item.aliases) {
      if (alias.trim().isNotEmpty) {
        await db.insert('item_aliases', {
          'item_id': id,
          'alias': alias.trim().toLowerCase(),
        });
      }
    }
    return id;
  }

  Future<void> updateItem(Item item) async {
    final db = await _db.database;
    final existing = await db.query('items',
        columns: ['image_path', 'stock_quantity'], where: 'id = ?', whereArgs: [item.id]);
    final oldImagePath = existing.isNotEmpty ? existing.first['image_path'] as String? : null;
    final oldStock = existing.isNotEmpty ? existing.first['stock_quantity'] as int : item.stockQuantity;

    final map = item.toMap();
    if (oldImagePath != item.imagePath) {
      // The picked image changed (or was removed) — the previously uploaded
      // Cloudinary URL, if any, no longer matches. Clear it so the next
      // cloud sync re-uploads the new image instead of keeping a stale one.
      map['image_url'] = null;
    }

    await db.transaction((txn) async {
      await txn.update('items', map, where: 'id = ?', whereArgs: [item.id]);
      // The dedicated stock-adjust flow (adjustStock()) always logs an
      // inventory_transactions row; editing the quantity field directly on
      // this form silently didn't, leaving a gap in the audit trail that
      // reports rely on for anything edited this way instead of via +/-.
      final delta = item.stockQuantity - oldStock;
      if (delta != 0) {
        await txn.insert('inventory_transactions', {
          'item_id': item.id,
          'invoice_id': null,
          'type': AppConstants.txnAdjustment,
          'quantity_change': delta,
          'stock_before': oldStock,
          'stock_after': item.stockQuantity,
          'notes': 'Edited via item form',
          'created_at': DateTime.now().toIso8601String(),
        });
      }
      // Update aliases
      await txn.delete('item_aliases', where: 'item_id = ?', whereArgs: [item.id]);
      for (final alias in item.aliases) {
        if (alias.trim().isNotEmpty) {
          await txn.insert('item_aliases', {
            'item_id': item.id,
            'alias': alias.trim().toLowerCase(),
          });
        }
      }
    });
  }

  /// Called after a successful Cloudinary upload during cloud sync — the
  /// only writer of this column besides the change-detection in
  /// [updateItem].
  Future<void> setImageUrl(int itemId, String url) async {
    final db = await _db.database;
    await db.update('items', {'image_url': url}, where: 'id = ?', whereArgs: [itemId]);
  }

  /// Writes a cloud-pulled item straight into the row matching its exact
  /// [item.id] (which may be negative for an admin-created record —
  /// SQLite's INTEGER PRIMARY KEY accepts that fine, and AUTOINCREMENT never
  /// assigns a value that low itself). Inserts if the id doesn't exist
  /// locally yet, replaces the whole row otherwise.
  ///
  /// Two fields are handled specially rather than taken from [item]:
  /// - image_url is written directly (not diffed against image_path like
  ///   [updateItem] does — that diff detects a *local* picked-image
  ///   change, which is meaningless here).
  /// - image_path is always kept as whatever this device already has for
  ///   this id (null for a brand-new record) — the cloud's copy of this
  ///   column is just whichever device last pushed it, a file path
  ///   meaningless on any other device, so it must never overwrite this
  ///   device's own reference to its own locally cached file.
  ///
  /// [images] is the cloud's full gallery for this item (see _insertCloudImages)
  /// — kept separate from [item] because the wire format carries it
  /// alongside the item JSON rather than on the Item model itself.
  Future<void> upsertFromCloud(Item item, {List<Map<String, dynamic>> images = const []}) async {
    final db = await _db.database;
    final existing = await db.query('items',
        columns: ['image_path'], where: 'id = ?', whereArgs: [item.id]);
    final localImagePath = existing.isNotEmpty ? existing.first['image_path'] as String? : null;

    // Captured before the items REPLACE below — item_images has
    // ON DELETE CASCADE on item_id, and conflictAlgorithm.replace performs a
    // real delete-then-insert under the hood, so by the time a merge step
    // ran its own query afterwards, every existing gallery row for this item
    // (and with it, this device's own local file paths) was already gone.
    final existingImages =
        await db.query('item_images', where: 'item_id = ?', whereArgs: [item.id]);
    final localPathByUrl = <String, String>{
      for (final row in existingImages)
        if (row['image_url'] != null && row['image_path'] != null)
          row['image_url'] as String: row['image_path'] as String,
    };

    final map = item.toMap();
    map['image_path'] = localImagePath;
    map['image_url'] = item.imageUrl;
    // Same reasoning as deleteItem() — a cloud-side tombstone still
    // carries its original barcode in the pull payload, and writing that
    // through as-is would keep blocking the barcode's reuse via the
    // all-rows unique index even though the item is inactive.
    if (!item.isActive) map['barcode'] = null;
    await db.insert('items', map, conflictAlgorithm: ConflictAlgorithm.replace);

    await db.delete('item_aliases', where: 'item_id = ?', whereArgs: [item.id]);
    for (final alias in item.aliases) {
      if (alias.trim().isNotEmpty) {
        await db.insert('item_aliases', {
          'item_id': item.id,
          'alias': alias.trim().toLowerCase(),
        });
      }
    }

    await _insertCloudImages(item.id!, images, localPathByUrl);
  }

  /// Rebuilds this item's gallery from the cloud's list (any pre-existing
  /// rows are already gone — see the cascade-delete note in
  /// [upsertFromCloud]). Every pulled image carries only a URL (never a
  /// local file path — meaningless off-device), so [localPathByUrl] —
  /// captured from this device's own rows before they were cascade-deleted —
  /// is used to re-attach a local file to any URL this device already had,
  /// otherwise a device would lose its own direct file reference to an image
  /// it uploaded itself moments earlier, forcing it back onto the network to
  /// redisplay a photo it already has on disk.
  Future<void> _insertCloudImages(
      int itemId, List<Map<String, dynamic>> images, Map<String, String> localPathByUrl) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      // Explicit, not just relying on the items REPLACE's cascade — belt and
      // braces in case foreign_keys enforcement is ever off for a
      // connection (WAL/pragma settings vary by platform).
      await txn.delete('item_images', where: 'item_id = ?', whereArgs: [itemId]);
      for (var i = 0; i < images.length; i++) {
        final url = images[i]['imageUrl'] as String?;
        await txn.insert('item_images', {
          'item_id': itemId,
          'image_path': url != null ? localPathByUrl[url] : null,
          'image_url': url,
          'sort_order': images[i]['sortOrder'] as int? ?? i,
          'is_primary': (images[i]['isPrimary'] as bool? ?? i == 0) ? 1 : 0,
          'created_at': DateTime.now().toIso8601String(),
        });
      }
      await _syncPrimaryCache(txn, itemId);
    });
  }

  Future<void> deleteItem(int id) async {
    final db = await _db.database;
    // Clearing the barcode here (not just is_active) matters because
    // idx_items_barcode is a UNIQUE index over *all* rows with a non-null
    // barcode, regardless of is_active — isBarcodeUnique() above only checks
    // active items, so without this a soft-deleted item would keep
    // silently blocking its old barcode from ever being reused: the app-level
    // check says "unique", the INSERT then throws an uncaught
    // DatabaseException.
    await db.update(
      'items',
      {'is_active': 0, 'barcode': null, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// [date] is the movement's own record date (defaults to now, but the
  /// caller — the Add/Remove Stock sheets — lets the user pick an earlier
  /// one for backdated entries, e.g. logging a delivery received yesterday).
  /// It only affects what the Stock History entry shows; the *current*
  /// stock_quantity always reflects every movement immediately regardless
  /// of which date it's attributed to — there's no point-in-time replay.
  Future<void> adjustStock(int itemId, int quantityChange, String type,
      {int? invoiceId, String? reason, String? notes, DateTime? date}) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final rows = await txn.query('items', columns: ['stock_quantity'], where: 'id = ?', whereArgs: [itemId]);
      final stockBefore = rows.first['stock_quantity'] as int;
      final stockAfter = stockBefore + quantityChange;
      await txn.update(
        'items',
        {'stock_quantity': stockAfter, 'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [itemId],
      );
      await txn.insert('inventory_transactions', {
        'item_id': itemId,
        'invoice_id': invoiceId,
        'type': type,
        'reason': reason,
        'quantity_change': quantityChange,
        'stock_before': stockBefore,
        'stock_after': stockAfter,
        'notes': notes,
        'created_at': (date ?? DateTime.now()).toIso8601String(),
      });
    });
  }

  /// This item's full stock-movement history, newest first — Add/Remove
  /// Stock entries, sales, and void/return reversals alike, all sourced
  /// from the same inventory_transactions audit trail every stock change
  /// already goes through (see adjustStock and InvoiceRepository's
  /// create/void/return paths).
  Future<List<Map<String, Object?>>> getStockHistory(int itemId) async {
    final db = await _db.database;
    return db.query(
      'inventory_transactions',
      where: 'item_id = ?',
      whereArgs: [itemId],
      orderBy: 'created_at DESC, id DESC',
    );
  }

  Future<List<String>> _getAliases(int itemId) async {
    final db = await _db.database;
    final rows = await db.query('item_aliases', where: 'item_id = ?', whereArgs: [itemId]);
    return rows.map((r) => r['alias'] as String).toList();
  }

  Future<int> getItemCount(int shopId) async {
    final db = await _db.database;
    final result = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM items WHERE shop_id = ? AND is_active = 1', [shopId]);
    return result.first['cnt'] as int? ?? 0;
  }

  Future<int> getInStockCount(int shopId) async {
    final db = await _db.database;
    final result = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM items WHERE shop_id = ? AND is_active = 1 AND stock_quantity > 0',
        [shopId]);
    return result.first['cnt'] as int? ?? 0;
  }

  /// All items for [shopId] updated since [since] (or all, if null),
  /// including inactive/deactivated ones — used for cloud sync, which must
  /// mirror deactivation too. Unlike [getAllItems], not filtered by
  /// `is_active`.
  Future<List<Item>> getItemsUpdatedSince(int shopId, DateTime? since) async {
    final db = await _db.database;
    final rows = since == null
        ? await db.query('items', where: 'shop_id = ?', whereArgs: [shopId])
        : await db.query(
            'items',
            where: 'shop_id = ? AND updated_at > ?',
            whereArgs: [shopId, since.toIso8601String()],
          );
    final items = <Item>[];
    for (final row in rows) {
      final aliases = await _getAliases(row['id'] as int);
      items.add(Item.fromMap(row, aliases: aliases));
    }
    return items;
  }

  /// Applies the server's authoritative stock (QA-SYNC-02): after the cloud
  /// merges every device's inventory ledger, a phone whose own copy is stale
  /// is told the merged number. Deliberately writes ONLY stock_quantity - no
  /// updated_at bump (it is not a user edit, so it must not be re-pushed) and
  /// no inventory transaction (the ledger already explains the change).
  /// Returns how many rows changed.
  Future<int> applyServerStock(Map<int, int> stockByItemId) async {
    if (stockByItemId.isEmpty) return 0;
    final db = await _db.database;
    var changed = 0;
    await db.transaction((txn) async {
      for (final e in stockByItemId.entries) {
        changed += await txn.rawUpdate(
          'UPDATE items SET stock_quantity = ? WHERE id = ? AND stock_quantity <> ?',
          [e.value, e.key, e.value],
        );
      }
    });
    return changed;
  }

  /// Raw inventory-ledger rows for [shopId] created since [since] (or all, if
  /// null) — used for cloud sync. There's no dedicated model/repository for
  /// this append-only table, so rows are returned as plain maps.
  Future<List<Map<String, Object?>>> getInventoryTransactionsSince(
      int shopId, DateTime? since) async {
    final db = await _db.database;
    if (since == null) {
      return db.rawQuery('''
        SELECT it.* FROM inventory_transactions it
        JOIN items p ON p.id = it.item_id
        WHERE p.shop_id = ?
      ''', [shopId]);
    }
    return db.rawQuery('''
      SELECT it.* FROM inventory_transactions it
      JOIN items p ON p.id = it.item_id
      WHERE p.shop_id = ? AND it.created_at > ?
    ''', [shopId, since.toIso8601String()]);
  }

  // ── Item images (Phase 2: multiple images per item) ──────────────────────
  //
  // items.image_path/image_url stay as a denormalized cache of whichever row
  // here is the primary — see item_images' own doc comment in
  // database_helper.dart. Every write below keeps that cache in sync in the
  // same transaction, so every existing single-image read path (ItemAvatar,
  // invoice PDFs, sync, ...) keeps working with zero changes.

  Future<List<ItemImage>> getImages(int itemId) async {
    final db = await _db.database;
    final rows = await db.query('item_images',
        where: 'item_id = ?', whereArgs: [itemId], orderBy: 'sort_order ASC, id ASC');
    return rows.map(ItemImage.fromMap).toList();
  }

  Future<void> _syncPrimaryCache(DatabaseExecutor txn, int itemId) async {
    final rows = await txn.query('item_images',
        where: 'item_id = ? AND is_primary = 1', whereArgs: [itemId], limit: 1);
    await txn.update(
      'items',
      {
        'image_path': rows.isNotEmpty ? rows.first['image_path'] as String? : null,
        'image_url': rows.isNotEmpty ? rows.first['image_url'] as String? : null,
      },
      where: 'id = ?',
      whereArgs: [itemId],
    );
  }

  /// Every gallery mutation must bump this so the item is picked up by
  /// [getItemsUpdatedSince] (push) and wins freshness comparisons on pull —
  /// without it, adding a second/third (non-primary) image never changed any
  /// column on `items` itself, so the item was never queued for push at all
  /// and that image silently never reached the cloud.
  Future<void> _touchItemUpdatedAt(DatabaseExecutor txn, int itemId) async {
    await txn.update('items', {'updated_at': DateTime.now().toIso8601String()},
        where: 'id = ?', whereArgs: [itemId]);
  }

  /// Adds one image to the item's gallery. The very first image an item
  /// gets is automatically primary (there's nothing to choose between yet);
  /// later ones are added non-primary — the caller uses [setPrimaryImage]
  /// to change that.
  Future<int> addImage(int itemId, {String? imagePath, String? imageUrl}) async {
    final db = await _db.database;
    return db.transaction((txn) async {
      final existing = await txn.query('item_images', where: 'item_id = ?', whereArgs: [itemId]);
      final isFirst = existing.isEmpty;
      final maxOrder = existing.isEmpty
          ? -1
          : existing.map((r) => r['sort_order'] as int? ?? 0).reduce((a, b) => a > b ? a : b);
      final id = await txn.insert('item_images', {
        'item_id': itemId,
        'image_path': imagePath,
        'image_url': imageUrl,
        'sort_order': maxOrder + 1,
        'is_primary': isFirst ? 1 : 0,
        'created_at': DateTime.now().toIso8601String(),
      });
      if (isFirst) await _syncPrimaryCache(txn, itemId);
      await _touchItemUpdatedAt(txn, itemId);
      return id;
    });
  }

  /// Persists a Cloudinary URL for one already-added image — the per-image
  /// counterpart of [setImageUrl], called by cloud sync's push step once it
  /// uploads a not-yet-uploaded gallery image (every image, not just the
  /// primary one).
  Future<void> setImageImageUrl(int imageId, String url) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final rows = await txn.query('item_images',
          columns: ['item_id', 'is_primary'], where: 'id = ?', whereArgs: [imageId]);
      if (rows.isEmpty) return;
      await txn.update('item_images', {'image_url': url}, where: 'id = ?', whereArgs: [imageId]);
      if ((rows.first['is_primary'] as int? ?? 0) == 1) {
        await _syncPrimaryCache(txn, rows.first['item_id'] as int);
      }
    });
  }

  /// Removes one image. If it was the primary, the next image by sort order
  /// (if any) automatically becomes primary — an item is never left with
  /// images but no primary among them.
  Future<void> removeImage(int itemId, int imageId) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      final rows = await txn.query('item_images', where: 'id = ?', whereArgs: [imageId]);
      if (rows.isEmpty) return;
      final wasPrimary = (rows.first['is_primary'] as int? ?? 0) == 1;
      await txn.delete('item_images', where: 'id = ?', whereArgs: [imageId]);
      if (wasPrimary) {
        final remaining = await txn.query('item_images',
            where: 'item_id = ?', whereArgs: [itemId], orderBy: 'sort_order ASC, id ASC', limit: 1);
        if (remaining.isNotEmpty) {
          await txn.update('item_images', {'is_primary': 1},
              where: 'id = ?', whereArgs: [remaining.first['id']]);
        }
        await _syncPrimaryCache(txn, itemId);
      }
      await _touchItemUpdatedAt(txn, itemId);
    });
  }

  Future<void> setPrimaryImage(int itemId, int imageId) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.update('item_images', {'is_primary': 0}, where: 'item_id = ?', whereArgs: [itemId]);
      await txn.update('item_images', {'is_primary': 1}, where: 'id = ?', whereArgs: [imageId]);
      await _syncPrimaryCache(txn, itemId);
      await _touchItemUpdatedAt(txn, itemId);
    });
  }

  /// Persists a new display order — [orderedImageIds] must list every image
  /// id currently on the item, in the order they should appear.
  Future<void> reorderImages(int itemId, List<int> orderedImageIds) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      for (var i = 0; i < orderedImageIds.length; i++) {
        await txn.update('item_images', {'sort_order': i},
            where: 'id = ?', whereArgs: [orderedImageIds[i]]);
      }
      await _touchItemUpdatedAt(txn, itemId);
    });
  }
}
