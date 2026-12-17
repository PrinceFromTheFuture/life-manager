import { Hono, type Context } from "hono";
import type { Principal } from "./auth.ts";
import type { BankRow } from "./bank.ts";
import { config, googleConfigured } from "./config.ts";
import { handleMcp } from "./mcp.ts";
import { MAX_RECEIPT_BYTES, ReceiptStore } from "./receipts.ts";
import type { Services } from "./services.ts";
import type { Expense, PushRequest } from "../../../packages/contracts/src/index.ts";

type Env = { Variables: { principal: Principal } };

const page = (title: string, body: string) =>
  `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${title}</title><style>body{font:17px/1.5 system-ui,sans-serif;max-width:32rem;margin:15vh auto;padding:0 1.5rem;color:#111}
h1{font-size:1.4rem}p{color:#444}</style></head><body><h1>${title}</h1>${body}</body></html>`;

function escapeHtml(value: string): string {
  return value.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);
}

export function buildApp(services: Services): Hono<Env> {
  const { records, receipts, auth, google, bank, jobs, accountant } = services;
  const app = new Hono<Env>();

  app.onError((error, c) => {
    console.error(`${c.req.method} ${c.req.path}:`, error);
    return c.json({ error: error.message }, 500);
  });

  // ---------------------------------------------------------- public routes

  app.get("/health", (c) => c.json({ ok: true, cursor: records.cursor() }));

  app.post("/v1/pair/claim", async (c) => {
    const body = (await c.req.json().catch(() => ({}))) as { code?: string; deviceName?: string };
    if (!body.code) return c.json({ error: "code required" }, 400);
    const issued = auth.claimPairing(body.code, body.deviceName ?? "phone");
    if (!issued) return c.json({ error: "That code is wrong or has expired" }, 403);
    return c.json({ token: issued.token, tokenId: issued.id });
  });

  app.get("/v1/google/callback", async (c) => {
    const error = c.req.query("error");
    if (error) return c.html(page("Not connected", `<p>Google said: ${escapeHtml(error)}</p>`), 400);
    try {
      const { email } = await google.handleCallback(c.req.query("code") ?? "", c.req.query("state") ?? "");
      return c.html(
        page("Connected", `<p><b>${escapeHtml(email)}</b> is now synced with Spindle. Its calendars will appear on your phone within a minute.</p><p>You can close this tab.</p>`),
      );
    } catch (e) {
      return c.html(page("Not connected", `<p>${escapeHtml((e as Error).message)}</p>`), 400);
    }
  });

  // Google's push pings. Authenticated by the per-channel token, not a bearer.
  app.post("/v1/google/webhook", (c) => {
    google.handleWebhook(c.req.raw.headers);
    return c.body(null, 200);
  });

  // ------------------------------------------------------------ auth gate

  const requireAuth = (...allowed: Principal["kind"][]) =>
    async (c: Context<Env>, next: () => Promise<void>) => {
      const principal = auth.resolve(c.req.header("authorization"));
      if (!principal) return c.json({ error: "unauthorised" }, 401);
      if (principal.kind !== "admin" && !allowed.includes(principal.kind)) return c.json({ error: "forbidden" }, 403);
      c.set("principal", principal);
      await next();
    };

  // ------------------------------------------------------------------ MCP

  app.all("/mcp", requireAuth("mcp"), (c) => handleMcp(services, c.req.raw));

  // ----------------------------------------------------------------- sync

  app.post("/v1/sync/push", requireAuth("device"), async (c) => {
    const body = (await c.req.json()) as PushRequest;
    if (!Array.isArray(body?.changes)) return c.json({ error: "changes[] required" }, 400);
    if (body.changes.length > 2000) return c.json({ error: "at most 2000 changes per push" }, 413);
    const principal = c.get("principal");
    return c.json(records.push(body.changes, principal.kind === "admin" ? "server" : "device"));
  });

  app.get("/v1/sync/pull", requireAuth("device"), (c) => {
    const since = Number(c.req.query("since") ?? "0");
    const limit = Math.min(Number(c.req.query("limit") ?? "500"), 2000);
    return c.json(records.pull(Number.isFinite(since) ? since : 0, limit));
  });

  // ------------------------------------------------------------- receipts

  app.put("/v1/receipts/:uid", requireAuth("device", "mcp"), async (c) => {
    const uid = c.req.param("uid")!;
    const mime = (c.req.header("content-type") ?? "").split(";")[0]!.trim();
    if (!ReceiptStore.accepts(mime)) return c.json({ error: `unsupported type ${mime}` }, 415);
    const bytes = new Uint8Array(await c.req.arrayBuffer());
    if (bytes.byteLength === 0) return c.json({ error: "empty body" }, 400);
    if (bytes.byteLength > MAX_RECEIPT_BYTES) return c.json({ error: "too large" }, 413);
    const stored = await receipts.put(uid, mime, bytes);
    // A waiting delivery for this slip can go now.
    const expense = records.get<Expense>("expense", uid);
    if (expense && expense.data.isBusiness && expense.data.accountant?.status === "pending") {
      jobs.enqueue("accountant.deliver", uid, { uid });
    }
    return c.json(stored);
  });

  app.get("/v1/receipts/:uid", requireAuth("device", "mcp"), async (c) => {
    const found = await receipts.read(c.req.param("uid")!);
    if (!found) return c.json({ error: "not found" }, 404);
    return new Response(found.bytes as Uint8Array<ArrayBuffer>, { headers: { "Content-Type": found.mime } });
  });

  app.on("HEAD", "/v1/receipts/:uid", requireAuth("device", "mcp"), (c) => {
    const meta = receipts.meta(c.req.param("uid")!);
    return meta ? c.body(null, 200, { "x-sha256": meta.sha256 }) : c.body(null, 404);
  });

  // ---------------------------------------------------------- google admin

  app.get("/v1/google/status", requireAuth("device"), (c) =>
    c.json({ configured: googleConfigured(), accounts: google.accounts(), defaultCalendar: google.defaultCalendar() }),
  );

  // A one-time link the phone opens in its browser. No token rides in the URL.
  app.post("/v1/google/connect", requireAuth("device"), (c) => {
    if (!googleConfigured()) return c.json({ error: "Google sign-in is not set up on the server yet" }, 503);
    return c.json({ url: google.connectUrl() });
  });

  app.delete("/v1/google/accounts/:id", requireAuth("device"), async (c) => {
    await google.disconnect(c.req.param("id")!);
    return c.json({ ok: true });
  });

  app.post("/v1/google/sync", requireAuth("device"), (c) => {
    google.pollAll();
    return c.json({ queued: true });
  });

  // ---------------------------------------------------------- accountant

  app.get("/v1/accountant/status", requireAuth("device", "mcp"), async (c) => {
    const desk = await services.desk.status().catch((error: Error) => ({ ready: false, error: error.message }));
    return c.json({ desk });
  });

  app.post("/v1/accountant/send", requireAuth("device"), async (c) => {
    const body = (await c.req.json().catch(() => ({}))) as { uids?: string[] };
    const queued: string[] = [];
    for (const uid of body.uids ?? []) {
      try {
        accountant.sendNow(uid);
        queued.push(uid);
      } catch {
        // unknown slip; ignore
      }
    }
    return c.json({ queued });
  });

  app.post("/v1/accountant/retry", requireAuth("device"), (c) => c.json({ requeued: accountant.retryFailed() }));

  // The WhatsApp QR, for re-linking the desk from the phone or a laptop.
  app.get("/v1/accountant/qr", requireAuth("device"), async (c) => {
    const response = await fetch(`${config.deskUrl}/qr`).catch(() => null);
    if (!response) return c.json({ error: "desk unreachable" }, 502);
    if (response.status === 204) return c.json({ connected: true });
    return new Response(response.body, { status: response.status, headers: { "Content-Type": response.headers.get("content-type") ?? "image/png" } });
  });

  // ----------------------------------------------------------------- bank

  app.post("/v1/bank/import", requireAuth("device"), async (c) => {
    const body = (await c.req.json()) as { rows?: BankRow[] };
    if (!Array.isArray(body?.rows)) return c.json({ error: "rows[] required" }, 400);
    return c.json(bank.import(body.rows));
  });

  // ---------------------------------------------------------------- admin

  app.post("/v1/admin/pair", requireAuth(), (c) => c.json(auth.startPairing()));
  app.post("/v1/admin/tokens", requireAuth(), async (c) => {
    const body = (await c.req.json().catch(() => ({}))) as { name?: string; scope?: "device" | "mcp" };
    return c.json(auth.issue(body.name ?? "token", body.scope === "device" ? "device" : "mcp"));
  });
  app.get("/v1/admin/tokens", requireAuth(), (c) => c.json(auth.list()));
  app.delete("/v1/admin/tokens/:id", requireAuth(), (c) => c.json({ revoked: auth.revoke(c.req.param("id")!) }));
  app.get("/v1/admin/jobs", requireAuth(), (c) => c.json(jobs.list({ status: c.req.query("status"), limit: 100 })));

  return app;
}
