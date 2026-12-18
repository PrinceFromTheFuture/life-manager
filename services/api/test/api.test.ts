import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.SPINDLE_ADMIN_TOKEN = "admin-test-token";
process.env.SPINDLE_SECRET_KEY = Buffer.alloc(32, 7).toString("base64");
process.env.GOOGLE_CLIENT_ID = "cid";
process.env.GOOGLE_CLIENT_SECRET = "csecret";
process.env.SPINDLE_PUBLIC_URL = "https://spindle.test";
// Auto-delivery covers slips dated from 1 Oct 2026 in these tests.
process.env.ACCOUNTANT_AUTO_SINCE = String(Date.UTC(2026, 9, 1));

const { createServices } = await import("../src/services.ts");
const { buildApp } = await import("../src/http.ts");
const { fromGoogle, toGoogle, calendarUidFor } = await import("../src/google.ts");
const { seal } = await import("../src/crypto.ts");
const { zonedMidnight } = await import("../src/time.ts");

type Sent = { caption: string; filename: string; mime: string; size: number };

function fakeDesk(ready = true) {
  const sent: Sent[] = [];
  const desk = {
    ready,
    async status() {
      return { ready: desk.ready };
    },
    async send(file: { bytes: Uint8Array; mime: string; filename: string }, caption: string) {
      sent.push({ caption, filename: file.filename, mime: file.mime, size: file.bytes.byteLength });
    },
  };
  return { desk, sent };
}

let dir: string;
let services: ReturnType<typeof createServices>;
let app: ReturnType<typeof buildApp>;
let deskState: ReturnType<typeof fakeDesk>;
let googleCalls: { method: string; url: string; body?: any; headers?: any }[];
let googleRoutes: ((method: string, url: URL, body: any) => Response | undefined)[];

const googleFetch = (async (input: any, init: any = {}) => {
  const url = new URL(String(input));
  const method = init.method ?? "GET";
  const body = init.body && typeof init.body === "string" && init.body.startsWith("{") ? JSON.parse(init.body) : init.body;
  googleCalls.push({ method, url: url.toString(), body, headers: init.headers });
  for (const route of googleRoutes) {
    const response = route(method, url, body);
    if (response) return response;
  }
  return new Response(JSON.stringify({ error: "unrouted" }), { status: 500 });
}) as typeof fetch;

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "spindle-"));
  deskState = fakeDesk();
  googleCalls = [];
  googleRoutes = [];
  services = createServices({ dbPath: join(dir, "t.db"), dataDir: dir, desk: deskState.desk, fetcher: googleFetch });
  app = buildApp(services);
});

afterEach(() => {
  services.db.close();
  rmSync(dir, { recursive: true, force: true });
});

const admin = { Authorization: "Bearer admin-test-token" };

async function deviceToken(): Promise<string> {
  const pair = await (await app.request("/v1/admin/pair", { method: "POST", headers: admin })).json();
  const claim = await app.request("/v1/pair/claim", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ code: pair.code, deviceName: "POCO" }),
  });
  expect(claim.status).toBe(200);
  return (await claim.json()).token;
}

describe("auth", () => {
  test("rejects missing and wrong tokens", async () => {
    expect((await app.request("/v1/sync/pull")).status).toBe(401);
    expect((await app.request("/v1/sync/pull", { headers: { Authorization: "Bearer nope" } })).status).toBe(401);
  });

  test("a pairing code works once", async () => {
    const pair = await (await app.request("/v1/admin/pair", { method: "POST", headers: admin })).json();
    const claim = () =>
      app.request("/v1/pair/claim", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ code: pair.code }) });
    expect((await claim()).status).toBe(200);
    expect((await claim()).status).toBe(403);
  });

  test("an MCP token cannot use device sync", async () => {
    const issued = await (await app.request("/v1/admin/tokens", { method: "POST", headers: admin, body: JSON.stringify({ scope: "mcp" }) })).json();
    expect((await app.request("/v1/sync/pull", { headers: { Authorization: `Bearer ${issued.token}` } })).status).toBe(403);
  });
});

describe("sync", () => {
  test("push then pull returns the change with a cursor", async () => {
    const token = await deviceToken();
    const auth = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
    const push = await app.request("/v1/sync/push", {
      method: "POST",
      headers: auth,
      body: JSON.stringify({ changes: [{ entity: "category", uid: "c1", data: { name: "Groceries" }, updatedAt: 1000 }] }),
    });
    const result = await push.json();
    expect(result.applied).toBe(1);
    const pull = await (await app.request("/v1/sync/pull?since=0", { headers: auth })).json();
    expect(pull.records).toHaveLength(1);
    expect(pull.records[0].data.name).toBe("Groceries");
    const again = await (await app.request(`/v1/sync/pull?since=${pull.cursor}`, { headers: auth })).json();
    expect(again.records).toHaveLength(0);
  });

  test("an older write is stale and does not roll the record back", () => {
    services.records.push([{ entity: "category", uid: "c1", data: { name: "New" }, updatedAt: 2000 }], "device");
    const result = services.records.push([{ entity: "category", uid: "c1", data: { name: "Old" }, updatedAt: 1000 }], "device");
    expect(result.stale).toHaveLength(1);
    expect(services.records.get("category", "c1")!.data.name).toBe("New");
  });

  test("a device push keeps server-owned fields", () => {
    services.records.put("expense", "e1", { occurredAt: 1, amountMinor: 100, accountant: { status: "sent" }, transmittedAt: 5 }, { origin: "server", updatedAt: 10 });
    services.records.push([{ entity: "expense", uid: "e1", data: { occurredAt: 1, amountMinor: 250 }, updatedAt: 20 }], "device");
    const data = services.records.get("expense", "e1")!.data;
    expect(data.amountMinor).toBe(250);
    expect(data.accountant.status).toBe("sent");
    expect(data.transmittedAt).toBe(5);
  });

  test("server bookkeeping does not outrank an offline edit", () => {
    services.records.put("expense", "e1", { occurredAt: 1, amountMinor: 100 }, { origin: "device", updatedAt: 100 });
    services.records.patch("expense", "e1", { bankRef: "x" });
    const result = services.records.push([{ entity: "expense", uid: "e1", data: { occurredAt: 1, amountMinor: 300 }, updatedAt: 150 }], "device");
    expect(result.applied).toBe(1);
    expect(services.records.get("expense", "e1")!.data.amountMinor).toBe(300);
  });

  test("unknown entities are rejected", () => {
    const result = services.records.push([{ entity: "nope" as any, uid: "x", data: {}, updatedAt: 1 }], "device");
    expect(result.rejected).toHaveLength(1);
  });
});

describe("accountant", () => {
  test("past business slips a phone syncs up are not sent by themselves, but can be sent on purpose", async () => {
    services.records.push(
      [{ entity: "expense", uid: "old1", data: { occurredAt: Date.UTC(2026, 8, 17), amountMinor: 6_177, merchant: "Old sub", isBusiness: true, hasReceipt: false }, updatedAt: 1 }],
      "device",
    );
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(0);
    expect(services.jobs.list().filter((j) => j.kind === "accountant.deliver")).toHaveLength(0);

    // A held slip edited later stays held.
    services.records.patch("expense", "old1", { accountant: { status: "held" } } as never);
    services.records.push(
      [{ entity: "expense", uid: "old1", data: { occurredAt: Date.UTC(2026, 8, 17), amountMinor: 6_200, merchant: "Old sub", isBusiness: true, hasReceipt: false }, updatedAt: 2 }],
      "device",
    );
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(0);

    await services.accountant.sendNow("old1");
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(1);
  });

  test("a business slip without a photo goes as a generated record", async () => {
    services.records.put("category", "cat", { name: "Office" }, { origin: "device" });
    services.records.push(
      [{ entity: "expense", uid: "b1", data: { occurredAt: Date.UTC(2026, 10, 3), amountMinor: 12_345, merchant: "Office Depot", categoryUid: "cat", isBusiness: true, hasReceipt: false }, updatedAt: 1 }],
      "device",
    );
    await Bun.sleep(1);
    expect(services.records.get("expense", "b1")!.data.accountant.status).toBe("pending");
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(1);
    expect(deskState.sent[0]!.mime).toBe("image/png");
    expect(deskState.sent[0]!.caption).toContain("Office Depot");
    expect(deskState.sent[0]!.caption).toContain("manual record");
    const after = services.records.get("expense", "b1")!.data;
    expect(after.accountant.status).toBe("sent");
    expect(after.accountant.kind).toBe("generated");
    expect(after.transmittedAt).toBeGreaterThan(0);
  });

  test("a business slip waits for its photo, then sends the photo", async () => {
    services.records.push(
      [{ entity: "expense", uid: "b2", data: { occurredAt: Date.now(), amountMinor: 500, merchant: "Cafe", isBusiness: true, hasReceipt: true }, updatedAt: Date.now() }],
      "device",
    );
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(0);
    await services.receipts.put("b2", "image/jpeg", new Uint8Array([1, 2, 3]));
    services.db.query("UPDATE jobs SET run_after = 0").run();
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(1);
    expect(deskState.sent[0]!.mime).toBe("image/jpeg");
    expect(services.records.get("expense", "b2")!.data.accountant.kind).toBe("photo");
  });

  test("personal slips are never sent; slips the phone already sent are not resent", async () => {
    services.records.push(
      [
        { entity: "expense", uid: "p1", data: { occurredAt: 1, amountMinor: 1, isBusiness: false }, updatedAt: 1 },
        { entity: "expense", uid: "p2", data: { occurredAt: 1, amountMinor: 1, isBusiness: true, transmittedAt: 99 }, updatedAt: 1 },
      ],
      "device",
    );
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(0);
  });

  test("a disconnected desk delays without failing", async () => {
    deskState.desk.ready = false;
    services.records.push([{ entity: "expense", uid: "b3", data: { occurredAt: Date.now(), amountMinor: 1, isBusiness: true }, updatedAt: 1 }], "device");
    await services.jobs.tick();
    const data = services.records.get("expense", "b3")!.data;
    expect(data.accountant.status).toBe("pending");
    expect(data.accountant.error).toContain("not connected");
    deskState.desk.ready = true;
    services.db.query("UPDATE jobs SET run_after = 0").run();
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(1);
  });
});

describe("bank", () => {
  const rows = [
    { provider: "Max", account: "3512", date: "2026-11-01", description: "רד אביב", chargedAmount: -128.5, identifier: "a1", category: "מזון וצריכה" },
    { provider: "Max", account: "3512", date: "2026-11-02", description: "פשוט טעים", chargedAmount: -14, identifier: "a2" },
    { provider: "Max", account: "3512", date: "2026-11-05", description: "Refund", chargedAmount: 20, identifier: "a3" },
  ];

  test("import is idempotent", () => {
    expect(services.bank.import(rows).added).toBe(3);
    expect(services.bank.import(rows)).toEqual({ added: 0, updated: 3, skipped: 0 });
  });

  test("reconcile links a hand-logged slip and promote creates the rest with real dates", () => {
    services.records.put("category", "g", { name: "Groceries" }, { origin: "device" });
    services.records.put("account", "acc", { name: "Max card" }, { origin: "device" });
    services.records.put("payment_method", "pm", { name: "Max", accountUid: "acc" }, { origin: "device" });
    services.records.put("expense", "hand", { occurredAt: zonedMidnight("2026-11-02") + 3600_000, amountMinor: 1400, merchant: "lunch" }, { origin: "device" });
    services.bank.import(rows);
    services.bank.setMapping("Max:3512", { paymentMethodUid: "pm" });
    const rec = services.bank.reconcile();
    expect(rec.matched).toHaveLength(1);
    expect(services.records.get("expense", "hand")!.data.bankRef).toBe("Max:3512:a2");
    const promoted = services.bank.promote(rec.unmatched.map((l) => l.uid));
    expect(promoted.problems).toHaveLength(0);
    const expense = promoted.created.find((c) => c.entity === "expense")!;
    const data = services.records.get("expense", expense.uid)!.data;
    expect(data.merchant).toBe("רד אביב");
    expect(data.amountMinor).toBe(12_850);
    expect(data.categoryUid).toBe("g");
    expect(data.accountUid).toBe("acc");
    expect(new Date(data.occurredAt).toISOString().slice(0, 10)).toBe("2026-11-01");
    expect(promoted.created.find((c) => c.entity === "income")).toBeTruthy();
    // Nothing is created twice.
    expect(services.bank.promote(rec.unmatched.map((l) => l.uid)).created).toHaveLength(0);
  });
});

describe("mcp", () => {
  async function mcp(token: string, method: string, params: unknown = {}) {
    const response = await app.request("/mcp", {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json", Accept: "application/json, text/event-stream" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
    });
    expect(response.status).toBe(200);
    return response.json();
  }

  test("lists tools and creates a business expense that gets delivered", async () => {
    const { token } = await (await app.request("/v1/admin/tokens", { method: "POST", headers: admin, body: JSON.stringify({ scope: "mcp", name: "duet" }) })).json();
    const init = await mcp(token, "initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "t", version: "1" } });
    expect(init.result.serverInfo.name).toBe("spindle");
    const tools = await mcp(token, "tools/list");
    const names = tools.result.tools.map((t: { name: string }) => t.name);
    for (const name of ["create_expense", "update_expense", "list_expenses", "month_summary", "create_event", "update_event", "list_calendars", "set_default_calendar", "reconcile_bank", "send_to_accountant"]) {
      expect(names).toContain(name);
    }
    const created = await mcp(token, "tools/call", {
      name: "create_expense",
      arguments: { date: "2026-12-01", amount: 99.9, merchant: "Printer ink", isBusiness: true },
    });
    expect(created.result.isError).toBeFalsy();
    const uid = JSON.parse(created.result.content[0].text).created.uid;
    await Bun.sleep(1);
    await services.jobs.tick();
    expect(deskState.sent).toHaveLength(1);
    const summary = await mcp(token, "tools/call", { name: "month_summary", arguments: { month: "2026-12" } });
    expect(JSON.parse(summary.result.content[0].text).business.count).toBe(1);
    const updated = await mcp(token, "tools/call", { name: "update_expense", arguments: { uid, amount: 120 } });
    expect(JSON.parse(updated.result.content[0].text).updated.amountMinor).toBe(12_000);
  });
});

describe("google", () => {
  function connectAccount() {
    services.db
      .query("INSERT INTO google_accounts (id, email, refresh_token_enc, access_token, access_expires_at, created_at) VALUES (?, ?, ?, ?, ?, ?)")
      .run("sub1", "me@example.com", seal("refresh"), "access", Date.now() + 3_600_000, Date.now());
  }

  test("maps timed and all-day events both ways", () => {
    const timed = fromGoogle({ id: "e", summary: "Gym", start: { dateTime: "2026-12-18T07:00:00+02:00" }, end: { dateTime: "2026-12-18T08:00:00+02:00" } }, "gcal_x");
    expect(timed.startsAt).toBe(Date.parse("2026-12-18T05:00:00Z"));
    expect(timed.allDay).toBe(false);
    const allDay = fromGoogle({ id: "f", summary: "Trip", start: { date: "2026-12-20" }, end: { date: "2026-12-22" } }, "gcal_x");
    expect(allDay.allDay).toBe(true);
    expect(allDay.endsAt - allDay.startsAt).toBe(2 * 86_400_000);
    const back = toGoogle(allDay);
    expect(back.start).toEqual({ date: "2026-12-20" });
    expect(back.end).toEqual({ date: "2026-12-22" });
  });

  test("syncs calendars and events, then writes a new phone event to the default calendar", async () => {
    connectAccount();
    googleRoutes.push((method, url) => {
      if (url.pathname.endsWith("/users/me/calendarList")) {
        return Response.json({
          items: [
            { id: "primary@x", summary: "Me", primary: true, accessRole: "owner", timeZone: "Asia/Jerusalem" },
            { id: "holidays", summary: "Holidays", accessRole: "reader" },
            { id: "en.jewish#holiday@group.v.calendar.google.com", summary: "Holidays in Israel", accessRole: "reader" },
          ],
        });
      }
      if (method === "GET" && url.pathname.endsWith("/events")) {
        return Response.json({
          items: [{ id: "ev1", etag: '"1"', summary: "Dentist", start: { dateTime: "2026-12-20T09:00:00Z" }, end: { dateTime: "2026-12-20T10:00:00Z" } }],
          nextSyncToken: "tok1",
        });
      }
      if (method === "POST" && url.pathname.endsWith("/events")) {
        return Response.json({ id: "new1", etag: '"9"', htmlLink: "https://cal/new1" });
      }
      if (url.pathname.endsWith("/watch")) return Response.json({ resourceId: "r1", expiration: String(Date.now() + 86_400_000 * 7) });
      return undefined;
    });

    await services.google.syncAccount("sub1");
    const calendars = services.records.list("calendar");
    expect(calendars).toHaveLength(2);
    const primaryUid = calendarUidFor("sub1", "primary@x");
    expect(services.records.get("setting", "default_calendar")!.data.value).toBe(primaryUid);

    await services.jobs.tick();
    const events = services.records.list("calendar_event");
    expect(events.some((e) => e.data.title === "Dentist")).toBe(true);

    // The phone creates an event with no calendar: it goes to the default.
    services.records.push([{ entity: "calendar_event", uid: "phone1", data: { title: "Haircut", startsAt: Date.now(), endsAt: Date.now() + 3_600_000 }, updatedAt: Date.now() }], "device");
    await services.jobs.tick();
    const written = services.records.get("calendar_event", "phone1")!.data;
    expect(written.googleId).toBe("new1");
    expect(written.calendarUid).toBe(primaryUid);
    const insert = googleCalls.find((c) => c.method === "POST" && c.url.includes("/calendars/primary%40x/events") && !c.url.includes("watch"));
    expect(insert?.body.summary).toBe("Haircut");
  });

  test("events saved before any Google account was connected are written once one is", async () => {
    // The phone syncs an event while no account is connected: nothing to do yet, and no failure.
    services.records.push([{ entity: "calendar_event", uid: "early1", data: { title: "Early", startsAt: Date.now(), endsAt: Date.now() + 1_800_000 }, updatedAt: Date.now() }], "device");
    await services.jobs.tick();
    expect(services.records.get("calendar_event", "early1")!.data.googleId).toBeUndefined();
    expect(services.jobs.list().filter((j) => j.status === "failed")).toHaveLength(0);

    connectAccount();
    googleRoutes.push((method, url) => {
      if (url.pathname.endsWith("/users/me/calendarList")) {
        return Response.json({ items: [{ id: "primary@x", summary: "Me", primary: true, accessRole: "owner" }] });
      }
      if (method === "GET" && url.pathname.endsWith("/events")) return Response.json({ items: [], nextSyncToken: "t" });
      if (method === "POST" && url.pathname.endsWith("/events")) return Response.json({ id: "late1", etag: '"1"' });
      if (url.pathname.endsWith("/watch")) return Response.json({ resourceId: "r", expiration: String(Date.now() + 9e8) });
      return undefined;
    });
    await services.google.syncAccount("sub1");
    await services.jobs.tick();
    expect(services.records.get("calendar_event", "early1")!.data.googleId).toBe("late1");
  });

  test("copies of Google events and events of a removed calendar are never written to Google", async () => {
    connectAccount();
    const calUid = calendarUidFor("sub1", "main@x");
    services.db.query("INSERT INTO google_calendars (uid, account_id, calendar_id, channel_expires_at) VALUES (?, 'sub1', 'main@x', ?)").run(calUid, Date.now() + 9e9);
    services.records.put("calendar", calUid, { summary: "Main", accessRole: "owner" }, { origin: "google" });
    services.records.put("setting", "default_calendar", { value: calUid }, { origin: "device" });
    const at = { startsAt: 1_797_000_000_000, endsAt: 1_797_003_600_000 };
    services.records.put("calendar_event", "g_orig", { calendarUid: calUid, title: "Call", ...at, googleId: "orig", origin: "google" }, { origin: "google" });
    const push = (uid: string, data: object) =>
      services.records.push([{ entity: "calendar_event", uid, data, updatedAt: Date.now() }], "device");
    push("evt_copy", { calendarUid: calUid, title: "Call", ...at });
    push("evt_gone", { calendarUid: "gcal_removed", title: "Purim", ...at });
    push("evt_new", { calendarUid: calUid, title: "Call", startsAt: at.startsAt + 1, endsAt: at.endsAt });
    googleRoutes.push((method, url) => (method === "POST" && url.pathname.endsWith("/events") ? Response.json({ id: "made", etag: "1" }) : undefined));
    for (const uid of ["evt_copy", "evt_gone", "evt_new"]) await services.google.writeEvent(uid);

    expect(googleCalls.filter((c) => c.method === "POST")).toHaveLength(1);
    expect(services.records.get("calendar_event", "evt_copy")!.deleted).toBe(true);
    expect(services.records.get("calendar_event", "evt_gone")!.data.googleId).toBeUndefined();
    expect(services.records.get("calendar_event", "evt_new")!.data.googleId).toBe("made");
  });

  test("a cancelled Google event deletes the record", async () => {
    connectAccount();
    const calUid = calendarUidFor("sub1", "c");
    services.db.query("INSERT INTO google_calendars (uid, account_id, calendar_id, sync_token, channel_expires_at) VALUES (?, 'sub1', 'c', 'tok', ?)").run(calUid, Date.now() + 9e9);
    services.records.put("calendar", calUid, { summary: "C" }, { origin: "google" });
    let call = 0;
    googleRoutes.push((method, url) => {
      if (method === "GET" && url.pathname.endsWith("/events")) {
        call++;
        return Response.json(
          call === 1
            ? { items: [{ id: "x", etag: "1", summary: "Thing", start: { dateTime: "2026-12-20T09:00:00Z" }, end: { dateTime: "2026-12-20T10:00:00Z" } }], nextSyncToken: "t2" }
            : { items: [{ id: "x", status: "cancelled" }], nextSyncToken: "t3" },
        );
      }
      return undefined;
    });
    await services.google.syncCalendar(calUid);
    expect(services.records.list("calendar_event")).toHaveLength(1);
    await services.google.syncCalendar(calUid);
    expect(services.records.list("calendar_event")).toHaveLength(0);
  });
});
