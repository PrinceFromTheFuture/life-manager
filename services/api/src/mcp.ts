import { randomBytes } from "node:crypto";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { WebStandardStreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";
import { z } from "zod";
import type { Services } from "./services.ts";
import { zonedMidnight } from "./time.ts";
import { formatAmount } from "./manualRecord.ts";
import { ReceiptStore } from "./receipts.ts";
import {
  SETTING_DEFAULT_CALENDAR,
  type Account,
  type Calendar,
  type CalendarEvent,
  type Category,
  type Expense,
  type Income,
  type PaymentMethod,
  type SyncRecord,
} from "../../../packages/contracts/src/index.ts";

// The MCP face of Spindle: read the books, log and fix slips, run the
// calendars, reconcile against the bank, and hand slips to the accountant.
// Every write goes through the same record store the phone syncs from, so
// whatever an assistant does shows up on the phone on its next sync.

function text(value: unknown) {
  return { content: [{ type: "text" as const, text: typeof value === "string" ? value : JSON.stringify(value, null, 2) }] };
}

function fail(message: string) {
  return { content: [{ type: "text" as const, text: message }], isError: true };
}

/** Accepts "2026-11-03", "2026-11-03T14:30", or an ISO instant. */
export function parseWhen(value: string): number {
  if (/^\d{4}-\d{2}-\d{2}$/.test(value)) return zonedMidnight(value) + 12 * 3_600_000;
  const local = /^(\d{4}-\d{2}-\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?$/.exec(value);
  if (local) {
    return zonedMidnight(local[1]!) + Number(local[2]) * 3_600_000 + Number(local[3]) * 60_000 + Number(local[4] ?? 0) * 1000;
  }
  const parsed = Date.parse(value);
  if (Number.isNaN(parsed)) throw new Error(`cannot read date "${value}"`);
  return parsed;
}

function monthRange(month: string): { from: number; to: number } {
  const [y, m] = month.split("-").map(Number) as [number, number];
  const next = m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, "0")}-01`;
  return { from: zonedMidnight(`${month}-01`), to: zonedMidnight(next) };
}

function newUid(prefix: string): string {
  return `${prefix}_${randomBytes(10).toString("hex")}`;
}

export function buildMcpServer(services: Services): McpServer {
  const { records, google, bank, accountant, receipts } = services;
  const server = new McpServer({ name: "spindle", version: "1.0.0" });

  const names = () => {
    const map = (entity: "category" | "payment_method" | "account") =>
      new Map(records.list<{ name: string }>(entity).map((r) => [r.uid, r.data.name]));
    return { category: map("category"), method: map("payment_method"), account: map("account") };
  };

  const describeExpense = (r: SyncRecord<Expense>, n = names()) => ({
    uid: r.uid,
    date: new Date(r.data.occurredAt).toISOString(),
    amount: formatAmount(r.data.amountMinor, r.data.currency ?? "ILS"),
    amountMinor: r.data.amountMinor,
    merchant: r.data.merchant ?? null,
    description: r.data.description ?? null,
    category: r.data.categoryUid ? (n.category.get(r.data.categoryUid) ?? r.data.categoryUid) : null,
    paidWith: r.data.paymentMethodUid ? (n.method.get(r.data.paymentMethodUid) ?? r.data.paymentMethodUid) : null,
    isBusiness: r.data.isBusiness ?? false,
    hasReceipt: r.data.hasReceipt ?? false,
    accountant: r.data.accountant?.status ?? (r.data.transmittedAt ? "sent" : r.data.isBusiness ? "pending" : "not_needed"),
    bankRef: r.data.bankRef ?? null,
  });

  const findByName = <T extends { name?: string; summary?: string }>(
    entity: "category" | "payment_method" | "account" | "calendar",
    ref: string | undefined | null,
  ): string | null => {
    if (!ref) return null;
    const all = records.list<T>(entity);
    const exact = all.find((r) => r.uid === ref);
    if (exact) return exact.uid;
    const needle = ref.trim().toLowerCase();
    const byName = all.filter((r) => (r.data.name ?? r.data.summary ?? "").toLowerCase() === needle);
    if (byName.length === 1) return byName[0]!.uid;
    const partial = all.filter((r) => (r.data.name ?? r.data.summary ?? "").toLowerCase().includes(needle));
    if (partial.length === 1) return partial[0]!.uid;
    throw new Error(`no single ${entity} matches "${ref}" (${partial.length} candidates)`);
  };

  // ------------------------------------------------------------------ read

  server.registerTool(
    "list_lookups",
    {
      title: "List categories, accounts and payment methods",
      description: "Everything an expense can point at. Use the names or uids from here when creating or editing slips.",
      annotations: { readOnlyHint: true },
    },
    async () => {
      const accounts = records.list<Account>("account").map((r) => ({ uid: r.uid, name: r.data.name, kind: r.data.kind, archived: Boolean(r.data.archivedAt) }));
      const methods = records.list<PaymentMethod>("payment_method").map((r) => ({
        uid: r.uid,
        name: r.data.name,
        account: accounts.find((a) => a.uid === r.data.accountUid)?.name ?? r.data.accountUid,
        settlement: r.data.settlement,
        last4: r.data.last4 ?? null,
      }));
      const categories = records.list<Category>("category").map((r) => ({ uid: r.uid, name: r.data.name }));
      return text({ categories, accounts, paymentMethods: methods, bankMapping: bank.mapping() });
    },
  );

  server.registerTool(
    "list_expenses",
    {
      title: "List expenses",
      description: "Slips in a date range (or a month), optionally filtered. Newest first.",
      inputSchema: {
        month: z.string().regex(/^\d{4}-\d{2}$/).optional().describe("YYYY-MM"),
        from: z.string().optional().describe("Start date, YYYY-MM-DD"),
        to: z.string().optional().describe("End date (exclusive), YYYY-MM-DD"),
        search: z.string().optional().describe("Matches merchant or description"),
        category: z.string().optional(),
        paidWith: z.string().optional().describe("Payment method name or uid"),
        businessOnly: z.boolean().optional(),
        limit: z.number().int().min(1).max(1000).optional(),
      },
      annotations: { readOnlyHint: true },
    },
    async (args) => {
      try {
        const range = args.month ? monthRange(args.month) : { from: args.from ? parseWhen(args.from) - 12 * 3_600_000 : 0, to: args.to ? parseWhen(args.to) - 12 * 3_600_000 : Number.MAX_SAFE_INTEGER };
        const categoryUid = findByName<Category>("category", args.category);
        const methodUid = findByName<PaymentMethod>("payment_method", args.paidWith);
        const needle = args.search?.toLowerCase();
        const n = names();
        const rows = records
          .list<Expense>("expense")
          .filter((r) => r.data.occurredAt >= range.from && r.data.occurredAt < range.to)
          .filter((r) => !categoryUid || r.data.categoryUid === categoryUid)
          .filter((r) => !methodUid || r.data.paymentMethodUid === methodUid)
          .filter((r) => !args.businessOnly || r.data.isBusiness)
          .filter((r) => !needle || `${r.data.merchant ?? ""} ${r.data.description ?? ""}`.toLowerCase().includes(needle))
          .sort((a, b) => b.data.occurredAt - a.data.occurredAt);
        const total = rows.reduce((sum, r) => sum + r.data.amountMinor, 0);
        return text({
          count: rows.length,
          total: formatAmount(total),
          expenses: rows.slice(0, args.limit ?? 200).map((r) => describeExpense(r, n)),
        });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "month_summary",
    {
      title: "Month summary",
      description: "Totals for a month: spent by category and by payment method, income, business spend and what is still waiting for the accountant.",
      inputSchema: { month: z.string().regex(/^\d{4}-\d{2}$/).describe("YYYY-MM") },
      annotations: { readOnlyHint: true },
    },
    async ({ month }) => {
      const { from, to } = monthRange(month);
      const n = names();
      const expenses = records.list<Expense>("expense").filter((r) => r.data.occurredAt >= from && r.data.occurredAt < to);
      const incomes = records.list<Income>("income").filter((r) => r.data.occurredAt >= from && r.data.occurredAt < to);
      const group = (key: (e: Expense) => string) => {
        const out: Record<string, number> = {};
        for (const r of expenses) out[key(r.data)] = (out[key(r.data)] ?? 0) + r.data.amountMinor;
        return Object.fromEntries(Object.entries(out).sort((a, b) => b[1] - a[1]).map(([k, v]) => [k, formatAmount(v)]));
      };
      const sum = (list: { data: { amountMinor: number } }[]) => list.reduce((s, r) => s + r.data.amountMinor, 0);
      const business = expenses.filter((r) => r.data.isBusiness);
      return text({
        month,
        spent: formatAmount(sum(expenses)),
        slips: expenses.length,
        income: formatAmount(sum(incomes)),
        byCategory: group((e) => (e.categoryUid ? (n.category.get(e.categoryUid) ?? "?") : "Uncategorised")),
        byPaymentMethod: group((e) => (e.paymentMethodUid ? (n.method.get(e.paymentMethodUid) ?? "?") : "Unknown")),
        business: {
          total: formatAmount(sum(business)),
          count: business.length,
          notYetSent: business.filter((r) => r.data.accountant?.status !== "sent" && !r.data.transmittedAt).map((r) => describeExpense(r, n)),
        },
      });
    },
  );

  // ----------------------------------------------------------------- write

  server.registerTool(
    "create_expense",
    {
      title: "Create an expense",
      description:
        "Logs a slip. Business slips are sent to the accountant automatically: with the attached receipt if given, otherwise as a generated manual-entry record.",
      inputSchema: {
        date: z.string().describe("YYYY-MM-DD or YYYY-MM-DDTHH:MM (Israel time)"),
        amount: z.number().positive().describe("In shekels, e.g. 128.50"),
        merchant: z.string(),
        description: z.string().optional(),
        category: z.string().optional().describe("Category name or uid"),
        paidWith: z.string().optional().describe("Payment method name or uid"),
        isBusiness: z.boolean().optional(),
        receiptBase64: z.string().optional().describe("Receipt image or PDF, base64"),
        receiptMime: z.enum(["image/jpeg", "image/png", "image/webp", "application/pdf"]).optional(),
      },
    },
    async (args) => {
      try {
        const uid = newUid("mcp");
        const paymentMethodUid = findByName<PaymentMethod>("payment_method", args.paidWith);
        const data: Expense = {
          occurredAt: parseWhen(args.date),
          amountMinor: Math.round(args.amount * 100),
          currency: "ILS",
          merchant: args.merchant,
          description: args.description ?? null,
          categoryUid: findByName<Category>("category", args.category),
          paymentMethodUid,
          accountUid: paymentMethodUid ? (records.get<PaymentMethod>("payment_method", paymentMethodUid)?.data.accountUid ?? null) : null,
          isBusiness: args.isBusiness ?? false,
          source: "mcp",
          hasReceipt: Boolean(args.receiptBase64),
          receiptMime: args.receiptBase64 ? (args.receiptMime ?? "image/jpeg") : null,
        };
        if (args.receiptBase64) {
          const mime = args.receiptMime ?? "image/jpeg";
          if (!ReceiptStore.accepts(mime)) return fail(`unsupported receipt type ${mime}`);
          await receipts.put(uid, mime, Buffer.from(args.receiptBase64, "base64"));
        }
        const { record } = records.put("expense", uid, data, { origin: "mcp", updatedAt: Date.now() });
        return text({ created: describeExpense(record as SyncRecord<Expense>) });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "update_expense",
    {
      title: "Update an expense",
      description: "Changes the fields given and leaves the rest. Turning isBusiness on sends the slip to the accountant.",
      inputSchema: {
        uid: z.string(),
        date: z.string().optional(),
        amount: z.number().positive().optional(),
        merchant: z.string().optional(),
        description: z.string().nullable().optional(),
        category: z.string().nullable().optional(),
        paidWith: z.string().nullable().optional(),
        isBusiness: z.boolean().optional(),
        receiptBase64: z.string().optional(),
        receiptMime: z.enum(["image/jpeg", "image/png", "image/webp", "application/pdf"]).optional(),
      },
    },
    async (args) => {
      try {
        const current = records.get<Expense>("expense", args.uid);
        if (!current || current.deleted) return fail(`no expense ${args.uid}`);
        const next: Expense = { ...current.data };
        if (args.date !== undefined) next.occurredAt = parseWhen(args.date);
        if (args.amount !== undefined) next.amountMinor = Math.round(args.amount * 100);
        if (args.merchant !== undefined) next.merchant = args.merchant;
        if (args.description !== undefined) next.description = args.description;
        if (args.category !== undefined) next.categoryUid = findByName<Category>("category", args.category);
        if (args.paidWith !== undefined) {
          next.paymentMethodUid = findByName<PaymentMethod>("payment_method", args.paidWith);
          next.accountUid = next.paymentMethodUid ? (records.get<PaymentMethod>("payment_method", next.paymentMethodUid)?.data.accountUid ?? null) : null;
        }
        if (args.isBusiness !== undefined) next.isBusiness = args.isBusiness;
        if (args.receiptBase64) {
          const mime = args.receiptMime ?? "image/jpeg";
          await receipts.put(args.uid, mime, Buffer.from(args.receiptBase64, "base64"));
          next.hasReceipt = true;
          next.receiptMime = mime;
        }
        const { record, stale } = records.put("expense", args.uid, next, {
          origin: "mcp",
          updatedAt: Math.max(Date.now(), current.updatedAt + 1),
        });
        if (stale) return fail("the expense changed meanwhile; read it again and retry");
        return text({ updated: describeExpense(record as SyncRecord<Expense>) });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "delete_expense",
    {
      title: "Delete an expense",
      description: "Removes a slip everywhere, phone included. Its ledger line is reversed, not erased.",
      inputSchema: { uid: z.string() },
      annotations: { destructiveHint: true },
    },
    async ({ uid }) => {
      const current = records.get<Expense>("expense", uid);
      if (!current || current.deleted) return fail(`no expense ${uid}`);
      records.put("expense", uid, null, { deleted: true, origin: "mcp", updatedAt: Math.max(Date.now(), current.updatedAt + 1) });
      return text({ deleted: uid });
    },
  );

  server.registerTool(
    "create_income",
    {
      title: "Record income",
      inputSchema: {
        date: z.string(),
        amount: z.number().positive(),
        source: z.string().describe("Who paid"),
        account: z.string().optional().describe("Account name or uid it arrived in"),
        note: z.string().optional(),
      },
    },
    async (args) => {
      try {
        const uid = newUid("mcp");
        const data: Income = {
          occurredAt: parseWhen(args.date),
          amountMinor: Math.round(args.amount * 100),
          sourceName: args.source,
          accountUid: findByName<Account>("account", args.account),
          note: args.note ?? null,
        };
        records.put("income", uid, data, { origin: "mcp", updatedAt: Date.now() });
        return text({ created: { uid, ...data } });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  // ------------------------------------------------------------ accountant

  server.registerTool(
    "send_to_accountant",
    {
      title: "Send slips to the accountant",
      description: "Queues the given expenses for WhatsApp delivery to the accountant now, even if not marked business. Use accountant_status to follow them.",
      inputSchema: { uids: z.array(z.string()).min(1).max(100) },
    },
    async ({ uids }) => {
      const queued: string[] = [];
      const errors: string[] = [];
      for (const uid of uids) {
        try {
          accountant.sendNow(uid);
          queued.push(uid);
        } catch (error) {
          errors.push(`${uid}: ${(error as Error).message}`);
        }
      }
      return text({ queued, errors });
    },
  );

  server.registerTool(
    "accountant_status",
    {
      title: "Accountant delivery status",
      description: "Whether the WhatsApp desk is connected, and every business slip that has not reached the accountant yet.",
      annotations: { readOnlyHint: true },
    },
    async () => {
      const desk = await services.desk.status().catch((error: Error) => ({ ready: false, error: error.message }));
      const n = names();
      const waiting = records
        .list<Expense>("expense")
        .filter((r) => (r.data.isBusiness || r.data.accountant?.status === "pending") && r.data.accountant?.status !== "sent" && !r.data.transmittedAt)
        .map((r) => ({ ...describeExpense(r, n), error: r.data.accountant?.error ?? null }));
      return text({ desk, waiting });
    },
  );

  // -------------------------------------------------------------- calendar

  server.registerTool(
    "list_calendars",
    {
      title: "List calendars",
      description: "Every calendar from every connected Google account, and which one new events go to by default.",
      annotations: { readOnlyHint: true },
    },
    async () => {
      const defaultUid = google.defaultCalendar();
      return text({
        accounts: google.accounts(),
        defaultCalendar: defaultUid,
        calendars: records.list<Calendar>("calendar").map((r) => ({
          uid: r.uid,
          name: r.data.summary,
          account: r.data.accountEmail,
          access: r.data.accessRole,
          primary: r.data.primary ?? false,
          isDefault: r.uid === defaultUid,
        })),
      });
    },
  );

  server.registerTool(
    "set_default_calendar",
    {
      title: "Set the default calendar",
      description: "Where events created in Spindle (or here) go when no calendar is named.",
      inputSchema: { calendar: z.string().describe("Calendar uid or name") },
    },
    async ({ calendar }) => {
      try {
        const uid = findByName<Calendar>("calendar", calendar)!;
        const cal = records.get<Calendar>("calendar", uid)!;
        if (cal.data.accessRole !== "owner" && cal.data.accessRole !== "writer") return fail(`${cal.data.summary} is read-only`);
        records.put("setting", SETTING_DEFAULT_CALENDAR, { value: uid }, { origin: "mcp", updatedAt: Date.now() });
        return text({ defaultCalendar: uid, name: cal.data.summary, account: cal.data.accountEmail });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  const describeEvent = (r: SyncRecord<CalendarEvent>, cals: Map<string, string>) => ({
    uid: r.uid,
    title: r.data.title,
    start: new Date(r.data.startsAt).toISOString(),
    end: new Date(r.data.endsAt).toISOString(),
    allDay: r.data.allDay ?? false,
    calendar: r.data.calendarUid ? (cals.get(r.data.calendarUid) ?? r.data.calendarUid) : "(default)",
    location: r.data.location ?? null,
    note: r.data.note ?? null,
    recurrence: r.data.recurrence ?? null,
    synced: Boolean(r.data.googleId),
  });

  server.registerTool(
    "list_events",
    {
      title: "List events",
      description: "Events between two dates across all calendars, or one calendar.",
      inputSchema: {
        from: z.string().describe("YYYY-MM-DD"),
        to: z.string().describe("YYYY-MM-DD (exclusive)"),
        calendar: z.string().optional(),
        search: z.string().optional(),
      },
      annotations: { readOnlyHint: true },
    },
    async (args) => {
      try {
        const from = zonedMidnight(args.from);
        const to = zonedMidnight(args.to);
        const calUid = findByName<Calendar>("calendar", args.calendar);
        const cals = new Map(records.list<Calendar>("calendar").map((r) => [r.uid, `${r.data.summary} (${r.data.accountEmail})`]));
        const needle = args.search?.toLowerCase();
        const events = records
          .list<CalendarEvent>("calendar_event")
          .filter((r) => r.data.endsAt > from && r.data.startsAt < to)
          .filter((r) => !calUid || r.data.calendarUid === calUid)
          .filter((r) => !needle || `${r.data.title} ${r.data.note ?? ""} ${r.data.location ?? ""}`.toLowerCase().includes(needle))
          .sort((a, b) => a.data.startsAt - b.data.startsAt)
          .map((r) => describeEvent(r, cals));
        return text({ count: events.length, events });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "create_event",
    {
      title: "Create a calendar event",
      description: "Adds an event to a Google calendar (the default one unless named). It appears on the phone and in Google.",
      inputSchema: {
        title: z.string(),
        start: z.string().describe("YYYY-MM-DDTHH:MM (Israel time), or YYYY-MM-DD for all-day"),
        end: z.string().optional().describe("Same format; defaults to one hour later (or one day for all-day)"),
        calendar: z.string().optional(),
        location: z.string().optional(),
        note: z.string().optional(),
        recurrence: z.array(z.string()).optional().describe('RRULE lines, e.g. ["RRULE:FREQ=WEEKLY;BYDAY=MO"]'),
        reminders: z.array(z.number().int().min(0)).max(5).optional().describe("Minutes before"),
      },
    },
    async (args) => {
      try {
        const allDay = /^\d{4}-\d{2}-\d{2}$/.test(args.start);
        const startsAt = allDay ? zonedMidnight(args.start) : parseWhen(args.start);
        const endsAt = args.end
          ? allDay
            ? zonedMidnight(args.end)
            : parseWhen(args.end)
          : startsAt + (allDay ? 86_400_000 : 3_600_000);
        const uid = newUid("evt");
        const data: CalendarEvent = {
          calendarUid: findByName<Calendar>("calendar", args.calendar) ?? google.defaultCalendar(),
          title: args.title,
          note: args.note ?? null,
          location: args.location ?? null,
          startsAt,
          endsAt: Math.max(endsAt, startsAt),
          allDay,
          recurrence: args.recurrence ?? null,
          reminders: args.reminders ?? null,
        };
        records.put("calendar_event", uid, data, { origin: "mcp", updatedAt: Date.now() });
        return text({ created: uid, note: "Written to Google in the background; list_events shows synced=true once done." });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "update_event",
    {
      title: "Update a calendar event",
      description: "Changes the fields given. Naming another calendar moves the event there.",
      inputSchema: {
        uid: z.string(),
        title: z.string().optional(),
        start: z.string().optional(),
        end: z.string().optional(),
        calendar: z.string().optional(),
        location: z.string().nullable().optional(),
        note: z.string().nullable().optional(),
        reminders: z.array(z.number().int().min(0)).max(5).nullable().optional(),
      },
    },
    async (args) => {
      try {
        const current = records.get<CalendarEvent>("calendar_event", args.uid);
        if (!current || current.deleted) return fail(`no event ${args.uid}`);
        const next: CalendarEvent = { ...current.data };
        const duration = next.endsAt - next.startsAt;
        if (args.title !== undefined) next.title = args.title;
        if (args.start !== undefined) {
          next.allDay = /^\d{4}-\d{2}-\d{2}$/.test(args.start);
          next.startsAt = next.allDay ? zonedMidnight(args.start) : parseWhen(args.start);
          next.endsAt = next.startsAt + duration;
        }
        if (args.end !== undefined) next.endsAt = next.allDay ? zonedMidnight(args.end) : parseWhen(args.end);
        if (args.calendar !== undefined) next.calendarUid = findByName<Calendar>("calendar", args.calendar);
        if (args.location !== undefined) next.location = args.location;
        if (args.note !== undefined) next.note = args.note;
        if (args.reminders !== undefined) next.reminders = args.reminders;
        records.put("calendar_event", args.uid, next, { origin: "mcp", updatedAt: Math.max(Date.now(), current.updatedAt + 1) });
        return text({ updated: args.uid });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "delete_event",
    {
      title: "Delete a calendar event",
      inputSchema: { uid: z.string() },
      annotations: { destructiveHint: true },
    },
    async ({ uid }) => {
      const current = records.get<CalendarEvent>("calendar_event", uid);
      if (!current || current.deleted) return fail(`no event ${uid}`);
      records.put("calendar_event", uid, null, { deleted: true, origin: "mcp", updatedAt: Math.max(Date.now(), current.updatedAt + 1) });
      return text({ deleted: uid });
    },
  );

  // ------------------------------------------------------------------ bank

  server.registerTool(
    "reconcile_bank",
    {
      title: "Reconcile against bank and card exports",
      description:
        "Matches imported card/bank lines (from the scrapers) to logged slips by amount and date, and lists what has no slip yet.",
      inputSchema: {
        month: z.string().regex(/^\d{4}-\d{2}$/).optional(),
        toleranceDays: z.number().int().min(0).max(10).optional(),
      },
    },
    async ({ month, toleranceDays }) => {
      const range = month ? monthRange(month) : {};
      const result = bank.reconcile({ ...range, toleranceDays });
      return text({
        matched: result.matched.length,
        unmatched: result.unmatched.map((l) => ({
          uid: l.uid,
          date: new Date(l.occurredAt).toISOString().slice(0, 10),
          provider: `${l.provider} ${l.account}`,
          description: l.description,
          amount: formatAmount(l.amountMinor, l.currency),
          direction: l.direction,
        })),
      });
    },
  );

  server.registerTool(
    "map_bank_account",
    {
      title: "Map a card or bank to Spindle",
      description:
        'Says which Spindle payment method (for cards) or account (for Bit) a scraper source is. Keys look like "Max:3512", "Isracard:1609", "Bit", "Bit:bank".',
      inputSchema: {
        key: z.string(),
        paymentMethod: z.string().optional(),
        account: z.string().optional(),
      },
    },
    async ({ key, paymentMethod, account }) => {
      try {
        const target = {
          paymentMethodUid: findByName<PaymentMethod>("payment_method", paymentMethod) ?? undefined,
          accountUid: findByName<Account>("account", account) ?? undefined,
        };
        return text({ mapping: bank.setMapping(key, target) });
      } catch (error) {
        return fail((error as Error).message);
      }
    },
  );

  server.registerTool(
    "import_bank_lines",
    {
      title: "Turn bank lines into slips",
      description:
        "Creates expenses (charges), income (refunds, Bit money in) or transfers (Bit to bank) from unmatched bank lines, with their real dates. Run reconcile_bank first so nothing is logged twice.",
      inputSchema: {
        uids: z.array(z.string()).min(1).max(500),
        isBusiness: z.boolean().optional(),
      },
    },
    async ({ uids, isBusiness }) => text(bank.promote(uids, { isBusiness })),
  );

  server.registerTool(
    "ignore_bank_line",
    {
      title: "Ignore a bank line",
      description: "Marks a line as not needing a slip (e.g. a card payment that is already a statement settlement).",
      inputSchema: { uid: z.string(), ignored: z.boolean().optional() },
    },
    async ({ uid, ignored }) => (bank.ignore(uid, ignored ?? true) ? text({ uid, ignored: ignored ?? true }) : fail(`no bank line ${uid}`)),
  );

  return server;
}

/** One stateless MCP exchange per HTTP request. */
export async function handleMcp(services: Services, request: Request): Promise<Response> {
  const server = buildMcpServer(services);
  const transport = new WebStandardStreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
  await server.connect(transport);
  try {
    return await transport.handleRequest(request);
  } finally {
    void server.close();
  }
}
