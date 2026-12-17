import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shopping_list/app.dart';
import 'package:shopping_list/core/app/app_launch.dart';
import 'package:shopping_list/core/app/registry.dart';
import 'package:shopping_list/core/db/database.dart';
import 'package:shopping_list/core/providers.dart';
import 'package:shopping_list/installed_apps.dart';
import 'package:shopping_list/sync/background_sync.dart';
import 'package:shopping_list/sync/sync_host.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLaunch.listen();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Each module's migrations are collected from the registry, so the database
  // never needs to know which apps exist.
  final database = await AppDatabase.open(
    modules: [for (final app in installedApps) app.migrations],
  );

  unawaited(BackgroundSync.initialize());

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(database),
        registryProvider.overrideWithValue(
          const MiniAppRegistry(installedApps),
        ),
      ],
      child: const SyncHost(child: SpindleApp()),
    ),
  );
}
