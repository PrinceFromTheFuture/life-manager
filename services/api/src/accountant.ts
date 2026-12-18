import { config } from "./config.ts";
import type { Jobs } from "./jobs.ts";
import type { RecordStore } from "./records.ts";
import type { ReceiptStore } from "./receipts.ts";
import { formatAmount, formatDate, renderManualRecordPng } from "./manualRecord.ts";
import type { AccountantState, Expense, SyncRecord } from "../../../packages/contracts/src/index.ts";

// Every business slip reaches the accountant on its own. The trigger is the
// record store: whichever way a slip arrives (phone, MCP, bank import), the
// moment it is business and has not gone yet, a delivery job is queued.

export const DELIVER = "accountant.deliver";

export function needsDelivery(
  expense: Expense,
  deleted: boolean,
  autoSince: number | null = config.accountantAutoSince,
): boolean {
  if (deleted || !expense.isBusiness) return false;
  // Already handled by the phone's own tray before the server existed.
  if (expense.transmittedAt) return false;
  const status = expense.accountant?.status;
  if (status === "sent" || status === "failed" || status === "held") return false;
  // Only new slips go by themselves. Anything dated before the cutoff is past
  // history a phone synced up, and is sent only when asked (sendNow).
  if (autoSince === null || !(expense.occurredAt >= autoSince)) return false;
  return true;
}

export type DeskClient = {
  status(): Promise<{ ready: boolean } & Record<string, unknown>>;
  send(file: { bytes: Uint8Array; mime: string; filename: string }, caption: string): Promise<void>;
};

export function httpDesk(origin = config.deskUrl): DeskClient {
  return {
    async status() {
      const response = await fetch(`${origin}/status`, { signal: AbortSignal.timeout(10_000) });
      if (!response.ok) throw new Error(`desk status ${response.status}`);
      return (await response.json()) as { ready: boolean };
    },
    async send(file, caption) {
      const form = new FormData();
      form.append("receipts", new Blob([file.bytes as Uint8Array<ArrayBuffer>], { type: file.mime }), file.filename);
      form.append("captions", caption);
      // `wait=1` holds the request until WhatsApp confirms the send, so "sent"
      // here means delivered to WhatsApp rather than merely queued in memory.
      const response = await fetch(`${origin}/transmit?wait=1`, {
        method: "POST",
        body: form,
        signal: AbortSignal.timeout(5 * 60_000),
      });
      if (!response.ok) {
        const body = await response.text().catch(() => "");
        throw new Error(`desk refused (${response.status}) ${body.slice(0, 200)}`);
      }
    },
  };
}

export function captionFor(expense: Expense): string {
  const who = expense.merchant?.trim() || "Expense";
  const parts = [who, formatAmount(expense.amountMinor, expense.currency ?? "ILS"), formatDate(expense.occurredAt).split(",")[0]];
  return parts.join(" · ");
}

export class Accountant {
  constructor(
    private readonly records: RecordStore,
    private readonly receipts: ReceiptStore,
    private readonly jobs: Jobs,
    private readonly desk: DeskClient,
  ) {
    records.onChange(({ record }) => this.onRecord(record));
    jobs.register(DELIVER, (payload) => this.deliver(payload.uid));
  }

  private onRecord(record: SyncRecord): void {
    if (record.entity !== "expense") return;
    const expense = record.data as Expense;
    if (!needsDelivery(expense, record.deleted)) return;
    if (expense.accountant?.status !== "pending") {
      // Mark it pending so the phone shows the slip as on its way. Done as a
      // separate write; the listener re-enters but then sees 'pending'.
      queueMicrotask(() =>
        this.records.patch<Expense>("expense", record.uid, {
          accountant: { ...(expense.accountant ?? {}), status: "pending", error: null } as AccountantState,
        }),
      );
    }
    this.jobs.enqueue(DELIVER, record.uid, { uid: record.uid });
  }

  /** Requeues slips that failed for good, e.g. after WhatsApp was reconnected. */
  retryFailed(): number {
    let count = 0;
    for (const record of this.records.list<Expense>("expense")) {
      if (record.data.isBusiness && record.data.accountant?.status === "failed") {
        this.records.patch<Expense>("expense", record.uid, {
          accountant: { ...record.data.accountant, status: "pending", error: null },
        });
        this.jobs.enqueue(DELIVER, record.uid, { uid: record.uid });
        count++;
      }
    }
    return count;
  }

  /** Sends now, regardless of the business flag. Used by the MCP tool. */
  sendNow(uid: string): void {
    const record = this.records.get<Expense>("expense", uid);
    if (!record) throw new Error(`no expense ${uid}`);
    this.records.patch<Expense>("expense", uid, {
      accountant: { ...(record.data.accountant ?? {}), status: "pending", error: null },
    });
    this.jobs.enqueue(DELIVER, uid, { uid, force: true });
  }

  async deliver(uid: string): Promise<void | { retryInMs: number; note?: string }> {
    const record = this.records.get<Expense>("expense", uid);
    if (!record || record.deleted) return;
    const expense = record.data;
    if (expense.accountant?.status === "sent") return;

    const desk = await this.desk.status().catch((error: Error) => {
      throw new Error(`desk unreachable: ${error.message}`);
    });
    if (!desk.ready) {
      // Not a failure of this slip: WhatsApp needs its QR scanned. Wait.
      this.records.patch<Expense>("expense", uid, {
        accountant: { ...(expense.accountant ?? { status: "pending" }), status: "pending", error: "WhatsApp desk is not connected" },
      });
      return { retryInMs: 5 * 60_000, note: "desk not connected" };
    }

    let file: { bytes: Uint8Array; mime: string; filename: string } | null = null;
    let kind: "photo" | "generated" = "photo";
    const photo = await this.receipts.read(uid);
    if (photo) {
      const ext = photo.mime.split("/")[1] ?? "jpg";
      file = { bytes: photo.bytes, mime: photo.mime, filename: `receipt-${uid}.${ext === "jpeg" ? "jpg" : ext}` };
    } else if (expense.hasReceipt && Date.now() - record.updatedAt < config.receiptGraceMs) {
      // The phone said there is a photo; it is probably still uploading.
      return { retryInMs: 2 * 60_000, note: "waiting for the photo to upload" };
    } else {
      kind = "generated";
      file = {
        bytes: renderManualRecordPng({
          uid,
          merchant: expense.merchant ?? expense.description ?? "",
          occurredAt: expense.occurredAt,
          amountMinor: expense.amountMinor,
          currency: expense.currency ?? "ILS",
          category: this.nameOf("category", expense.categoryUid),
          paidWith: this.nameOf("payment_method", expense.paymentMethodUid),
          note: expense.description,
          bankRef: expense.bankRef,
        }),
        mime: "image/png",
        filename: `manual-record-${uid}.png`,
      };
    }

    try {
      await this.desk.send(file, captionFor(expense) + (kind === "generated" ? " · manual record" : ""));
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      const attempts = (expense.accountant?.attempts ?? 0) + 1;
      this.records.patch<Expense>("expense", uid, {
        accountant: { status: attempts >= 10 ? "failed" : "pending", attempts, error: message },
      });
      throw error;
    }

    this.records.patch<Expense>("expense", uid, {
      accountant: { status: "sent", sentAt: Date.now(), attempts: (expense.accountant?.attempts ?? 0) + 1, error: null, kind },
      transmittedAt: Date.now(),
    });
  }

  private nameOf(entity: "category" | "payment_method", uid?: string | null): string | null {
    if (!uid) return null;
    const record = this.records.get<{ name?: string }>(entity, uid);
    return record?.data?.name ?? null;
  }
}
