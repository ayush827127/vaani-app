import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// QA-SYNC-03: list screens load once in initState, so data that a sync pulled
/// from the cloud (items, customers, bills, stock) stayed invisible until the
/// app was restarted. A sync now announces completion here and every screen
/// that shows synced data reloads itself - no restart, no manual refresh.
class SyncEvents {
  SyncEvents._();

  /// Bumped after every completed sync (success or not: a pull can have
  /// applied changes even when the push that followed it failed).
  static final ValueNotifier<int> dataChanged = ValueNotifier<int>(0);

  static void notifyDataChanged() => dataChanged.value++;
}

/// Mix into a screen's State and implement [onSyncedDataChanged] (usually the
/// screen's existing load method). The listener is removed on dispose and is
/// never called on an unmounted State.
mixin SyncRefreshMixin<T extends StatefulWidget> on State<T> {
  /// Reload whatever this screen shows from the local database.
  void onSyncedDataChanged();

  void _onSyncEvent() {
    if (mounted) onSyncedDataChanged();
  }

  @override
  void initState() {
    super.initState();
    SyncEvents.dataChanged.addListener(_onSyncEvent);
  }

  @override
  void dispose() {
    SyncEvents.dataChanged.removeListener(_onSyncEvent);
    super.dispose();
  }
}
