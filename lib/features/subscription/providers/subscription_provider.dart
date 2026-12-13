import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/di/injector.dart';
import '../models/subscription_status.dart';
import '../repositories/subscription_repository.dart';

final subscriptionProvider =
    StateNotifierProvider<SubscriptionNotifier, SubscriptionStatus?>(
        (ref) => SubscriptionNotifier());

class SubscriptionNotifier extends StateNotifier<SubscriptionStatus?> {
  SubscriptionNotifier() : super(null) {
    _loadCached();
  }

  Future<void> _loadCached() async {
    final cached = await getIt<SubscriptionRepository>().getCachedStatus();
    if (mounted) state = cached;
  }

  /// Triggers a backend re-check and reloads the cache into state. Safe to
  /// call anytime (offline included) — the underlying repository call never
  /// throws.
  Future<void> refresh() async {
    await getIt<SubscriptionRepository>().refreshStatus();
    await _loadCached();
  }

  /// Re-reads the on-disk cache into state without hitting the network.
  /// Use after something else has already refreshed the cache from the
  /// backend — e.g. DataSyncRepository.syncNow(), which is a plain GetIt
  /// singleton with no Riverpod [ref] of its own, so it can update
  /// SharedPreferences but can't push the change into this provider's
  /// in-memory state on its own.
  Future<void> reloadFromCache() async {
    await _loadCached();
  }

  /// Uses the same entitlement rules as the route guard.
  bool isModuleEnabled(String moduleKey) =>
      SubscriptionStatus.allowsModule(state, moduleKey);
}
