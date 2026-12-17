import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/apps/calendar/state/providers.dart';
import 'package:shopping_list/apps/receipts/state/providers.dart';
import 'package:shopping_list/core/activity/providers.dart';
import 'package:shopping_list/core/providers.dart';
import 'package:shopping_list/core/sync/sync_engine.dart';
import 'package:shopping_list/sync/background_sync.dart';
import 'package:shopping_list/sync/sync_service.dart';

final syncCredentialsProvider = Provider<SyncCredentials>((ref) => SyncCredentials.standard());

final syncEngineProvider = Provider<SyncEngine>(
  (ref) => buildSyncEngine(ref.watch(databaseProvider), ref.watch(imageStoreProvider)),
);

final syncStatusProvider = FutureProvider<SyncStatus>((ref) async {
  ref.watch(syncControllerProvider);
  return readSyncStatus(ref.watch(databaseProvider).db, ref.watch(syncCredentialsProvider));
});

/// What the sync dot says right now.
enum SyncPhase { idle, syncing, failed, unpaired }

final syncControllerProvider = NotifierProvider<SyncController, SyncPhase>(SyncController.new);

/// Keeps the phone and the server in step while the app is open.
///
/// Runs on launch, on return to the foreground, a few seconds after anything
/// is written (the activity feed changes on every write), and every couple of
/// minutes. When the app goes to the background, a one-off background job is
/// left behind with a network constraint, so changes made offline go up as
/// soon as there is a connection again, even if the app is never reopened.
class SyncController extends Notifier<SyncPhase> with WidgetsBindingObserver {
  Timer? _debounce;
  Timer? _periodic;

  static const _afterWrite = Duration(seconds: 4);
  static const _every = Duration(minutes: 2);

  @override
  SyncPhase build() {
    WidgetsBinding.instance.addObserver(this);
    _periodic = Timer.periodic(_every, (_) => unawaited(syncNow()));
    ref.listen(activityFeedProvider, (_, __) => poke());
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _debounce?.cancel();
      _periodic?.cancel();
    });
    Future.microtask(syncNow);
    return SyncPhase.idle;
  }

  @override
  // ignore: avoid_renaming_method_parameters
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) unawaited(syncNow());
    if (lifecycle == AppLifecycleState.paused) unawaited(BackgroundSync.scheduleCatchUp());
  }

  /// Something changed locally; sync shortly, coalescing bursts of writes.
  void poke() {
    _debounce?.cancel();
    _debounce = Timer(_afterWrite, () => unawaited(syncNow()));
  }

  Future<SyncReport?> syncNow() async {
    final api = await ref.read(syncCredentialsProvider).api();
    if (api == null) {
      state = SyncPhase.unpaired;
      return null;
    }
    if (state == SyncPhase.syncing) return null;
    state = SyncPhase.syncing;
    try {
      final report = await ref.read(syncEngineProvider).run(api);
      state = report.errors.isEmpty ? SyncPhase.idle : SyncPhase.failed;
      if (report.applied > 0) _refreshViews();
      return report;
    } on Object {
      state = SyncPhase.failed;
      return null;
    }
  }

  /// The server changed rows under the app's feet; every list re-reads.
  void _refreshViews() {
    ref.invalidate(expensesProvider);
    ref.invalidate(categoriesProvider);
    ref.invalidate(accountsProvider);
    ref.invalidate(paymentMethodsProvider);
    ref.invalidate(activityFeedProvider);
    ref.invalidate(pendingAccountantProvider);
    ref.invalidate(handedAccountantProvider);
    ref.read(financeRevisionProvider.notifier).state++;
    ref.read(calendarTickProvider.notifier).state++;
  }
}
