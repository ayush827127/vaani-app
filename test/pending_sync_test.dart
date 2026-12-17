import 'package:flutter_test/flutter_test.dart';
import 'package:vaani/core/di/injector.dart';
import 'package:vaani/features/sync/repositories/data_sync_repository.dart';
import 'package:vaani/features/sync/services/data_sync_scheduler.dart';

class _FakeSync implements DataSyncRepository {
  int writes = 0;
  bool pending = false;
  bool online = false;
  int attempts = 0;

  void save() {
    writes++;
    pending = true;
  }

  @override
  Future<int> localWriteCount() async => writes;

  @override
  Future<bool> hasUnsyncedChanges() async => pending;

  @override
  Future<SyncResult> syncNow() async {
    attempts++;
    if (online) pending = false;
    return SyncResult(success: online);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeSync sync;
  late DataSyncScheduler scheduler;

  setUp(() {
    sync = _FakeSync();
    getIt.registerSingleton<DataSyncRepository>(sync);
    scheduler = DataSyncScheduler();
  });
  tearDown(getIt.reset);

  Future<void> wait(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i += 2) {
      await tester.pump(DataSyncScheduler.tick);
    }
  }

  testWidgets('a save is sent within seconds, and nothing is sent when idle', (tester) async {
    sync.online = true;
    scheduler.start();
    await wait(tester, 60);
    expect(sync.attempts, 0);

    sync.save();
    await wait(tester, 4);
    expect(sync.attempts, 1);
    await wait(tester, 60);
    expect(sync.attempts, 1);
    scheduler.stop();
  });

  testWidgets('quick saves are batched, not sent one by one', (tester) async {
    sync.online = true;
    scheduler.start();
    await wait(tester, 12);
    sync.save();
    await wait(tester, 4);
    sync.save();
    await wait(tester, 4);
    expect(sync.attempts, 1, reason: 'inside the minimum gap');
    await wait(tester, 10);
    expect(sync.attempts, 2);
    scheduler.stop();
  });

  testWidgets('an offline save is retried with a growing wait until it uploads', (tester) async {
    scheduler.start();
    await wait(tester, 12);
    sync.save();
    await wait(tester, 4);
    expect(sync.attempts, 1);
    await wait(tester, 300);
    expect(sync.attempts, inInclusiveRange(5, 8), reason: 'keeps trying, not every tick');

    sync.online = true;
    await wait(tester, 66);
    final sent = sync.attempts;
    expect(sync.pending, false);
    await wait(tester, 200);
    expect(sync.attempts, sent);
    scheduler.stop();
  });
}
