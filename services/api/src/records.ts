import type { Db } from "./db.ts";
import {
  isEntity,
  type Entity,
  type PullResult,
  type PushChange,
  type PushResult,
  type SyncRecord,
} from "../../../packages/contracts/src/index.ts";

// The record store: every synced thing, keyed by (entity, uid), each write
// stamped with a server sequence number so a client can ask for "everything
// after N" and never miss or double-apply a change.

type Row = {
  entity: string;
  uid: string;
  data: string;
  deleted: number;
  updated_at: number;
  seq: number;
  origin: string;
};

// Fields only the server writes. A client sends a whole body, usually without
// these, and must not erase them by doing so.
const SERVER_FIELDS: Partial<Record<Entity, string[]>> = {
  expense: ["accountant"],
  calendar_event: ["googleId", "etag", "recurringEventId", "htmlLink", "instanceOfSpindleSeries", "origin", "liveCalendarUid"],
  calendar: ["accountId", "accountEmail", "googleCalendarId", "accessRole", "primary", "color", "timeZone"],
};

export function mergeServerFields(entity: Entity, incoming: unknown, previous: unknown): unknown {
  if (!incoming || typeof incoming !== "object" || !previous || typeof previous !== "object") return incoming;
  const next = { ...(incoming as Record<string, unknown>) };
  const prev = previous as Record<string, unknown>;
  for (const key of SERVER_FIELDS[entity] ?? []) {
    if (next[key] === undefined && prev[key] !== undefined) next[key] = prev[key];
  }
  // Once a slip has reached the accountant it stays reached, whatever a
  // device that has not heard yet says.
  if (entity === "expense" && next.transmittedAt == null && prev.transmittedAt != null) {
    next.transmittedAt = prev.transmittedAt;
  }
  return next;
}

export type ChangeListener = (change: {
  record: SyncRecord;
  previous: SyncRecord | null;
}) => void;

function toRecord(row: Row): SyncRecord {
  return {
    entity: row.entity as Entity,
    uid: row.uid,
    data: JSON.parse(row.data),
    deleted: row.deleted === 1,
    updatedAt: row.updated_at,
    seq: row.seq,
    origin: row.origin,
  };
}

export class RecordStore {
  private listeners: ChangeListener[] = [];

  constructor(private readonly db: Db) {}

  onChange(listener: ChangeListener): void {
    this.listeners.push(listener);
  }

  private nextSeq(): number {
    const row = this.db
      .query<{ value: number }, []>(
        "UPDATE counters SET value = value + 1 WHERE name = 'seq' RETURNING value",
      )
      .get();
    return row!.value;
  }

  cursor(): number {
    return this.db
      .query<{ value: number }, []>("SELECT value FROM counters WHERE name = 'seq'")
      .get()!.value;
  }

  get<T = any>(entity: Entity, uid: string): SyncRecord<T> | null {
    const row = this.db
      .query<Row, [string, string]>("SELECT * FROM records WHERE entity = ? AND uid = ?")
      .get(entity, uid);
    return row ? (toRecord(row) as SyncRecord<T>) : null;
  }

  list<T = any>(entity: Entity, opts: { includeDeleted?: boolean } = {}): SyncRecord<T>[] {
    const rows = this.db
      .query<Row, [string]>(
        `SELECT * FROM records WHERE entity = ? ${opts.includeDeleted ? "" : "AND deleted = 0"} ORDER BY seq`,
      )
      .all(entity);
    return rows.map(toRecord) as SyncRecord<T>[];
  }

  /**
   * Writes one record. Last writer wins by `updatedAt`, the author's clock;
   * an older change than what is stored is refused as stale rather than
   * silently rolling the record back. `force` skips that check, for the
   * server's own bookkeeping (delivery status, Google ids).
   */
  put(
    entity: Entity,
    uid: string,
    data: unknown,
    opts: { deleted?: boolean; updatedAt?: number; origin: string; force?: boolean },
  ): { record: SyncRecord; stale: boolean } {
    const updatedAt = opts.updatedAt ?? Date.now();
    const deleted = opts.deleted ?? false;
    let result!: { record: SyncRecord; stale: boolean };
    let previous: SyncRecord | null = null;

    this.db.transaction(() => {
      previous = this.get(entity, uid);
      if (previous && !opts.force && previous.updatedAt > updatedAt) {
        result = { record: previous, stale: true };
        return;
      }
      // A delete keeps the last body, so a tombstone still says what it was.
      const body =
        deleted && data == null && previous
          ? previous.data
          : opts.origin === "device" || opts.origin === "mcp"
            ? mergeServerFields(entity, data ?? {}, previous?.data)
            : (data ?? {});
      const seq = this.nextSeq();
      this.db
        .query(
          `INSERT INTO records (entity, uid, data, deleted, updated_at, seq, origin)
           VALUES (?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT (entity, uid) DO UPDATE SET
             data = excluded.data, deleted = excluded.deleted,
             updated_at = excluded.updated_at, seq = excluded.seq, origin = excluded.origin`,
        )
        .run(entity, uid, JSON.stringify(body), deleted ? 1 : 0, updatedAt, seq, opts.origin);
      result = {
        record: { entity, uid, data: body, deleted, updatedAt, seq, origin: opts.origin },
        stale: false,
      };
    })();

    if (!result.stale) {
      for (const listener of this.listeners) {
        try {
          listener({ record: result.record, previous });
        } catch (error) {
          console.error(`change listener failed for ${entity}/${uid}:`, error);
        }
      }
    }
    return result;
  }

  /** Merges fields into a record's body without touching what it does not name. */
  patch<T extends object>(
    entity: Entity,
    uid: string,
    fields: Partial<T>,
    opts: { origin: string; updatedAt?: number; force?: boolean } = { origin: "server", force: true },
  ): SyncRecord<T> | null {
    const current = this.get<T>(entity, uid);
    if (!current) return null;
    const merged = { ...(current.data as object), ...fields } as T;
    return this.put(entity, uid, merged, {
      origin: opts.origin,
      // Bookkeeping keeps the author's timestamp, so it never outranks an edit
      // the owner made offline in the meantime; the new seq still makes every
      // device pull it.
      updatedAt: opts.updatedAt ?? current.updatedAt,
      force: opts.force ?? true,
      deleted: current.deleted,
    }).record as SyncRecord<T>;
  }

  push(changes: PushChange[], origin: string): PushResult {
    const result: PushResult = { applied: 0, stale: [], rejected: [], cursor: 0 };
    for (const change of changes) {
      if (!isEntity(change.entity)) {
        result.rejected.push({ entity: change.entity, uid: change.uid, error: "unknown entity" });
        continue;
      }
      if (typeof change.uid !== "string" || change.uid.length === 0 || change.uid.length > 200) {
        result.rejected.push({ entity: change.entity, uid: String(change.uid), error: "bad uid" });
        continue;
      }
      if (typeof change.updatedAt !== "number" || !Number.isFinite(change.updatedAt)) {
        result.rejected.push({ entity: change.entity, uid: change.uid, error: "updatedAt required" });
        continue;
      }
      const { stale } = this.put(change.entity, change.uid, change.data ?? null, {
        deleted: change.deleted ?? false,
        updatedAt: change.updatedAt,
        origin,
      });
      if (stale) result.stale.push({ entity: change.entity, uid: change.uid });
      else result.applied++;
    }
    result.cursor = this.cursor();
    return result;
  }

  pull(since: number, limit = 500): PullResult {
    const rows = this.db
      .query<Row, [number, number]>("SELECT * FROM records WHERE seq > ? ORDER BY seq LIMIT ?")
      .all(since, limit + 1);
    const more = rows.length > limit;
    const page = rows.slice(0, limit).map(toRecord);
    return {
      records: page,
      cursor: page.length > 0 ? page[page.length - 1]!.seq : Math.max(since, 0),
      more,
    };
  }
}
