import 'package:sqflite/sqflite.dart';

import 'package:shopping_list/core/db/core_migrations.dart';
import 'package:shopping_list/core/db/migration.dart';
import 'package:shopping_list/core/db/migrator.dart';
import 'package:shopping_list/core/sync/sync_migrations.dart';

/// Opens the shared database and hands schema management to [Migrator].
///
/// Every mini-app stores its tables here rather than in its own file. One
/// database means the activity feed can be a single query and future apps can
/// genuinely relate to each other, which is the point of the whole
/// restructure.
///
/// Note there is no `version:` or `onCreate:` — sqflite's global version
/// counter is deliberately unused, because it forces all modules to coordinate
/// through one number. See [Migrator].
class AppDatabase {
  AppDatabase._(this.db, this.path);

  final Database db;

  /// Absolute path of the open file. `:memory:` in headless tests.
  final String path;

  static const String fileName = 'shopping_list.db';

  static Future<AppDatabase> open({
    required List<ModuleMigrations> modules,
    DatabaseFactory? factory,
    String? path,
    bool singleInstance = true,
  }) async {
    final f = factory ?? databaseFactory;
    final dbPath = path ?? '${await f.getDatabasesPath()}/$fileName';

    final db = await f.openDatabase(
      dbPath,
      // The background sync isolate passes false: it gets a connection of its
      // own, so closing it can't close the app's connection to the same file.
      options: OpenDatabaseOptions(onConfigure: _onConfigure, singleInstance: singleInstance),
    );

    // Sync's own tables travel with the shell, like core's: every module can
    // be synced, so none of them owns them.
    await Migrator.run(db, [coreMigrations, syncMigrations, ...modules]);
    return AppDatabase._(db, dbPath);
  }

  /// Foreign keys are off by default in SQLite and must be enabled per
  /// connection, before any migration runs.
  static Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    // Two connections (app and background sync) may write the same file; wait
    // for the other's lock instead of failing.
    await db.rawQuery('PRAGMA busy_timeout = 5000');
  }

  Future<void> close() => db.close();
}
