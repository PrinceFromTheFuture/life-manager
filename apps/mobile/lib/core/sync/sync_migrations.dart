import 'package:shopping_list/core/db/migration.dart';

/// Schema owned by the sync engine.
///
/// The app keeps its integer ids everywhere; sync only needs to know which
/// server uid each local row is, and what the row looked like the last time
/// the two sides agreed (its hash). Everything else is derived.
const ModuleMigrations syncMigrations = ModuleMigrations(
  moduleId: 'sync',
  migrations: [
    Migration(
      version: 1,
      statements: [
        // One row per synced local row. `kind` names the local table the id
        // belongs to ('expense', 'calendar_block', ...); `entity` is the
        // server's name for it. A uid is unique per entity.
        '''
        CREATE TABLE IF NOT EXISTS sync_links (
          kind      TEXT    NOT NULL,
          local_id  INTEGER NOT NULL,
          entity    TEXT    NOT NULL,
          uid       TEXT    NOT NULL,
          hash      TEXT,
          PRIMARY KEY (kind, local_id)
        )
        ''',
        '''
        CREATE UNIQUE INDEX IF NOT EXISTS idx_sync_links_uid
          ON sync_links(entity, uid)
        ''',
        '''
        CREATE TABLE IF NOT EXISTS sync_state (
          key   TEXT PRIMARY KEY,
          value TEXT
        )
        ''',
        // Which receipt file was last uploaded for an expense, so a photo is
        // sent once and again only when it is replaced.
        '''
        CREATE TABLE IF NOT EXISTS sync_receipts (
          expense_id   INTEGER PRIMARY KEY,
          receipt_path TEXT    NOT NULL,
          uploaded_at  INTEGER NOT NULL
        )
        ''',
        // Google calendars, as the server lists them. Read-only here.
        '''
        CREATE TABLE IF NOT EXISTS sync_calendars (
          uid           TEXT PRIMARY KEY,
          summary       TEXT NOT NULL,
          account_email TEXT NOT NULL,
          color         TEXT,
          access_role   TEXT NOT NULL,
          is_primary    INTEGER NOT NULL DEFAULT 0
        )
        ''',
        // Shared settings the server owns too (default calendar, bank map).
        '''
        CREATE TABLE IF NOT EXISTS sync_settings (
          key   TEXT PRIMARY KEY,
          value TEXT
        )
        ''',
      ],
    ),
  ],
);
