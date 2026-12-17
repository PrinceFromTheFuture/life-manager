import type { Db } from "./db.ts";

// A durable work queue in the same SQLite file. Anything that talks to the
// outside world (WhatsApp, Google) goes through here, so a dropped connection
// or a restart only delays the work; it never loses it.

export type JobRow = {
  id: number;
  kind: string;
  key: string;
  payload: string;
  status: string;
  attempts: number;
  run_after: number;
  last_error: string | null;
  created_at: number;
  updated_at: number;
};

export type JobOutcome = void | { retryInMs: number; note?: string };
export type JobHandler = (payload: any, job: JobRow) => Promise<JobOutcome>;

const MAX_ATTEMPTS = 12;

export function backoffMs(attempts: number): number {
  // 30s, 1m, 2m, 4m ... capped at 2h.
  return Math.min(30_000 * 2 ** Math.max(0, attempts - 1), 2 * 60 * 60_000);
}

export class Jobs {
  private handlers = new Map<string, JobHandler>();
  private timer: ReturnType<typeof setInterval> | null = null;
  private ticking = false;

  constructor(private readonly db: Db) {
    // Anything left 'running' died with the previous process.
    db.query("UPDATE jobs SET status = 'queued' WHERE status = 'running'").run();
  }

  register(kind: string, handler: JobHandler): void {
    this.handlers.set(kind, handler);
  }

  /** Queues work. A live job with the same (kind, key) absorbs the request. */
  enqueue(kind: string, key: string, payload: unknown = {}, delayMs = 0): void {
    const now = Date.now();
    this.db
      .query(
        `INSERT INTO jobs (kind, key, payload, run_after, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT DO UPDATE SET payload = excluded.payload,
           run_after = MIN(jobs.run_after, excluded.run_after), updated_at = excluded.updated_at`,
      )
      .run(kind, key, JSON.stringify(payload ?? {}), now + delayMs, now, now);
  }

  list(opts: { status?: string; limit?: number } = {}): JobRow[] {
    const limit = opts.limit ?? 50;
    if (opts.status) {
      return this.db
        .query<JobRow, [string, number]>("SELECT * FROM jobs WHERE status = ? ORDER BY id DESC LIMIT ?")
        .all(opts.status, limit);
    }
    return this.db.query<JobRow, [number]>("SELECT * FROM jobs ORDER BY id DESC LIMIT ?").all(limit);
  }

  start(tickMs: number): void {
    if (this.timer) return;
    this.timer = setInterval(() => void this.tick(), tickMs);
    void this.tick();
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }

  /** Runs every due job once. Exposed so tests can drive the queue. */
  async tick(): Promise<number> {
    if (this.ticking) return 0;
    this.ticking = true;
    let ran = 0;
    try {
      const due = this.db
        .query<JobRow, [number]>(
          "SELECT * FROM jobs WHERE status = 'queued' AND run_after <= ? ORDER BY run_after LIMIT 20",
        )
        .all(Date.now());
      for (const job of due) {
        ran++;
        await this.run(job);
      }
    } finally {
      this.ticking = false;
    }
    return ran;
  }

  private async run(job: JobRow): Promise<void> {
    const handler = this.handlers.get(job.kind);
    const now = Date.now();
    if (!handler) {
      this.finish(job.id, "dead", `no handler for ${job.kind}`);
      return;
    }
    this.db.query("UPDATE jobs SET status = 'running', attempts = attempts + 1, updated_at = ? WHERE id = ?").run(now, job.id);
    const attempts = job.attempts + 1;
    try {
      const outcome = await handler(JSON.parse(job.payload), { ...job, attempts });
      if (outcome && typeof outcome === "object" && "retryInMs" in outcome) {
        // A deliberate wait (e.g. for a photo still uploading) is not a failure
        // and does not use up an attempt.
        this.db
          .query("UPDATE jobs SET status = 'queued', attempts = attempts - 1, run_after = ?, last_error = ?, updated_at = ? WHERE id = ?")
          .run(Date.now() + outcome.retryInMs, outcome.note ?? null, Date.now(), job.id);
        return;
      }
      this.finish(job.id, "done", null);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      if (attempts >= MAX_ATTEMPTS) {
        this.finish(job.id, "dead", message);
        return;
      }
      this.db
        .query("UPDATE jobs SET status = 'queued', run_after = ?, last_error = ?, updated_at = ? WHERE id = ?")
        .run(Date.now() + backoffMs(attempts), message, Date.now(), job.id);
    }
  }

  private finish(id: number, status: "done" | "dead", error: string | null): void {
    this.db.query("UPDATE jobs SET status = ?, last_error = ?, updated_at = ? WHERE id = ?").run(status, error, Date.now(), id);
    // Keep a week of finished work for the status page, not forever.
    this.db.query("DELETE FROM jobs WHERE status = 'done' AND updated_at < ?").run(Date.now() - 7 * 86_400_000);
  }
}
