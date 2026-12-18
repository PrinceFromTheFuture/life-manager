import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'package:shopping_list/core/db/database.dart';
import 'package:shopping_list/core/storage/image_store.dart';
import 'package:shopping_list/installed_apps.dart';
import 'package:shopping_list/sync/sync_service.dart';

/// Sync without the app open.
///
/// Two Android WorkManager jobs, both gated on a network connection:
/// a periodic one (every 15 minutes, Android's minimum) and a one-off "catch
/// up" left behind whenever the app goes to the background. WorkManager holds
/// them across reboots and runs them the moment a connection returns, which is
/// what keeps offline edits from waiting for the app to be opened again.
abstract final class BackgroundSync {
  static const _periodic = 'spindle.sync.periodic';
  static const _catchUp = 'spindle.sync.catchup';

  static Future<void> initialize() async {
    try {
      await Workmanager().initialize(callbackDispatcher);
      await Workmanager().registerPeriodicTask(
        _periodic,
        _periodic,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        backoffPolicy: BackoffPolicy.exponential,
      );
    } on Object catch (error) {
      debugPrint('Background sync unavailable: $error');
    }
  }

  static Future<void> scheduleCatchUp() async {
    try {
      await Workmanager().registerOneOffTask(
        _catchUp,
        _catchUp,
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.replace,
        initialDelay: const Duration(seconds: 20),
        backoffPolicy: BackoffPolicy.exponential,
      );
    } on Object catch (error) {
      debugPrint('Could not schedule catch-up sync: $error');
    }
  }
}

/// Runs in a background isolate with no UI: open the database, sync, close.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    final api = await SyncCredentials.standard().api();
    if (api == null) return true;
    final database = await AppDatabase.open(
      modules: [for (final app in installedApps) app.migrations],
      singleInstance: false,
    );
    try {
      await buildSyncEngine(database, ImageStore()).run(api);
      return true;
    } on Object catch (error) {
      debugPrint('Background sync failed: $error');
      // false asks WorkManager to retry with backoff.
      return false;
    } finally {
      await database.close();
    }
  });
}
