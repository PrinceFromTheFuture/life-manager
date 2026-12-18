// Everything the service reads from its environment, in one place, so a
// missing value fails at boot rather than on the first request that needs it.

function optional(name: string, fallback = ""): string {
  return (Bun.env[name] ?? fallback).trim();
}

export const config = {
  port: Number(optional("PORT", "8080")),
  dataDir: optional("SPINDLE_DATA_DIR", "./data"),

  // The public origin the service is reached at. Google's redirect URI and
  // push-notification address are built from it.
  publicUrl: optional("SPINDLE_PUBLIC_URL", "http://localhost:8080").replace(/\/$/, ""),

  // Root credential. Used by the operator (CLI, pairing) and never handed to
  // a device; devices and MCP clients get their own revocable tokens.
  adminToken: optional("SPINDLE_ADMIN_TOKEN"),

  // 32 bytes, base64. Encrypts Google refresh tokens at rest.
  secretKey: optional("SPINDLE_SECRET_KEY"),

  googleClientId: optional("GOOGLE_CLIENT_ID"),
  googleClientSecret: optional("GOOGLE_CLIENT_SECRET"),

  // The WhatsApp desk, reached over the private compose network.
  deskUrl: optional("DESK_URL", "http://desk:5555").replace(/\/$/, ""),

  // How long a business slip waits for its photo to arrive from the phone
  // before the accountant is sent a generated record instead.
  // Business slips dated before this are never sent automatically (they were
  // the history the phones brought with them); they can still be sent by hand.
  // Unset means nothing is sent automatically at all.
  accountantAutoSince: Number(optional("ACCOUNTANT_AUTO_SINCE", "0")) || null,
  receiptGraceMs: Number(optional("RECEIPT_GRACE_MINUTES", "240")) * 60_000,

  // Worker cadence.
  jobTickMs: Number(optional("JOB_TICK_MS", "5000")),
  calendarPollMs: Number(optional("CALENDAR_POLL_MS", String(3 * 60_000))),
  disableWorkers: optional("SPINDLE_DISABLE_WORKERS") === "1",
};

export function googleConfigured(): boolean {
  return config.googleClientId.length > 0 && config.googleClientSecret.length > 0;
}

export function assertBootConfig(): void {
  const missing: string[] = [];
  if (!config.adminToken) missing.push("SPINDLE_ADMIN_TOKEN");
  if (!config.secretKey) missing.push("SPINDLE_SECRET_KEY");
  if (missing.length > 0) {
    throw new Error(`Missing required environment: ${missing.join(", ")}`);
  }
}
