import { createHash } from "node:crypto";
import type { Db } from "./db.ts";
import type { RecordStore } from "./records.ts";
import { zonedMidnight } from "./time.ts";
import {
  SETTING_BANK_MAPPING,
  type Expense,
  type Income,
  type PaymentMethod,
  type Transfer,
} from "../../../packages/contracts/src/index.ts";

// Bank and card lines from the scrapers on the owner's Mac. They are staged
// here, compared against the slips already logged, and only become slips when
// asked to (by the owner, or by an assistant over MCP). Bank passwords never
// reach this server: the Mac scrapes, this only receives the result.

export type BankRow = {
  provider: string;
  account: string;
  date: string; // YYYY-MM-DD
  processedDate?: string | null;
  description: string;
  memo?: string | null;
  chargedAmount: number; // signed, major units: -128.5 is a charge
  chargedCurrency?: string | null;
  originalAmount?: number | null;
  originalCurrency?: string | null;
  installment?: string | null;
  status?: string | null;
  category?: string | null;
  identifier?: string | null;
  // Bit only: what kind of movement this was.
  direction?: "in" | "out" | "transfer" | null;
};

export type BankLine = {
  uid: string;
  provider: string;
  account: string;
  occurredAt: number;
  description: string;
  memo: string | null;
  amountMinor: number;
  currency: string;
  installment: string | null;
  status: string | null;
  category: string | null;
  direction: string | null;
  expenseUid: string | null;
  ignored: boolean;
};

type Row = {
  uid: string;
  provider: string;
  account: string;
  occurred_at: number;
  description: string;
  memo: string | null;
  amount_minor: number;
  currency: string;
  installment: string | null;
  status: string | null;
  raw: string;
  expense_uid: string | null;
  ignored: number;
};

// Max's own category names, mapped to Spindle's default chips.
const CATEGORY_HINTS: [RegExp, string][] = [
  [/מזון|סופר|צריכה/, "Groceries"],
  [/מסעדות|קפה|ברים/, "Eating out"],
  [/תחבורה|רכב|חניה|מוניות/, "Transport"],
  [/דלק|אנרגיה/, "Fuel"],
  [/פארם|בריאות|רפואה/, "Pharmacy"],
  [/ריהוט|בית|עיצוב/, "Home"],
  [/חשמל|מים|גז|תקשורת|סלולר|אינטרנט/, "Utilities"],
  [/אופנה|ביגוד|הנעלה/, "Clothing"],
  [/פנאי|בילוי|תרבות|ספורט/, "Entertainment"],
];

export function toMinor(major: number): number {
  return Math.round(major * 100);
}

function lineUid(row: BankRow, index: number): string {
  const id =
    row.identifier && row.identifier.trim().length > 0
      ? row.identifier.trim()
      : createHash("sha1")
          .update([row.date, row.description, row.chargedAmount, row.memo ?? "", index].join("|"))
          .digest("hex")
          .slice(0, 16);
  return `${row.provider}:${row.account}:${id}`;
}

function toLine(row: Row): BankLine {
  const raw = JSON.parse(row.raw) as BankRow;
  return {
    uid: row.uid,
    provider: row.provider,
    account: row.account,
    occurredAt: row.occurred_at,
    description: row.description,
    memo: row.memo,
    amountMinor: row.amount_minor,
    currency: row.currency,
    installment: row.installment,
    status: row.status,
    category: raw.category ?? null,
    direction: raw.direction ?? null,
    expenseUid: row.expense_uid,
    ignored: row.ignored === 1,
  };
}

export type BankMapping = Record<string, { paymentMethodUid?: string; accountUid?: string }>;

export class Bank {
  constructor(
    private readonly db: Db,
    private readonly records: RecordStore,
  ) {}

  import(rows: BankRow[]): { added: number; updated: number; skipped: number } {
    let added = 0;
    let updated = 0;
    let skipped = 0;
    const now = Date.now();
    this.db.transaction(() => {
      rows.forEach((row, index) => {
        if (!row.provider || !row.date || !Number.isFinite(row.chargedAmount)) {
          skipped++;
          return;
        }
        const uid = lineUid(row, index);
        // Noon, Israel time: a date with no time stays on its own day in every zone.
        const occurredAt = zonedMidnight(row.date) + 12 * 3_600_000;
        const existing = this.db.query<{ uid: string }, [string]>("SELECT uid FROM bank_transactions WHERE uid = ?").get(uid);
        if (existing) {
          this.db
            .query("UPDATE bank_transactions SET status = ?, processed_at = ?, raw = ? WHERE uid = ?")
            .run(row.status ?? null, row.processedDate ? zonedMidnight(row.processedDate) : null, JSON.stringify(row), uid);
          updated++;
          return;
        }
        this.db
          .query(
            `INSERT INTO bank_transactions
               (uid, provider, account, occurred_at, processed_at, description, memo, amount_minor, currency,
                original_amount_minor, original_currency, installment, status, raw, imported_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          )
          .run(
            uid,
            row.provider,
            row.account ?? "",
            occurredAt,
            row.processedDate ? zonedMidnight(row.processedDate) : null,
            row.description,
            row.memo ?? null,
            toMinor(row.chargedAmount),
            row.chargedCurrency ?? "ILS",
            row.originalAmount != null ? toMinor(row.originalAmount) : null,
            row.originalCurrency ?? null,
            row.installment ?? null,
            row.status ?? null,
            JSON.stringify(row),
            now,
          );
        added++;
      });
    })();
    return { added, updated, skipped };
  }

  lines(opts: { from?: number; to?: number; unmatchedOnly?: boolean; provider?: string; limit?: number } = {}): BankLine[] {
    const where: string[] = [];
    const args: (string | number)[] = [];
    if (opts.from != null) (where.push("occurred_at >= ?"), args.push(opts.from));
    if (opts.to != null) (where.push("occurred_at < ?"), args.push(opts.to));
    if (opts.unmatchedOnly) where.push("expense_uid IS NULL AND ignored = 0");
    if (opts.provider) (where.push("provider = ?"), args.push(opts.provider));
    args.push(opts.limit ?? 1000);
    return this.db
      .query<Row, (string | number)[]>(
        `SELECT * FROM bank_transactions ${where.length ? `WHERE ${where.join(" AND ")}` : ""} ORDER BY occurred_at, uid LIMIT ?`,
      )
      .all(...args)
      .map(toLine);
  }

  ignore(uid: string, ignored = true): boolean {
    return this.db.query("UPDATE bank_transactions SET ignored = ? WHERE uid = ?").run(ignored ? 1 : 0, uid).changes > 0;
  }

  mapping(): BankMapping {
    const record = this.records.get<{ value: BankMapping }>("setting", SETTING_BANK_MAPPING);
    return record && !record.deleted ? (record.data.value ?? {}) : {};
  }

  setMapping(key: string, target: { paymentMethodUid?: string; accountUid?: string }): BankMapping {
    const next = { ...this.mapping(), [key]: target };
    this.records.put("setting", SETTING_BANK_MAPPING, { value: next }, { origin: "server", force: true });
    return next;
  }

  private mappingFor(line: BankLine): { paymentMethodUid?: string; accountUid?: string } | null {
    const map = this.mapping();
    return map[`${line.provider}:${line.account}`] ?? map[line.provider] ?? null;
  }

  /**
   * Links bank lines to slips already logged by hand: same amount, within a
   * few days, and (when the card is mapped) charged to that card.
   */
  reconcile(opts: { from?: number; to?: number; toleranceDays?: number } = {}) {
    const tolerance = (opts.toleranceDays ?? 3) * 86_400_000;
    const expenses = this.records.list<Expense>("expense");
    const taken = new Set(
      this.db
        .query<{ expense_uid: string }, []>("SELECT expense_uid FROM bank_transactions WHERE expense_uid IS NOT NULL")
        .all()
        .map((r) => r.expense_uid),
    );
    const matched: { line: string; expense: string }[] = [];
    const unmatched: BankLine[] = [];
    for (const line of this.lines({ ...opts, unmatchedOnly: true, limit: 5000 })) {
      if (line.amountMinor >= 0 || line.direction === "in" || line.direction === "transfer") {
        unmatched.push(line);
        continue;
      }
      const mapped = this.mappingFor(line);
      const candidates = expenses
        .filter((e) => !taken.has(e.uid) && !e.data.bankRef)
        .filter((e) => e.data.amountMinor === -line.amountMinor)
        .filter((e) => Math.abs(e.data.occurredAt - line.occurredAt) <= tolerance)
        .filter((e) => !mapped?.paymentMethodUid || !e.data.paymentMethodUid || e.data.paymentMethodUid === mapped.paymentMethodUid)
        .sort((a, b) => Math.abs(a.data.occurredAt - line.occurredAt) - Math.abs(b.data.occurredAt - line.occurredAt));
      const best = candidates[0];
      if (!best) {
        unmatched.push(line);
        continue;
      }
      taken.add(best.uid);
      this.db.query("UPDATE bank_transactions SET expense_uid = ? WHERE uid = ?").run(best.uid, line.uid);
      this.records.patch<Expense>("expense", best.uid, { bankRef: line.uid });
      matched.push({ line: line.uid, expense: best.uid });
    }
    return { matched, unmatched };
  }

  private categoryUidFor(line: BankLine): string | null {
    if (!line.category) return null;
    const hint = CATEGORY_HINTS.find(([pattern]) => pattern.test(line.category!))?.[1];
    if (!hint) return null;
    const category = this.records.list<{ name: string }>("category").find((c) => c.data.name === hint);
    return category?.uid ?? null;
  }

  /**
   * Turns unmatched lines into records: charges become expenses, card refunds
   * and Bit money-in become income, Bit-to-bank becomes a transfer.
   */
  promote(uids: string[], opts: { isBusiness?: boolean } = {}) {
    const created: { line: string; entity: string; uid: string }[] = [];
    const problems: { line: string; error: string }[] = [];
    for (const uid of uids) {
      const row = this.db.query<Row, [string]>("SELECT * FROM bank_transactions WHERE uid = ?").get(uid);
      if (!row) {
        problems.push({ line: uid, error: "no such bank line" });
        continue;
      }
      const line = toLine(row);
      if (line.expenseUid) {
        problems.push({ line: uid, error: `already linked to ${line.expenseUid}` });
        continue;
      }
      const mapped = this.mappingFor(line);
      const recordUid = `imp_${createHash("sha1").update(uid).digest("hex").slice(0, 20)}`;
      const updatedAt = Date.now();

      if (line.direction === "transfer") {
        const bankAccount = this.mapping()["Bit:bank"]?.accountUid;
        if (!mapped?.accountUid || !bankAccount) {
          problems.push({ line: uid, error: "map 'Bit' and 'Bit:bank' to accounts first" });
          continue;
        }
        const data: Transfer = {
          occurredAt: line.occurredAt,
          amountMinor: Math.abs(line.amountMinor),
          fromAccountUid: mapped.accountUid,
          toAccountUid: bankAccount,
          note: line.description,
          bankRef: uid,
        };
        this.records.put("transfer", recordUid, data, { origin: "import", updatedAt });
        created.push({ line: uid, entity: "transfer", uid: recordUid });
      } else if (line.amountMinor > 0 || line.direction === "in") {
        const accountUid = mapped?.accountUid ?? this.accountOf(mapped?.paymentMethodUid);
        const data: Income = {
          occurredAt: line.occurredAt,
          amountMinor: Math.abs(line.amountMinor),
          sourceName: line.direction === "in" ? line.description : `Refund · ${line.description}`,
          accountUid: accountUid ?? null,
          note: line.memo,
          bankRef: uid,
        };
        this.records.put("income", recordUid, data, { origin: "import", updatedAt });
        created.push({ line: uid, entity: "income", uid: recordUid });
      } else {
        if (!mapped?.paymentMethodUid && !mapped?.accountUid) {
          problems.push({ line: uid, error: `map ${line.provider}:${line.account} to a payment method first` });
          continue;
        }
        const data: Expense = {
          occurredAt: line.occurredAt,
          amountMinor: Math.abs(line.amountMinor),
          currency: line.currency,
          merchant: line.description,
          description: [line.memo, line.installment ? `installment ${line.installment}` : null].filter(Boolean).join(" · ") || null,
          categoryUid: this.categoryUidFor(line),
          paymentMethodUid: mapped.paymentMethodUid ?? null,
          accountUid: mapped.accountUid ?? this.accountOf(mapped.paymentMethodUid),
          isBusiness: opts.isBusiness ?? false,
          source: "import",
          hasReceipt: false,
          bankRef: uid,
        };
        this.records.put("expense", recordUid, data, { origin: "import", updatedAt });
        created.push({ line: uid, entity: "expense", uid: recordUid });
      }
      this.db.query("UPDATE bank_transactions SET expense_uid = ? WHERE uid = ?").run(recordUid, uid);
    }
    return { created, problems };
  }

  private accountOf(paymentMethodUid?: string | null): string | null {
    if (!paymentMethodUid) return null;
    return this.records.get<PaymentMethod>("payment_method", paymentMethodUid)?.data.accountUid ?? null;
  }
}
