import 'dart:async';
import '../../../core/di/injector.dart';
import '../repositories/data_sync_repository.dart';

/// Uploads shortly after anything is saved on the phone, retries while offline,
/// and keeps the hourly sync that brings down changes made elsewhere. A plain
/// in-app timer: nothing runs once the app is closed.
class DataSyncScheduler {
  static const interval = Duration(hours: 1);

  /// How often to look for a new local write. Saves are sent once a whole tick
  /// passes without another one.
  static const tick = Duration(seconds: 2);

  /// Automatic syncs are at least this far apart, so a busy counter batches
  /// its sales instead of running into the server's request limit.
  static const minGap = Duration(seconds: 10);

  /// Wait after a failed upload; doubles up to [maxRetry].
  static const firstRetry = Duration(seconds: 16);
  static const maxRetry = Duration(seconds: 64);

  Timer? _timer;
  Timer? _watchTimer;

  int? _seenWrites;
  bool _unsent = false;
  bool _busy = false;
  Duration _sinceAttempt = minGap;
  Duration? _retryAfter;

  void start() {
    stop();
    _timer = Timer.periodic(interval, (_) => getIt<DataSyncRepository>().syncNow());
    _watchTimer = Timer.periodic(tick, (_) => _watch());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _watchTimer?.cancel();
    _watchTimer = null;
  }

  Future<void> _watch() async {
    _sinceAttempt += tick;
    if (_busy) return;
    _busy = true;
    try {
      final writes = await getIt<DataSyncRepository>().localWriteCount();
      if (writes != _seenWrites) {
        _seenWrites = writes;
        _unsent = true;
        return; // still being written; send once it settles
      }
      final retryDue = _retryAfter != null && _sinceAttempt >= _retryAfter!;
      if (retryDue || (_unsent && _sinceAttempt >= minGap)) await syncPending();
    } finally {
      _busy = false;
    }
  }

  /// Syncs only when there is something to upload. A failed attempt changes
  /// nothing, so it is tried again later.
  Future<bool> syncPending() async {
    final repo = getIt<DataSyncRepository>();
    _unsent = false;
    if (!await repo.hasUnsyncedChanges()) {
      _retryAfter = null;
      return false;
    }
    _sinceAttempt = Duration.zero;
    final result = await repo.syncNow();
    if (result.success || result.sessionExpired) {
      _retryAfter = null;
    } else {
      final next = _retryAfter == null ? firstRetry : _retryAfter! * 2;
      _retryAfter = next > maxRetry ? maxRetry : next;
    }
    return true;
  }

  /// Call when the app resumes from background — syncs immediately if the
  /// app was backgrounded past [interval], instead of waiting for the next
  /// timer tick.
  Future<void> checkOnResume() async {
    if (await syncPending()) return;
    final repo = getIt<DataSyncRepository>();
    final lastSyncedAt = await repo.getLastSyncedAt();
    if (lastSyncedAt == null || DateTime.now().difference(lastSyncedAt) > interval) {
      await repo.syncNow();
    }
  }
}
