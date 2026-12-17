import { createHash } from "node:crypto";
import { mkdirSync, existsSync, rmSync } from "node:fs";
import { join } from "node:path";
import type { Db } from "./db.ts";

// Receipt photos, one per expense, keyed by the expense's uid. Bytes live on
// disk beside the database; the table only says what is there.

const ALLOWED = new Map([
  ["image/jpeg", "jpg"],
  ["image/png", "png"],
  ["image/webp", "webp"],
  ["image/heic", "heic"],
  ["application/pdf", "pdf"],
]);

export const MAX_RECEIPT_BYTES = 20 * 1024 * 1024;

export class ReceiptStore {
  private readonly dir: string;

  constructor(private readonly db: Db, dataDir: string) {
    this.dir = join(dataDir, "receipts");
    mkdirSync(this.dir, { recursive: true });
  }

  private pathFor(uid: string, mime: string): string {
    if (!/^[A-Za-z0-9_.:-]{1,200}$/.test(uid)) throw new Error("bad receipt uid");
    return join(this.dir, `${uid.replace(/:/g, "_")}.${ALLOWED.get(mime) ?? "bin"}`);
  }

  static accepts(mime: string): boolean {
    return ALLOWED.has(mime);
  }

  async put(uid: string, mime: string, bytes: Uint8Array): Promise<{ sha256: string; size: number }> {
    if (!ReceiptStore.accepts(mime)) throw new Error(`unsupported receipt type ${mime}`);
    if (bytes.byteLength > MAX_RECEIPT_BYTES) throw new Error("receipt too large");
    const previous = this.meta(uid);
    const path = this.pathFor(uid, mime);
    await Bun.write(path, bytes);
    if (previous && previous.mime !== mime) {
      const old = this.pathFor(uid, previous.mime);
      if (existsSync(old)) rmSync(old);
    }
    const sha256 = createHash("sha256").update(bytes).digest("hex");
    this.db
      .query(
        `INSERT INTO receipts (uid, mime, size, sha256, created_at) VALUES (?, ?, ?, ?, ?)
         ON CONFLICT (uid) DO UPDATE SET mime = excluded.mime, size = excluded.size, sha256 = excluded.sha256`,
      )
      .run(uid, mime, bytes.byteLength, sha256, Date.now());
    return { sha256, size: bytes.byteLength };
  }

  meta(uid: string): { uid: string; mime: string; size: number; sha256: string } | null {
    return (
      this.db
        .query<{ uid: string; mime: string; size: number; sha256: string }, [string]>(
          "SELECT uid, mime, size, sha256 FROM receipts WHERE uid = ?",
        )
        .get(uid) ?? null
    );
  }

  async read(uid: string): Promise<{ mime: string; bytes: Uint8Array } | null> {
    const meta = this.meta(uid);
    if (!meta) return null;
    const file = Bun.file(this.pathFor(uid, meta.mime));
    if (!(await file.exists())) return null;
    return { mime: meta.mime, bytes: new Uint8Array(await file.arrayBuffer()) };
  }

  remove(uid: string): void {
    const meta = this.meta(uid);
    if (!meta) return;
    const path = this.pathFor(uid, meta.mime);
    if (existsSync(path)) rmSync(path);
    this.db.query("DELETE FROM receipts WHERE uid = ?").run(uid);
  }
}
