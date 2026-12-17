import { createHash, randomBytes, randomInt, timingSafeEqual } from "node:crypto";
import type { Db } from "./db.ts";
import { config } from "./config.ts";

export type Principal =
  | { kind: "admin" }
  | { kind: "device" | "mcp"; tokenId: string; name: string };

function sha256(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

function sameSecret(a: string, b: string): boolean {
  const left = Buffer.from(sha256(a));
  const right = Buffer.from(sha256(b));
  return timingSafeEqual(left, right);
}

export class Auth {
  constructor(private readonly db: Db) {}

  /** Mints a token. The plain value is returned once and only its hash is kept. */
  issue(name: string, scope: "device" | "mcp"): { id: string; token: string } {
    const id = randomBytes(6).toString("hex");
    const token = `spn_${scope === "mcp" ? "m" : "d"}_${randomBytes(24).toString("base64url")}`;
    this.db
      .query("INSERT INTO tokens (id, name, scope, hash, created_at) VALUES (?, ?, ?, ?, ?)")
      .run(id, name, scope, sha256(token), Date.now());
    return { id, token };
  }

  revoke(id: string): boolean {
    const result = this.db
      .query("UPDATE tokens SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL")
      .run(Date.now(), id);
    return result.changes > 0;
  }

  list() {
    return this.db
      .query<
        { id: string; name: string; scope: string; created_at: number; last_used: number | null; revoked_at: number | null },
        []
      >("SELECT id, name, scope, created_at, last_used, revoked_at FROM tokens ORDER BY created_at")
      .all();
  }

  resolve(header: string | null | undefined): Principal | null {
    if (!header) return null;
    const match = /^Bearer\s+(.+)$/i.exec(header.trim());
    if (!match) return null;
    const presented = match[1]!.trim();
    if (config.adminToken && sameSecret(presented, config.adminToken)) return { kind: "admin" };
    const row = this.db
      .query<{ id: string; name: string; scope: "device" | "mcp" }, [string]>(
        "SELECT id, name, scope FROM tokens WHERE hash = ? AND revoked_at IS NULL",
      )
      .get(sha256(presented));
    if (!row) return null;
    this.db.query("UPDATE tokens SET last_used = ? WHERE id = ?").run(Date.now(), row.id);
    return { kind: row.scope, tokenId: row.id, name: row.name };
  }

  /** A six-digit code the phone can type once to receive its own token. */
  startPairing(): { code: string; expiresAt: number } {
    const code = String(randomInt(0, 1_000_000)).padStart(6, "0");
    const expiresAt = Date.now() + 15 * 60_000;
    this.db.query("DELETE FROM pairing_codes WHERE expires_at < ?").run(Date.now());
    this.db.query("INSERT OR REPLACE INTO pairing_codes (code, expires_at) VALUES (?, ?)").run(code, expiresAt);
    return { code, expiresAt };
  }

  claimPairing(code: string, deviceName: string): { id: string; token: string } | null {
    const row = this.db
      .query<{ code: string }, [string, number]>(
        "DELETE FROM pairing_codes WHERE code = ? AND expires_at >= ? RETURNING code",
      )
      .get(code.trim(), Date.now());
    if (!row) return null;
    return this.issue(deviceName.slice(0, 80) || "phone", "device");
  }
}
