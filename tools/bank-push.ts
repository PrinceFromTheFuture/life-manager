#!/usr/bin/env bun
/**
 * Sends bank lines scraped on this computer to the Spindle server, where they
 * wait in the bank inbox until they are reconciled against slips or promoted
 * to slips (MCP: reconcile_bank / import_bank_lines).
 *
 * Only the scraped rows travel. Bank passwords stay with the scraper on this
 * machine and never reach the server.
 *
 *   SPINDLE_URL=https://spindle.kantara.co.il SPINDLE_TOKEN=spn_d_… \
 *     bun tools/bank-push.ts ~/Projects/bank-export/exports/2026-1*-all.csv --bit bit.csv
 *
 * Re-sending is safe: rows are keyed by provider, account and the bank's own
 * identifier, so a second push updates rather than duplicates.
 *
 * Bit CSV columns: date,counterparty,note,direction,amount,from_bit_balance,status
 * where direction is in | out | transfer (Bit balance to the bank). Rows with
 * from_bit_balance=no were paid by card and already appear on the card
 * statement, so they are skipped here.
 */

import { readFileSync } from "node:fs";
import { basename } from "node:path";

type BankRow = {
  provider: string;
  account: string;
  date: string;
  processedDate?: string | null;
  description: string;
  memo?: string | null;
  chargedAmount: number;
  chargedCurrency?: string | null;
  originalAmount?: number | null;
  originalCurrency?: string | null;
  installment?: string | null;
  status?: string | null;
  category?: string | null;
  identifier?: string | null;
  direction?: "in" | "out" | "transfer" | null;
};

/** RFC 4180-ish: quotes, doubled quotes, commas and newlines inside quotes. */
export function parseCsv(text: string): Record<string, string>[] {
  const rows: string[][] = [];
  let field = "";
  let row: string[] = [];
  let quoted = false;
  const input = text.replace(/^\uFEFF/, "");
  for (let i = 0; i < input.length; i++) {
    const ch = input[i]!;
    if (quoted) {
      if (ch === '"' && input[i + 1] === '"') {
        field += '"';
        i++;
      } else if (ch === '"') quoted = false;
      else field += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ",") {
      row.push(field);
      field = "";
    } else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && input[i + 1] === "\n") i++;
      row.push(field);
      field = "";
      if (row.some((f) => f !== "")) rows.push(row);
      row = [];
    } else field += ch;
  }
  row.push(field);
  if (row.some((f) => f !== "")) rows.push(row);
  const [header, ...body] = rows;
  if (!header) return [];
  return body.map((cells) => Object.fromEntries(header.map((h, i) => [h.trim(), (cells[i] ?? "").trim()])));
}

const num = (s: string | undefined): number | null => {
  if (s === undefined || s === "") return null;
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
};

export function scraperRows(text: string): BankRow[] {
  return parseCsv(text).flatMap((r) => {
    const charged = num(r.charged_amount);
    if (charged === null || !r.provider || !r.date) return [];
    return [
      {
        provider: r.provider,
        account: r.account ?? "",
        date: r.date,
        processedDate: r.processed_date || null,
        description: r.description ?? "",
        memo: r.memo || null,
        chargedAmount: charged,
        chargedCurrency: r.charged_currency || "ILS",
        originalAmount: num(r.original_amount),
        originalCurrency: r.original_currency || null,
        installment: r.installment || null,
        status: r.status || null,
        category: r.category || null,
        identifier: r.identifier || null,
      },
    ];
  });
}

export function bitRows(text: string): BankRow[] {
  const seen = new Map<string, number>();
  return parseCsv(text).flatMap((r) => {
    const amount = num(r.amount);
    const direction = r.direction as BankRow["direction"];
    if (amount === null || !r.date || !direction) return [];
    if (r.from_bit_balance === "no") return []; // on the card statement already
    if (r.status && r.status.toLowerCase() !== "done") return [];
    // Bit has no transaction id in the hand-kept sheet; a stable one is built
    // from the row itself, numbered when the same line repeats on one day.
    const base = `${r.date}:${direction}:${amount}:${r.counterparty ?? ""}`;
    const n = (seen.get(base) ?? 0) + 1;
    seen.set(base, n);
    return [
      {
        provider: "Bit",
        account: "", // "Bit" in the mapping; transfers land in "Bit:bank"
        date: r.date,
        description: r.counterparty || (direction === "transfer" ? "Bit → bank" : "Bit"),
        memo: r.note || null,
        chargedAmount: direction === "in" ? Math.abs(amount) : -Math.abs(amount),
        chargedCurrency: "ILS",
        status: "completed",
        identifier: n === 1 ? base : `${base}#${n}`,
        direction,
      },
    ];
  });
}

async function main(argv: string[]): Promise<void> {
  const origin = (process.env.SPINDLE_URL ?? "https://spindle.kantara.co.il").replace(/\/+$/, "");
  const token = process.env.SPINDLE_TOKEN;
  if (!token) {
    console.error("Set SPINDLE_TOKEN to a device token (see docs/OPERATIONS.md).");
    process.exit(2);
  }
  const rows: BankRow[] = [];
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]!;
    if (arg === "--bit") {
      const file = argv[++i];
      if (!file) throw new Error("--bit needs a file");
      const got = bitRows(readFileSync(file, "utf8"));
      console.log(`${basename(file)}: ${got.length} Bit rows`);
      rows.push(...got);
    } else {
      const got = scraperRows(readFileSync(arg, "utf8"));
      console.log(`${basename(arg)}: ${got.length} rows`);
      rows.push(...got);
    }
  }
  if (rows.length === 0) {
    console.error("Nothing to send.");
    process.exit(1);
  }
  for (let i = 0; i < rows.length; i += 500) {
    const response = await fetch(`${origin}/v1/bank/import`, {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ rows: rows.slice(i, i + 500) }),
    });
    const body = await response.text();
    if (!response.ok) throw new Error(`import failed (${response.status}): ${body}`);
    console.log(body);
  }
}

if (import.meta.main) {
  main(process.argv.slice(2)).catch((error: Error) => {
    console.error(error.message);
    process.exit(1);
  });
}
