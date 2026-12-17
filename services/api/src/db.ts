import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

// One SQLite file. A single-owner service with a handful of writers a minute
// does not need a database server, and a file is trivially backed up.

const MIGRATIONS: string[][] = [
  [
    `CREATE TABLE records (
       entity      TEXT    NOT NULL,
       uid         TEXT    NOT NULL,
       data        TEXT    NOT NULL,
       deleted     INTEGER NOT NULL DEFAULT 0,
       updated_at  INTEGER NOT NULL,   -- when the change was made, by its author's clock (ms)
       seq         INTEGER NOT NULL,   -- server order; what a pull cursor counts
       origin      TEXT    NOT NULL,   -- 'device' | 'mcp' | 'google' | 'server' | 'import'
       PRIMARY KEY (entity, uid)
     )`,
    `CREATE INDEX idx_records_seq ON records(seq)`,
    `CREATE INDEX idx_records_entity ON records(entity, deleted)`,
    `CREATE TABLE counters (name TEXT PRIMARY KEY, value INTEGER NOT NULL)`,
    `INSERT INTO counters (name, value) VALUES ('seq', 0)`,

    `CREATE TABLE receipts (
       uid        TEXT PRIMARY KEY,
       mime       TEXT NOT NULL,
       size       INTEGER NOT NULL,
       sha256     TEXT NOT NULL,
       created_at INTEGER NOT NULL
     )`,

    `CREATE TABLE tokens (
       id         TEXT PRIMARY KEY,
       name       TEXT NOT NULL,
       scope      TEXT NOT NULL CHECK (scope IN ('device', 'mcp')),
       hash       TEXT NOT NULL UNIQUE,
       created_at INTEGER NOT NULL,
       last_used  INTEGER,
       revoked_at INTEGER
     )`,
    `CREATE TABLE pairing_codes (
       code       TEXT PRIMARY KEY,
       expires_at INTEGER NOT NULL
     )`,

    `CREATE TABLE jobs (
       id          INTEGER PRIMARY KEY AUTOINCREMENT,
       kind        TEXT    NOT NULL,
       key         TEXT    NOT NULL,      -- dedupe: one live job per (kind, key)
       payload     TEXT    NOT NULL DEFAULT '{}',
       status      TEXT    NOT NULL DEFAULT 'queued'
                           CHECK (status IN ('queued', 'running', 'done', 'dead')),
       attempts    INTEGER NOT NULL DEFAULT 0,
       run_after   INTEGER NOT NULL,
       last_error  TEXT,
       created_at  INTEGER NOT NULL,
       updated_at  INTEGER NOT NULL
     )`,
    `CREATE INDEX idx_jobs_due ON jobs(status, run_after)`,
    `CREATE UNIQUE INDEX idx_jobs_live ON jobs(kind, key) WHERE status IN ('queued', 'running')`,

    `CREATE TABLE google_accounts (
       id                TEXT PRIMARY KEY,   -- Google's stable subject id
       email             TEXT NOT NULL,
       refresh_token_enc TEXT NOT NULL,
       access_token      TEXT,
       access_expires_at INTEGER,
       created_at        INTEGER NOT NULL,
       last_error        TEXT
     )`,
    `CREATE TABLE google_calendars (
       uid            TEXT PRIMARY KEY,      -- the calendar record's uid
       account_id     TEXT NOT NULL REFERENCES google_accounts(id) ON DELETE CASCADE,
       calendar_id    TEXT NOT NULL,
       sync_token     TEXT,
       last_synced_at INTEGER,
       channel_id     TEXT,
       channel_token  TEXT,
       resource_id    TEXT,
       channel_expires_at INTEGER,
       UNIQUE (account_id, calendar_id)
     )`,
    `CREATE TABLE oauth_states (
       state      TEXT PRIMARY KEY,
       expires_at INTEGER NOT NULL
     )`,

    `CREATE TABLE bank_transactions (
       uid           TEXT PRIMARY KEY,   -- provider:account:identifier
       provider      TEXT NOT NULL,
       account       TEXT NOT NULL,
       occurred_at   INTEGER NOT NULL,
       processed_at  INTEGER,
       description   TEXT NOT NULL,
       memo          TEXT,
       amount_minor  INTEGER NOT NULL,   -- signed as the bank reports it: negative is money out
       currency      TEXT NOT NULL,
       original_amount_minor INTEGER,
       original_currency     TEXT,
       installment   TEXT,
       status        TEXT,
       raw           TEXT NOT NULL,
       expense_uid   TEXT,               -- the slip this line was matched to or became
       ignored       INTEGER NOT NULL DEFAULT 0,
       imported_at   INTEGER NOT NULL
     )`,
    `CREATE INDEX idx_bank_when ON bank_transactions(occurred_at)`,
  ],
];

export type Db = Database;

export function openDb(path?: string): Db {
  let file = path;
  if (!file) {
    const dir = Bun.env.SPINDLE_DATA_DIR ?? "./data";
    mkdirSync(dir, { recursive: true });
    file = join(dir, "spindle.db");
  }
  const db = new Database(file, { create: true, strict: true });
  db.exec("PRAGMA journal_mode = WAL");
  db.exec("PRAGMA foreign_keys = ON");
  db.exec("PRAGMA busy_timeout = 5000");
  migrate(db);
  return db;
}

function migrate(db: Db): void {
  db.exec("CREATE TABLE IF NOT EXISTS schema_version (version INTEGER NOT NULL)");
  const row = db.query<{ version: number }, []>("SELECT version FROM schema_version").get();
  let version = row?.version ?? 0;
  if (!row) db.exec("INSERT INTO schema_version (version) VALUES (0)");
  for (let i = version; i < MIGRATIONS.length; i++) {
    db.transaction(() => {
      for (const sql of MIGRATIONS[i]!) db.exec(sql);
      db.query("UPDATE schema_version SET version = ?").run(i + 1);
    })();
    version = i + 1;
  }
}
