import '../../../core/db/database_helper.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/utils/constants.dart';
import '../sync_events.dart';
import '../../auth/repositories/shop_repository.dart';
import '../../inventory/repositories/item_repository.dart';
import '../../customers/repositories/customer_repository.dart';
import '../../billing/repositories/invoice_repository.dart';
import '../../billing/repositories/payment_transaction_repository.dart';
import '../../inventory/repositories/category_repository.dart';
import '../../subscription/repositories/subscription_repository.dart';
import '../../../shared/models/item.dart';
import '../../../shared/models/item_image.dart';
import '../../../shared/models/customer.dart';
import '../../../shared/models/invoice.dart';
import '../../../shared/models/payment_transaction.dart';
import '../../../shared/models/shop.dart';
import 'record_sync_state_repository.dart';
import '../services/sync_api_client.dart';
import '../services/cloudinary_upload_service.dart';
import '../../subscription/services/subscription_api_client.dart' show UnauthorizedException;

/// An invoice the server refused. It is kept on the device and marked
/// 'conflict' (see InvoiceRepository.markInvoiceConflict) - never dropped.
class RejectedInvoice {
  final int localId;
  final String reason; // QUOTA | VALIDATION | DUPLICATE_NUMBER
  final String code;
  final String message;
  const RejectedInvoice({
    required this.localId,
    required this.reason,
    required this.code,
    required this.message,
  });
}

class SyncResult {
  final bool success;
  // True when the failure was specifically the backend rejecting the shop's
  // token (expired/invalid) — distinct from a real network failure, since
  // "will retry automatically" is honest for the latter but never true for
  // this: the phone has no way to silently get a new token (re-auth needs a
  // fresh SMS OTP), so the caller should tell the user to log out and back
  // in rather than imply retrying will fix it.
  final bool sessionExpired;
  // The raw exception behind a failed sync — null on success. Kept around
  // (rather than swallowed) purely so callers can show it alongside the
  // friendly "couldn't reach the server" message: that message is a guess at
  // *why* it failed, and has been wrong before (see network_error.dart) —
  // having the actual exception on screen is what makes a wrong guess
  // diagnosable instead of a dead end.
  final Object? error;
  // Top stack frame of [error] — where the failure actually happened, e.g.
  // which model's fromJson threw a null-cast. Cheap enough to always keep;
  // only matters when error is non-null.
  final String? errorDetail;
  final int items;
  final int customers;
  final int invoices;
  final int inventoryTransactions;
  final int paymentTransactions;
  // Invoices the server refused in this cycle (they are now 'conflict' rows).
  final List<RejectedInvoice> rejected;
  // Items/customers the server did not apply this cycle (validation or version conflict).
  final int recordIssues;

  const SyncResult({
    required this.success,
    this.sessionExpired = false,
    this.error,
    this.errorDetail,
    this.items = 0,
    this.customers = 0,
    this.invoices = 0,
    this.inventoryTransactions = 0,
    this.paymentTransactions = 0,
    this.rejected = const [],
    this.recordIssues = 0,
  });

  int get totalRecords =>
      items + customers + invoices + inventoryTransactions + paymentTransactions;

  /// Truthful one-line outcome: never claims records were synced that the
  /// server actually refused.
  String get summary {
    if (rejected.isEmpty) return 'Synced $totalRecords record(s) to the cloud';
    final n = rejected.length;
    final bills = n == 1 ? '1 bill needs' : '$n bills need';
    return 'Synced $totalRecords record(s). $bills attention - '
        'saved on this device, not yet in the cloud.';
  }
}

/// Local ids touched by a pull-merge this cycle, per entity — used to
/// exclude them from the push gathered right after, so nothing pulled this
/// same cycle gets redundantly re-sent back up immediately.
class _PullTouched {
  final Set<int> items;
  final Set<int> customers;
  final Set<int> invoices;
  final Set<int> payments;

  const _PullTouched(this.items, this.customers, this.invoices, this.payments);
}

class DataSyncRepository {
  final SyncApiClient _api;
  final ShopRepository _shopRepo;
  final ItemRepository _itemRepo;
  final CustomerRepository _customerRepo;
  final InvoiceRepository _invoiceRepo;
  final PaymentTransactionRepository _paymentRepo;
  final SubscriptionRepository _subscriptionRepo;
  final CategoryRepository _categoryRepo;
  final CloudinaryUploadService _cloudinary;
  final RecordSyncStateRepository _state = RecordSyncStateRepository();

  // The hourly timer, app-resume check, and manual "Cloud Sync" button can
  // all call syncNow() independently with nothing stopping two calls from
  // overlapping — both would read the same push/pull cursors and race to
  // advance them, risking one call's cursor update clobbering progress the
  // other hadn't actually finished pushing/pulling yet. Guarding here (the
  // one choke point every caller goes through) instead of in each caller
  // means a second call while one is already running just awaits the same
  // in-flight result rather than starting a competing sync.
  Future<SyncResult>? _inFlight;

  DataSyncRepository(
    this._api,
    this._shopRepo,
    this._itemRepo,
    this._customerRepo,
    this._invoiceRepo,
    this._paymentRepo,
    this._subscriptionRepo,
    this._categoryRepo,
    this._cloudinary,
  );

  /// Fetches just the shop's profile fields via the pull endpoint's
  /// `shopProfile` — for the one moment before any local Shop row exists
  /// yet, when every other pull path in this class assumes one already
  /// does (see [_syncNow]'s early `shop?.id == null` return above). Used
  /// only by the multi-business picker, right after
  /// MemberRepository.selectShopAndRefresh has cached a token carrying the
  /// newly chosen shopId — a full pull always includes shopProfile
  /// (pullData's `shopChanged` is unconditionally true when `since` is
  /// null). Returns null on any failure; the caller decides how to react.
  Future<Map<String, dynamic>?> fetchShopProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(AppConstants.keyShopBackendToken) ??
        prefs.getString(AppConstants.keyUserBackendToken);
    if (token == null) return null;
    try {
      final response = await _api.pull(token, null);
      return response['shopProfile'] as Map<String, dynamic>?;
    } catch (e) {
      debugPrint('[Sync] fetchShopProfile failed: $e');
      return null;
    }
  }

  /// Rows changed in the local database since the app opened it. It moves on
  /// every save, whichever screen made it.
  Future<int> localWriteCount() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('SELECT total_changes() AS n');
    return (rows.first['n'] as num).toInt();
  }

  /// Whether this phone holds anything not yet uploaded: a cheap local check,
  /// so a sale made offline is sent soon after the connection returns.
  Future<bool> hasUnsyncedChanges() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(AppConstants.keyShopBackendToken) == null &&
        prefs.getString(AppConstants.keyUserBackendToken) == null) {
      return false;
    }
    final shopId = (await _shopRepo.getShop())?.id;
    if (shopId == null) return false;
    final since = await getLastSyncedAt();
    if (since == null) return true;
    return (await _invoiceRepo.getInvoicesUpdatedSince(shopId, since)).isNotEmpty ||
        (await _paymentRepo.getPaymentTransactionsUpdatedSince(shopId, since)).isNotEmpty ||
        (await _itemRepo.getItemsUpdatedSince(shopId, since)).isNotEmpty ||
        (await _customerRepo.getCustomersUpdatedSince(shopId, since)).isNotEmpty ||
        await _shopOrCategoriesChanged(shopId, since);
  }

  Future<bool> _shopOrCategoriesChanged(int shopId, DateTime since) async {
    final db = await DatabaseHelper.instance.database;
    final at = since.toIso8601String();
    final rows = await db.rawQuery(
      'SELECT 1 FROM categories WHERE shop_id = ? AND created_at > ? '
      'UNION ALL SELECT 1 FROM shops WHERE id = ? AND updated_at > ? LIMIT 1',
      [shopId, at, shopId, at],
    );
    return rows.isNotEmpty;
  }

  Future<DateTime?> getLastSyncedAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppConstants.keyLastFullSyncAt);
    return raw != null ? DateTime.tryParse(raw) : null;
  }

  /// Pushes everything changed since the last successful sync to the
  /// backend. Never throws — failures (offline, not yet linked to the
  /// backend, backend unreachable) return
  /// `SyncResult(success: false)` so callers can always call this safely.
  /// An expired/rejected shop token instead returns
  /// `SyncResult(success: false, sessionExpired: true)` — see
  /// [SyncResult.sessionExpired] for why callers should treat that
  /// differently.
  Future<SyncResult> syncNow() {
    final inFlight = _inFlight;
    if (inFlight != null) return inFlight;
    final result = _syncNow();
    _inFlight = result;
    result.whenComplete(() {
      _inFlight = null;
      // QA-SYNC-03: tell every open screen that synced data may have changed.
      SyncEvents.notifyDataChanged();
    });
    return result;
  }

  Future<SyncResult> _syncNow() async {
    final prefs = await SharedPreferences.getInstance();

    // Falls back to the new User-token when no legacy Shop-token is cached
    // — the case for an invited member's device, which can never obtain a
    // legacy token at all (that's only ever issued to Shop.phone itself).
    // The backend's requireShopOrUserContext already accepts either type
    // transparently; this is the one place the phone-side needs to pick.
    final legacyToken = prefs.getString(AppConstants.keyShopBackendToken);
    final userToken = prefs.getString(AppConstants.keyUserBackendToken);
    final token = legacyToken ?? userToken;
    if (token == null) return const SyncResult(success: false);
    final usingUserToken = legacyToken == null;

    try {
      final shop = await _shopRepo.getShop();
      if (shop?.id == null) return const SyncResult(success: false);
      final shopId = shop!.id!;

      // Pull cloud-side changes (admin panel edits/deletes) down first. A
      // failed pull throws and aborts the whole cycle here — same as a
      // failed push already did before this existed — so a partial pull
      // never gets built on top of by a push. Whatever this touches is
      // excluded from the push gathered below, so nothing pulled this cycle
      // gets redundantly re-sent back up in the same call.
      final touched = await _pullFromCloud(token, shopId, prefs);

      // Re-read the shop — shopProfile may have just been overwritten by
      // the pull merge above, and the push must send the fresh state, not
      // what was in memory before the pull (which would just immediately
      // stomp the cloud's newer values right back).
      final refreshedShop = await _shopRepo.getShop() ?? shop;

      final sinceRaw = prefs.getString(AppConstants.keyLastFullSyncAt);
      final since = sinceRaw != null ? DateTime.tryParse(sinceRaw) : null;
      // Captured before querying so a write that lands mid-sync is simply
      // picked up by the next sync, rather than silently skipped.
      final syncStartedAt = DateTime.now();

      final items = (await _itemRepo.getItemsUpdatedSince(shopId, since))
          .where((p) => !touched.items.contains(p.id))
          .toList();
      final customers = (await _customerRepo.getCustomersUpdatedSince(shopId, since))
          .where((c) => !touched.customers.contains(c.id))
          .toList();
      final invoices = (await _invoiceRepo.getInvoicesUpdatedSince(shopId, since))
          .where((inv) => !touched.invoices.contains(inv.id))
          .toList();
      final inventoryTx = await _itemRepo.getInventoryTransactionsSince(shopId, since);
      final paymentTx = (await _paymentRepo.getPaymentTransactionsUpdatedSince(shopId, since))
          .where((p) => !touched.payments.contains(p.id))
          .toList();

      final categories = await _categoryRepo.getCategories(shopId);

      // Best-effort — a Cloudinary hiccup should never fail the rest of the
      // sync. Only uploads images that haven't been uploaded yet (imageUrl
      // null); already-uploaded ones are skipped.
      final itemsWithImages = await _withUploadedItemImages(items);
      final customersWithImages = await _withUploadedCustomerImages(customers);
      final logoUrl = await _withUploadedShopLogo(refreshedShop);

      // Every item's full gallery rides alongside it in the same payload —
      // see _itemJson's 'images' field and _mergeItems on the pull side.
      // Versions the server last told us about: each edit says which version it was based on, so a
      // stale edit is refused with an explicit conflict instead of overwriting a newer one (QA-SYNC-11).
      final itemVersions = await _state.versions('item', itemsWithImages.map((p) => p.id).whereType<int>());
      final customerVersions = await _state.versions('customer', customersWithImages.map((c) => c.id).whereType<int>());
      final itemPayloads = <Map<String, dynamic>>[];
      for (final p in itemsWithImages) {
        final gallery = p.id != null ? await _itemRepo.getImages(p.id!) : const <ItemImage>[];
        itemPayloads.add(_itemJson(p, gallery, baseVersion: itemVersions[p.id]));
      }

      final payload = {
        'shopProfile': {
          'name': refreshedShop.name,
          'ownerName': refreshedShop.ownerName,
          'address': refreshedShop.address,
          'gstNumber': refreshedShop.gstNumber,
          'currency': refreshedShop.currency,
          'gstEnabled': refreshedShop.gstEnabled,
          'defaultGstRate': refreshedShop.defaultGstRate,
          'upiId': refreshedShop.upiId,
          'categories': categories,
          // Omitted (not sent as null) when we have nothing to say about it
          // locally — e.g. right after a fresh login, before a pull has
          // restored the cached logoUrl and there's no local logoPath file
          // to upload either. The backend treats an absent key as "leave it
          // alone" but an explicit null as "clear it" (shop-sync.service.js:
          // `shopProfile.logoUrl !== undefined`), so sending null here was
          // wiping an already-uploaded logo on the very next sync after
          // logging back in — this was a real, confirmed data-loss bug.
          if (logoUrl != null) 'logoUrl': logoUrl,
        },
        'items': itemPayloads,
        'customers': [for (final c in customersWithImages) _customerJson(c, baseVersion: customerVersions[c.id])],
        'invoices': invoices.map(_invoiceJson).toList(),
        'inventoryTransactions': inventoryTx.map(_inventoryTransactionJson).toList(),
        'paymentTransactions': paymentTx.map(_paymentTransactionJson).toList(),
      };

      // QA-SEC-03: a sync is sent in bounded chunks so even a shop's first,
      // whole-history sync stays far below the server's request-size cap.
      // Every chunk is idempotent server-side, so a failure part-way simply
      // re-sends on the next sync (the cursor below only advances at the end).
      final chunkResults = <Map<String, dynamic>>[];
      for (final chunk in splitSyncPayload(payload)) {
        chunkResults.add(await _api.sync(token, chunk));
      }
      final result = mergeSyncResults(chunkResults);
      await prefs.setString(AppConstants.keyLastFullSyncAt, syncStartedAt.toIso8601String());
      final recordIssues = await _applyRecordFeedback(result, shopId,
          pushedItems: itemsWithImages.map((p) => p.id).whereType<int>(),
          pushedCustomers: customersWithImages.map((c) => c.id).whereType<int>());

      // The server may refuse individual invoices (quota, validation,
      // duplicate number) while still answering 200 for the rest. Record
      // each one durably as 'conflict' so it stays visible and retryable;
      // only the ones the server did NOT refuse are marked synced.
      final rejected = _parseRejected(result);
      final rejectedIds = rejected.map((r) => r.localId).toSet();
      for (final r in rejected) {
        await _invoiceRepo.markInvoiceConflict(r.localId, code: r.code, message: r.message);
      }
      await _invoiceRepo.markInvoicesSynced(
        invoices.map((i) => i.id).whereType<int>().where((id) => !rejectedIds.contains(id)),
      );

      // QA-SYNC-02: the server merges every device's inventory ledger and
      // reports items whose authoritative stock differs from this phone's.
      final stockFix = parseStockCorrections(result);
      if (stockFix.isNotEmpty) await _itemRepo.applyServerStock(stockFix);

      // Keep the subscription/module cache (plan, status, feature gating)
      // consistent across devices as part of the same cloud sync action,
      // rather than requiring a separate manual refresh.
      await _subscriptionRepo.refreshStatus();

      final received = result['received'] as Map<String, dynamic>? ?? {};
      return SyncResult(
        success: true,
        items: received['items'] as int? ?? 0,
        customers: received['customers'] as int? ?? 0,
        invoices: received['invoices'] as int? ?? 0,
        inventoryTransactions: received['inventoryTransactions'] as int? ?? 0,
        paymentTransactions: received['paymentTransactions'] as int? ?? 0,
        rejected: rejected,
        recordIssues: recordIssues,
      );
    } on UnauthorizedException {
      // Dead token — clear whichever one was actually used, so the app
      // stops silently retrying something that can never succeed without a
      // fresh login. There's no refresh-token flow, so this can only be
      // resolved by the user logging out and back in (which requires an
      // SMS OTP) — never by retrying.
      await prefs.remove(usingUserToken ? AppConstants.keyUserBackendToken : AppConstants.keyShopBackendToken);
      return const SyncResult(success: false, sessionExpired: true);
    } catch (e, st) {
      // Full stack goes to the device log; only the top frame (where the
      // cast/error actually happened) rides along in SyncResult.errorDetail
      // so it's visible on screen without needing `flutter logs`/logcat access.
      debugPrint('[Sync] syncNow failed: ${e.runtimeType}: $e\n$st');
      final topFrame = st.toString().split('\n').take(2).join(' | ');
      return SyncResult(success: false, error: e, errorDetail: topFrame);
    }
  }

  /// Max records per array in ONE request. ~250 invoices with line items is a
  /// few hundred KB, comfortably inside the server's 5 MB sync cap.
  static const Map<String, int> syncChunkSizes = {
    'items': 500,
    'customers': 500,
    'invoices': 250,
    'inventoryTransactions': 1000,
    'paymentTransactions': 1000,
  };

  /// Splits one logical sync payload into request-sized chunks. The first
  /// chunk always carries `shopProfile`. Always at least one chunk (an empty
  /// sync still pings the server). Pure - unit tested.
  ///
  /// STOCK SAFETY (QA-SYNC-02): the server seeds a brand-new item's stock from
  /// the phone and applies inventory-ledger rows only for items that already
  /// exist. A ledger row therefore has to travel in the SAME request as its
  /// item whenever that item is part of this sync - otherwise the item could
  /// be created (with its final stock) in one request and have its history
  /// applied again by a later one. Ledger rows for items not in this sync are
  /// spread by size instead.
  @visibleForTesting
  static List<Map<String, dynamic>> splitSyncPayload(Map<String, dynamic> payload,
      {Map<String, int> sizes = syncChunkSizes}) {
    List<dynamic> listOf(String k) => payload[k] is List ? payload[k] as List : const [];
    int chunksFor(int len, int size) => (len + size - 1) ~/ size;

    final items = listOf('items');
    final txns = listOf('inventoryTransactions');
    final itemChunk = <int, int>{}; // item localId -> chunk index
    for (var i = 0; i < items.length; i++) {
      final id = (items[i] as Map)['localId'];
      if (id is int) itemChunk[id] = i ~/ sizes['items']!;
    }
    final tied = <int, List<dynamic>>{}; // chunk -> ledger rows that must stay with their item
    final loose = <dynamic>[];
    for (final t in txns) {
      final c = itemChunk[(t as Map)['itemId']];
      if (c == null) {
        loose.add(t);
      } else {
        (tied[c] ??= []).add(t);
      }
    }

    var chunkCount = 1;
    for (final e in sizes.entries) {
      if (e.key == 'inventoryTransactions') continue;
      chunkCount = chunkCount < chunksFor(listOf(e.key).length, e.value)
          ? chunksFor(listOf(e.key).length, e.value)
          : chunkCount;
    }
    final looseSize = sizes['inventoryTransactions']!;
    if (chunksFor(loose.length, looseSize) > chunkCount) chunkCount = chunksFor(loose.length, looseSize);

    final chunks = <Map<String, dynamic>>[];
    for (var i = 0; i < chunkCount; i++) {
      final chunk = <String, dynamic>{};
      if (i == 0 && payload['shopProfile'] != null) chunk['shopProfile'] = payload['shopProfile'];
      for (final e in sizes.entries) {
        if (payload[e.key] is! List) continue;
        if (e.key == 'inventoryTransactions') continue;
        final list = payload[e.key] as List;
        final start = i * e.value;
        chunk[e.key] = start >= list.length
            ? <dynamic>[]
            : list.sublist(start, (start + e.value).clamp(0, list.length));
      }
      if (payload['inventoryTransactions'] is List) {
        final start = i * looseSize;
        chunk['inventoryTransactions'] = [
          ...?tied[i],
          if (start < loose.length) ...loose.sublist(start, (start + looseSize).clamp(0, loose.length)),
        ];
      }
      chunks.add(chunk);
    }
    return chunks;
  }

  /// Folds the per-chunk server answers back into the single shape the rest
  /// of the sync code already understands. Counts add up; the rejection and
  /// stock-correction lists concatenate; the last quota snapshot wins.
  @visibleForTesting
  static Map<String, dynamic> mergeSyncResults(List<Map<String, dynamic>> results) {
    if (results.length == 1) return results.first;
    final received = <String, int>{};
    final rejectedInvoices = <dynamic>[];
    final stockCorrections = <dynamic>[];
    final rejectedRecords = <dynamic>[];
    final conflicts = <dynamic>[];
    final versions = <String, Map<String, dynamic>>{'items': {}, 'customers': {}};
    var rejected = 0;
    Object? quota;
    for (final r in results) {
      final rr = r['rejectedRecords'];
      if (rr is List) rejectedRecords.addAll(rr);
      final cf = r['conflicts'];
      if (cf is List) conflicts.addAll(cf);
      final vs = r['versions'];
      if (vs is Map) {
        for (final k in const ['items', 'customers']) {
          final m = vs[k];
          if (m is Map) versions[k]!.addAll(m.cast<String, dynamic>());
        }
      }
      final rec = r['received'];
      if (rec is Map) {
        rec.forEach((k, v) => received[k as String] = (received[k] ?? 0) + (v as num).toInt());
      }
      rejected += (r['rejected'] as num?)?.toInt() ?? 0;
      final ri = r['rejectedInvoices'];
      if (ri is List) rejectedInvoices.addAll(ri);
      final sc = r['stockCorrections'];
      if (sc is List) stockCorrections.addAll(sc);
      if (r['invoiceQuota'] != null) quota = r['invoiceQuota'];
    }
    return {
      ...results.last,
      'received': received,
      'rejected': rejected,
      'rejectedInvoices': rejectedInvoices,
      'stockCorrections': stockCorrections,
      'rejectedRecords': rejectedRecords,
      'conflicts': conflicts,
      'versions': versions,
      'invoiceQuota': quota,
    };
  }

  /// Applies the server's per-record answer to an items/customers push (QA-SYNC-11, QA-VAL-ITEM-01):
  ///  - remembers the new server versions so the next edit is based on them;
  ///  - a refused record (validation) is kept locally and listed in Sync issues for correction -
  ///    it never blocks the rest of the sync;
  ///  - a version conflict makes the newer server copy win locally and says so explicitly.
  /// Returns the number of records needing attention.
  Future<int> _applyRecordFeedback(Map<String, dynamic> result, int shopId,
      {required Iterable<int> pushedItems, required Iterable<int> pushedCustomers}) async {
    final versions = result['versions'];
    if (versions is Map) {
      for (final e in const {'items': 'item', 'customers': 'customer'}.entries) {
        final m = versions[e.key];
        if (m is Map) {
          await _state.setVersions(e.value, {
            for (final kv in m.entries)
              if (int.tryParse(kv.key.toString()) != null && kv.value is num)
                int.parse(kv.key.toString()): (kv.value as num).toInt(),
          });
        }
      }
    }
    final problemItems = <int>{};
    final problemCustomers = <int>{};
    final rejectedRecords = result['rejectedRecords'];
    if (rejectedRecords is List) {
      for (final r in rejectedRecords) {
        if (r is! Map || r['localId'] is! int) continue;
        final entity = r['entity'] == 'customer' ? 'customer' : 'item';
        (entity == 'item' ? problemItems : problemCustomers).add(r['localId'] as int);
        await _state.recordIssue(entity, r['localId'] as int,
            code: (r['code'] as String?) ?? 'REJECTED',
            field: r['field'] as String?,
            message: (r['message'] as String?) ?? 'The server did not accept this record.');
      }
    }
    final conflicts = result['conflicts'];
    if (conflicts is List) {
      for (final c in conflicts) {
        if (c is! Map || c['localId'] is! int) continue;
        final entity = c['entity'] == 'customer' ? 'customer' : 'item';
        final id = c['localId'] as int;
        (entity == 'item' ? problemItems : problemCustomers).add(id);
        final current = c['current'];
        if (current is Map<String, dynamic>) {
          if (entity == 'item') {
            await _itemRepo.upsertFromCloud(
              _itemFromCloudJson(current, shopId, isDeleted: current['deletedAt'] != null),
              images: (current['images'] as List?)?.cast<Map<String, dynamic>>() ?? const [],
            );
          } else {
            await _customerRepo.upsertFromCloud(_customerFromCloudJson(current, shopId));
          }
          if (current['version'] is int) await _state.forceVersion(entity, id, current['version'] as int);
        }
        await _state.recordIssue(entity, id,
            code: 'STALE_VERSION',
            message: (c['message'] as String?) ??
                'This record was changed on another device after your copy, so your edit was not applied. The newer version is now shown - please redo your change if you still need it.');
      }
    }
    await _state.clearIssues('item', pushedItems.where((i) => !problemItems.contains(i)));
    await _state.clearIssues('customer', pushedCustomers.where((i) => !problemCustomers.contains(i)));
    return problemItems.length + problemCustomers.length;
  }

  /// `stockCorrections` from the sync response -> {itemLocalId: stock}.
  /// Tolerant of an older server that does not send the field.
  @visibleForTesting
  static Map<int, int> parseStockCorrections(Map<String, dynamic> result) {
    final raw = result['stockCorrections'];
    final out = <int, int>{};
    if (raw is List) {
      for (final e in raw) {
        if (e is Map && e['localId'] is num && e['stockQuantity'] is num) {
          out[(e['localId'] as num).toInt()] = (e['stockQuantity'] as num).toInt();
        }
      }
    }
    return out;
  }

  /// Reads the server's per-invoice rejections. Falls back to the older
  /// `invoiceQuota.rejectedLocalIds` list so a not-yet-updated server still
  /// yields conflict rows instead of a false "synced".
  List<RejectedInvoice> _parseRejected(Map<String, dynamic> result) {
    final out = <RejectedInvoice>[];
    final raw = result['rejectedInvoices'];
    if (raw is List) {
      for (final r in raw) {
        if (r is! Map) continue;
        final id = r['localId'];
        if (id is! int) continue;
        out.add(RejectedInvoice(
          localId: id,
          reason: (r['reason'] as String?) ?? 'VALIDATION',
          code: (r['code'] as String?) ?? 'REJECTED',
          message: (r['message'] as String?) ?? 'The server did not accept this invoice.',
        ));
      }
    }
    if (out.isEmpty) {
      final quota = result['invoiceQuota'];
      final ids = quota is Map ? quota['rejectedLocalIds'] : null;
      if (ids is List) {
        for (final id in ids.whereType<int>()) {
          out.add(RejectedInvoice(
            localId: id,
            reason: 'QUOTA',
            code: 'MONTHLY_INVOICE_LIMIT_REACHED',
            message: 'Monthly invoice limit reached on your plan.',
          ));
        }
      }
    }
    return out;
  }

  /// Uploads any item image that hasn't made it to Cloudinary yet
  /// (imageUrl still null locally) and persists the result, so future syncs
  /// skip it — every image in the gallery, not just the primary one,
  /// otherwise a second/third photo never left the device. Items whose
  /// upload fails (offline, misconfigured) are sent as-is — image sync is
  /// best-effort and never blocks the rest of the sync.
  Future<List<Item>> _withUploadedItemImages(List<Item> items) async {
    if (!_cloudinary.isConfigured) return items;
    final result = <Item>[];
    for (final p in items) {
      if (p.id == null) {
        result.add(p);
        continue;
      }
      var anyUploaded = false;
      final gallery = await _itemRepo.getImages(p.id!);
      for (final img in gallery) {
        if (img.imageUrl == null &&
            img.imagePath != null &&
            img.imagePath!.isNotEmpty &&
            img.id != null &&
            await File(img.imagePath!).exists()) {
          final url = await _cloudinary.uploadImage(img.imagePath!);
          if (url != null) {
            await _itemRepo.setImageImageUrl(img.id!, url);
            anyUploaded = true;
          }
        }
      }
      // The item's own imageUrl/imagePath cache only changes when the
      // primary row got uploaded above (setImageImageUrl re-syncs the
      // cache itself) — re-reading picks that up for _itemJson.
      result.add(anyUploaded ? (await _itemRepo.getItemById(p.id!)) ?? p : p);
    }
    return result;
  }

  /// Uploads any customer photo that hasn't made it to Cloudinary yet
  /// (imageUrl still null locally) and persists the result, so future syncs
  /// skip it — the counterpart of [_withUploadedItemImages] that this
  /// customer photo previously had none of, which is why a customer's photo
  /// never survived a reinstall (it only ever lived in local file storage).
  Future<List<Customer>> _withUploadedCustomerImages(List<Customer> customers) async {
    if (!_cloudinary.isConfigured) return customers;
    final result = <Customer>[];
    for (final cust in customers) {
      if (cust.imageUrl == null &&
          cust.imagePath != null &&
          cust.imagePath!.isNotEmpty &&
          cust.id != null &&
          await File(cust.imagePath!).exists()) {
        final url = await _cloudinary.uploadImage(cust.imagePath!);
        if (url != null) {
          await _customerRepo.setImageUrl(cust.id!, url);
          result.add(cust.copyWith(imageUrl: url));
          continue;
        }
      }
      result.add(cust);
    }
    return result;
  }

  Future<String?> _withUploadedShopLogo(Shop shop) async {
    if (shop.logoUrl != null) return shop.logoUrl;
    if (!_cloudinary.isConfigured || shop.id == null) return null;
    if (shop.logoPath == null || shop.logoPath!.isEmpty) return null;
    if (!await File(shop.logoPath!).exists()) return null;

    final url = await _cloudinary.uploadImage(shop.logoPath!);
    if (url != null) {
      await _shopRepo.setLogoUrl(shop.id!, url);
    }
    return url;
  }

  // ── Pull (cloud → phone) ──────────────────────────────────────────────
  //
  // Conflict rule: most-recent-edit-wins by comparing timestamps — EXCEPT a
  // tombstone (deletedAt set, or a item's isActive going false) always
  // wins unconditionally, regardless of timestamps. That's deliberate, not
  // a shortcut: the phone has no local delete/deactivate action for any of
  // these entities, so a delete never competes with a legitimate local
  // delete — only with unrelated field bumps on the same row (a sale bumps
  // a customer's updated_at, a stock adjustment bumps a item's). Under
  // literal timestamp comparison, a item still selling or a customer
  // still buying would permanently out-race and silently swallow an
  // admin's delete, forever. See the two-way-sync plan for the full
  // reasoning.

  bool _shouldApplyCloudRecord({
    required DateTime? existingUpdatedAt,
    required bool isTombstone,
    required DateTime cloudUpdatedAt,
  }) {
    if (existingUpdatedAt == null) return true; // no local record yet
    if (isTombstone) return true; // deletes always win
    return cloudUpdatedAt.isAfter(existingUpdatedAt);
  }

  Future<Set<int>> _mergeItems(List<dynamic> items, int shopId) async {
    final touched = <int>{};
    for (final raw in items) {
      final json = raw as Map<String, dynamic>;
      final localId = json['localId'] as int;
      final isDeleted = json['deletedAt'] != null;
      // Falls back to createdAt rather than crashing if updatedAt is ever
      // missing — same defense added for payments after a null updatedAt
      // there took down the whole sync cycle (pull is one try block with
      // push in DataSyncRepository.syncNow).
      final cloudUpdatedAt =
          DateTime.parse((json['updatedAt'] ?? json['createdAt']) as String);
      final existing = await _itemRepo.getItemById(localId);
      if (!_shouldApplyCloudRecord(
          existingUpdatedAt: existing?.updatedAt,
          isTombstone: isDeleted,
          cloudUpdatedAt: cloudUpdatedAt)) {
        // Same edit we already hold (e.g. our own push echoed back): just learn its version.
        if (existing != null && cloudUpdatedAt.isAtSameMomentAs(existing.updatedAt) && json['version'] is int) {
          await _state.setVersions('item', {localId: json['version'] as int});
        }
        continue;
      }
      await _itemRepo.upsertFromCloud(
        _itemFromCloudJson(json, shopId, isDeleted: isDeleted),
        images: (json['images'] as List?)?.cast<Map<String, dynamic>>() ?? const [],
      );
      if (json['version'] is int) await _state.forceVersion('item', localId, json['version'] as int);
      touched.add(localId);
    }
    return touched;
  }

  Future<Set<int>> _mergeCustomers(List<dynamic> items, int shopId) async {
    final touched = <int>{};
    for (final raw in items) {
      final json = raw as Map<String, dynamic>;
      final localId = json['localId'] as int;
      final isDeleted = json['deletedAt'] != null;
      // See the matching comment in _mergeItems.
      final cloudUpdatedAt =
          DateTime.parse((json['updatedAt'] ?? json['createdAt']) as String);
      final existing = await _customerRepo.getCustomerById(localId);
      if (!_shouldApplyCloudRecord(
          existingUpdatedAt: existing?.updatedAt,
          isTombstone: isDeleted,
          cloudUpdatedAt: cloudUpdatedAt)) {
        if (existing != null && cloudUpdatedAt.isAtSameMomentAs(existing.updatedAt) && json['version'] is int) {
          await _state.setVersions('customer', {localId: json['version'] as int});
        }
        continue;
      }
      await _customerRepo.upsertFromCloud(_customerFromCloudJson(json, shopId));
      if (json['version'] is int) await _state.forceVersion('customer', localId, json['version'] as int);
      touched.add(localId);
    }
    return touched;
  }

  Future<Set<int>> _mergeInvoices(List<dynamic> items, int shopId) async {
    final touched = <int>{};
    for (final raw in items) {
      final json = raw as Map<String, dynamic>;
      final localId = json['localId'] as int;
      final isDeleted = json['deletedAt'] != null;
      // See the matching comment in _mergeItems.
      final cloudUpdatedAt =
          DateTime.parse((json['updatedAt'] ?? json['createdAt']) as String);
      final existing = await _invoiceRepo.getInvoiceById(localId);
      if (!_shouldApplyCloudRecord(
          existingUpdatedAt: existing?.updatedAt ?? existing?.createdAt,
          isTombstone: isDeleted,
          cloudUpdatedAt: cloudUpdatedAt)) {
        continue;
      }
      await _invoiceRepo.upsertFromCloud(_invoiceFromCloudJson(json, shopId));
      touched.add(localId);
    }
    return touched;
  }

  Future<Set<int>> _mergePayments(List<dynamic> items, int shopId) async {
    final touched = <int>{};
    for (final raw in items) {
      final json = raw as Map<String, dynamic>;
      final localId = json['localId'] as int;
      final isDeleted = json['deletedAt'] != null;
      // updatedAt was only backend-populated going forward (see
      // shop-sync.service.js) — rows synced before that fix still come back
      // with it null, so this falls back to createdAt rather than crashing.
      final cloudUpdatedAt =
          DateTime.parse((json['updatedAt'] ?? json['createdAt']) as String);
      final existing = await _paymentRepo.getById(localId);
      if (!_shouldApplyCloudRecord(
          existingUpdatedAt: existing?.updatedAt ?? existing?.createdAt,
          isTombstone: isDeleted,
          cloudUpdatedAt: cloudUpdatedAt)) {
        continue;
      }
      await _paymentRepo.upsertFromCloud(_paymentFromCloudJson(json, shopId));
      touched.add(localId);
    }
    return touched;
  }

  /// Pulls everything changed on the cloud side since the last successful
  /// pull, merges it in, and advances the pull cursor on success. Uses its
  /// own cursor (keyLastPullSyncAt, stamped from the backend's serverTime)
  /// deliberately separate from the push cursor (keyLastFullSyncAt, phone-
  /// clock-based) — conflating the two would mean a wrong device clock
  /// throws off which cloud changes get fetched.
  Future<_PullTouched> _pullFromCloud(
      String token, int shopId, SharedPreferences prefs) async {
    final sinceRaw = prefs.getString(AppConstants.keyLastPullSyncAt);
    final since = sinceRaw != null ? DateTime.tryParse(sinceRaw) : null;

    // Server-controlled cursor + paging (QA-SYNC-08). The cursor only moves
    // forward after a page has been merged, so an interrupted pull resumes
    // from the last merged page and a repeat delivery is harmless (merge is
    // idempotent by localId / updatedAt).
    var cursor = prefs.getString(AppConstants.keyLastPullCursor);
    final touchedItems = <int>{};
    final touchedCustomers = <int>{};
    final touchedInvoices = <int>{};
    final touchedPayments = <int>{};
    Map<String, dynamic>? shopProfile;
    String? serverTimeSeen;
    var continuation = false;
    for (var page = 0; page < 10000; page++) {
      final response = await _api.pull(token, since,
          cursor: cursor, continuation: continuation);
      touchedItems.addAll(await _mergeItems(response['items'] as List? ?? const [], shopId));
      touchedCustomers.addAll(await _mergeCustomers(response['customers'] as List? ?? const [], shopId));
      touchedInvoices.addAll(await _mergeInvoices(response['invoices'] as List? ?? const [], shopId));
      touchedPayments.addAll(await _mergePayments(response['payments'] as List? ?? const [], shopId));
      shopProfile ??= response['shopProfile'] as Map<String, dynamic>?;
      serverTimeSeen = response['serverTime'] as String? ?? serverTimeSeen;
      final next = response['nextCursor']?.toString();
      if (next != null) {
        cursor = next;
        await prefs.setString(AppConstants.keyLastPullCursor, next);
      }
      continuation = true;
      if (response['hasMore'] != true || next == null) break;
    }
    final items = touchedItems;
    final customers = touchedCustomers;
    final invoices = touchedInvoices;
    final payments = touchedPayments;

    if (shopProfile != null) {
      // The backend bumps Shop.updatedAt via Prisma's @updatedAt on *every*
      // successful sync (it also touches lastDataSyncAt on the same row),
      // not just ones that actually change the profile — so shopProfile
      // shows up in most pull responses regardless. Without this comparison
      // that would unconditionally stomp a local edit that hasn't been
      // pushed up yet, since pull always runs before push in the same
      // cycle. Same "only apply if cloud is strictly newer" rule as every
      // other entity — shop has no tombstone concept, so isTombstone is
      // always false here.
      final localShop = await _shopRepo.getShop();
      final cloudUpdatedAt = DateTime.parse(shopProfile['updatedAt'] as String);
      if (_shouldApplyCloudRecord(
          existingUpdatedAt: localShop?.updatedAt,
          isTombstone: false,
          cloudUpdatedAt: cloudUpdatedAt)) {
        await _shopRepo.mergeFromCloud(
          shopId: shopId,
          name: shopProfile['name'] as String,
          ownerName: shopProfile['ownerName'] as String,
          address: shopProfile['address'] as String?,
          gstNumber: shopProfile['gstNumber'] as String?,
          currency: shopProfile['currency'] as String? ?? 'INR',
          gstEnabled: shopProfile['gstEnabled'] as bool? ?? true,
          defaultGstRate: (shopProfile['defaultGstRate'] as num?)?.toDouble() ?? 5.0,
          upiId: shopProfile['upiId'] as String?,
          logoUrl: shopProfile['logoUrl'] as String?,
          updatedAt: cloudUpdatedAt,
        );
        // Merge, never replace — a category created locally moments before
        // this sync's pull step is, by definition, not in the cloud's list
        // yet (pull always runs before push in this same cycle; see
        // mergeCategories' doc comment for the full reasoning). Replacing
        // wholesale here was deleting it before the push below ever got a
        // chance to upload it.
        final categories = (shopProfile['categories'] as List?)?.cast<String>();
        if (categories != null) {
          await _categoryRepo.mergeCategories(shopId, categories);
        }
      }
    }

    final serverTime = serverTimeSeen;
    if (serverTime != null) {
      await prefs.setString(AppConstants.keyLastPullSyncAt, serverTime);
    }

    return _PullTouched(items, customers, invoices, payments);
  }

  Item _itemFromCloudJson(Map<String, dynamic> json, int shopId, {required bool isDeleted}) {
    return Item(
      id: json['localId'] as int,
      shopId: shopId,
      name: json['name'] as String,
      sku: json['sku'] as String?,
      barcode: json['barcode'] as String?,
      category: json['category'] as String?,
      costPrice: (json['costPrice'] as num).toDouble(),
      sellingPrice: (json['sellingPrice'] as num).toDouble(),
      mrp: (json['mrp'] as num?)?.toDouble(),
      gstRate: (json['gstRate'] as num).toDouble(),
      stockQuantity: json['stockQuantity'] as int,
      reorderLevel: json['reorderLevel'] as int,
      imageUrl: json['imageUrl'] as String?,
      description: json['description'] as String?,
      itemType: ItemType.fromDbValue(json['itemType'] as String?),
      inventoryEnabled: json['inventoryEnabled'] as bool? ?? true,
      aliases: (json['aliases'] as List?)?.cast<String>() ?? const [],
      // A tombstone always forces inactive, regardless of the isActive value
      // the cloud row happened to carry (deleting a item shouldn't
      // depend on its unrelated status field ever having been toggled).
      isActive: isDeleted ? false : (json['isActive'] as bool? ?? true),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }

  Customer _customerFromCloudJson(Map<String, dynamic> json, int shopId) {
    return Customer(
      id: json['localId'] as int,
      shopId: shopId,
      name: json['name'] as String,
      phone: json['phone'] as String?,
      email: json['email'] as String?,
      address: json['address'] as String?,
      totalPurchases: (json['totalPurchases'] as num).toDouble(),
      totalBills: json['totalBills'] as int,
      totalOutstanding: (json['totalOutstanding'] as num).toDouble(),
      advanceBalance: (json['advanceBalance'] as num).toDouble(),
      lastVisit: json['lastVisit'] != null ? DateTime.parse(json['lastVisit'] as String) : null,
      imageUrl: json['imageUrl'] as String?,
      deletedAt: json['deletedAt'] != null ? DateTime.parse(json['deletedAt'] as String) : null,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }

  Invoice _invoiceFromCloudJson(Map<String, dynamic> json, int shopId) =>
      invoiceFromCloudJson(json, shopId);

  PaymentTransaction _paymentFromCloudJson(Map<String, dynamic> json, int shopId) {
    return PaymentTransaction(
      id: json['localId'] as int,
      shopId: shopId,
      customerId: json['customerId'] as int,
      invoiceId: json['invoiceId'] as int?,
      type: json['type'] as String,
      amount: (json['amount'] as num).toDouble(),
      paymentMode: json['paymentMode'] as String,
      notes: json['notes'] as String?,
      deletedAt: json['deletedAt'] != null ? DateTime.parse(json['deletedAt'] as String) : null,
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: json['updatedAt'] != null
          ? DateTime.parse(json['updatedAt'] as String)
          : DateTime.parse(json['createdAt'] as String),
      customerOutstandingBefore: (json['customerOutstandingBefore'] as num?)?.toDouble(),
      customerAdvanceBefore: (json['customerAdvanceBefore'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> _itemJson(Item p, List<ItemImage> images, {int? baseVersion}) => {
        'localId': p.id,
        if (baseVersion != null) 'baseVersion': baseVersion,
        'name': p.name,
        'sku': p.sku,
        'barcode': p.barcode,
        'category': p.category,
        'costPrice': p.costPrice,
        'sellingPrice': p.sellingPrice,
        'mrp': p.mrp,
        'gstRate': p.gstRate,
        'stockQuantity': p.stockQuantity,
        'reorderLevel': p.reorderLevel,
        'imagePath': p.imagePath,
        'imageUrl': p.imageUrl,
        'description': p.description,
        'itemType': p.itemType.dbValue,
        'inventoryEnabled': p.inventoryEnabled,
        'aliases': p.aliases,
        // The full gallery, so every item behaves identically after a sync
        // round-trip instead of only its primary image surviving. A local
        // file path is never sent (meaningless off-device) — an image not
        // yet uploaded to Cloudinary is simply skipped, same as the single
        // imagePath/imageUrl pair above.
        'images': images
            .where((img) => img.imageUrl != null)
            .map((img) => {
                  'imageUrl': img.imageUrl,
                  'sortOrder': img.sortOrder,
                  'isPrimary': img.isPrimary,
                })
            .toList(),
        'isActive': p.isActive,
        'createdAt': p.createdAt.toIso8601String(),
        'updatedAt': p.updatedAt.toIso8601String(),
      };

  Map<String, dynamic> _customerJson(Customer c, {int? baseVersion}) => {
        'localId': c.id,
        if (baseVersion != null) 'baseVersion': baseVersion,
        'name': c.name,
        'phone': c.phone,
        'email': c.email,
        'address': c.address,
        'totalPurchases': c.totalPurchases,
        'totalBills': c.totalBills,
        'totalOutstanding': c.totalOutstanding,
        'advanceBalance': c.advanceBalance,
        'lastVisit': c.lastVisit?.toIso8601String(),
        'imageUrl': c.imageUrl,
        'createdAt': c.createdAt.toIso8601String(),
        'updatedAt': c.updatedAt.toIso8601String(),
      };

  Map<String, dynamic> _invoiceJson(Invoice inv) => {
        'localId': inv.id,
        'invoiceNumber': inv.invoiceNumber,
        'customerId': inv.customerId,
        'customerName': inv.customerName,
        'subtotal': inv.subtotal,
        'discountType': inv.discountType,
        'discountValue': inv.discountValue,
        'discountAmount': inv.discountAmount,
        'gstAmount': inv.gstAmount,
        'grandTotal': inv.grandTotal,
        'receivedAmount': inv.receivedAmount,
        'pendingAmount': inv.pendingAmount,
        'paymentMode': inv.paymentMode,
        'status': inv.status,
        'notes': inv.notes,
        'isVoiceCreated': inv.isVoiceCreated,
        // 1 = totals came from the integer-paise engine, so the server may
        // recompute and require an exact match. Legacy rows send 0.
        'calcVersion': inv.calcVersion,
        'taxOverrideType': inv.taxOverrideType,
        'taxOverrideValue': inv.taxOverrideValue,
        // Return/cancellation audit; omitted when the bill was never returned so older servers see no change.
        if (inv.originalGrandTotal != null) 'originalGrandTotal': inv.originalGrandTotal,
        if (inv.originalReceivedAmount != null) 'originalReceivedAmount': inv.originalReceivedAmount,
        if (inv.refundedAmount > 0) 'refundedAmount': inv.refundedAmount,
        'createdAt': inv.createdAt.toIso8601String(),
        'updatedAt': (inv.updatedAt ?? inv.createdAt).toIso8601String(),
        'items': inv.items
            .map((item) => {
                  'localId': item.id,
                  'itemId': item.itemId,
                  'itemName': item.itemName,
                  'itemType': item.itemType.dbValue,
                  // Whether this line deducted stock when it was sold. Returns and
                  // cancellations on ANY device must follow it, never the live item flag.
                  'inventoryTracked': item.inventoryTracked,
                  'quantity': item.quantity,
                  'sellingPrice': item.sellingPrice,
                  'gstRate': item.gstRate,
                  'gstAmount': item.gstAmount,
                  'lineTotal': item.lineTotal,
                  'returnedQuantity': item.returnedQuantity,
                })
            .toList(),
      };

  Map<String, dynamic> _inventoryTransactionJson(Map<String, Object?> row) => {
        'localId': row['id'],
        'itemId': row['item_id'],
        'invoiceId': row['invoice_id'],
        'type': row['type'],
        'reason': row['reason'],
        'quantityChange': row['quantity_change'],
        'stockBefore': row['stock_before'],
        'stockAfter': row['stock_after'],
        'notes': row['notes'],
        'createdAt': row['created_at'],
      };

  Map<String, dynamic> _paymentTransactionJson(PaymentTransaction p) => {
        'localId': p.id,
        'customerId': p.customerId,
        'invoiceId': p.invoiceId,
        'type': p.type,
        'amount': p.amount,
        'paymentMode': p.paymentMode,
        'notes': p.notes,
        'createdAt': p.createdAt.toIso8601String(),
        'updatedAt': (p.updatedAt ?? p.createdAt).toIso8601String(),
        // Lets the backend detect a real concurrent-write conflict on this
        // customer's balance — see PaymentTransactionRepository.insert()'s
        // doc comment for where this gets captured. Omitted (not sent as
        // null) when absent, so an older local row from before this field
        // existed is simply never checked, never treated as a mismatch.
        if (p.customerOutstandingBefore != null)
          'customerOutstandingBefore': p.customerOutstandingBefore,
        if (p.customerAdvanceBefore != null) 'customerAdvanceBefore': p.customerAdvanceBefore,
      };
}

/// Builds a local [Invoice] from a cloud pull payload (top-level so it can be tested).
@visibleForTesting
Invoice invoiceFromCloudJson(Map<String, dynamic> json, int shopId) {
  final localId = json['localId'] as int;
  final itemsJson = (json['items'] as List?) ?? const [];
  final items = itemsJson.map((raw) {
    final item = raw as Map<String, dynamic>;
    return InvoiceItem(
      invoiceId: localId,
      itemId: item['itemId'] as int,
      itemName: item['itemName'] as String,
      itemType: ItemType.fromDbValue(item['itemType'] as String?),
      // Older servers do not send the flag: a service never tracked stock,
      // anything else is assumed to have (the historical default).
      inventoryTracked: item['inventoryTracked'] as bool? ??
          ItemType.fromDbValue(item['itemType'] as String?) != ItemType.service,
      quantity: item['quantity'] as int,
      sellingPrice: (item['sellingPrice'] as num).toDouble(),
      gstRate: (item['gstRate'] as num?)?.toDouble() ?? 0,
      gstAmount: (item['gstAmount'] as num?)?.toDouble() ?? 0,
      lineTotal: (item['lineTotal'] as num).toDouble(),
      returnedQuantity: (item['returnedQuantity'] as num?)?.toInt() ?? 0,
    );
  }).toList();

  return Invoice(
    id: localId,
    invoiceNumber: json['invoiceNumber'] as String,
    shopId: shopId,
    customerId: json['customerId'] as int?,
    customerName: json['customerName'] as String? ?? 'Walk-in Customer',
    subtotal: (json['subtotal'] as num).toDouble(),
    discountType: json['discountType'] as String? ?? 'none',
    discountValue: (json['discountValue'] as num?)?.toDouble() ?? 0,
    discountAmount: (json['discountAmount'] as num?)?.toDouble() ?? 0,
    gstAmount: (json['gstAmount'] as num?)?.toDouble() ?? 0,
    grandTotal: (json['grandTotal'] as num).toDouble(),
    receivedAmount: (json['receivedAmount'] as num?)?.toDouble() ?? 0,
    pendingAmount: (json['pendingAmount'] as num?)?.toDouble() ?? 0,
    paymentMode: json['paymentMode'] as String? ?? 'cash',
    status: json['status'] as String? ?? 'paid',
    notes: json['notes'] as String?,
    isVoiceCreated: json['isVoiceCreated'] as bool? ?? false,
    originalGrandTotal: (json['originalGrandTotal'] as num?)?.toDouble(),
    originalReceivedAmount: (json['originalReceivedAmount'] as num?)?.toDouble(),
    refundedAmount: (json['refundedAmount'] as num?)?.toDouble() ?? 0,
    deletedAt: json['deletedAt'] != null ? DateTime.parse(json['deletedAt'] as String) : null,
    createdAt: DateTime.parse(json['createdAt'] as String),
    updatedAt: DateTime.parse(json['updatedAt'] as String),
    items: items,
  );
}
