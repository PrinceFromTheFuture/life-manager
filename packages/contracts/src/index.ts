// The sync contract between the phone, the API and the MCP server.
//
// Everything that syncs is a *record*: an entity name, a uid minted by
// whoever created it, a JSON body, and a deleted flag. The phone keeps its own
// integer ids and maps them to uids; the server never sees a local id.
//
// Money is always integer agorot (`*Minor`). Times are epoch milliseconds.
// The Dart side mirrors these shapes in apps/mobile/lib/core/sync/entities.dart.

export const ENTITIES = [
  "category",
  "account",
  "payment_method",
  "expense",
  "income",
  "transfer",
  "calendar",
  "calendar_event",
  "setting",
] as const;

export type Entity = (typeof ENTITIES)[number];

export function isEntity(value: unknown): value is Entity {
  return typeof value === "string" && (ENTITIES as readonly string[]).includes(value);
}

export interface Category {
  name: string;
  sort?: number;
  ink?: string;
  updatedAt?: number;
}

export interface Account {
  name: string;
  kind?: "cash" | "card" | "bank" | "other" | string;
  last4?: string | null;
  sort?: number;
  openingMinor?: number;
  openedAt?: number | null;
  archivedAt?: number | null;
  mark?: string;
  updatedAt?: number;
}

export interface PaymentMethod {
  accountUid: string;
  name: string;
  settlement?: "direct" | "indirect";
  statementDay?: number | null;
  creditLimitMinor?: number | null;
  last4?: string | null;
  sort?: number;
  archivedAt?: number | null;
  updatedAt?: number;
}

export type AccountantStatus = "not_needed" | "pending" | "sent" | "failed" | "held";

export interface AccountantState {
  status: AccountantStatus;
  sentAt?: number | null;
  attempts?: number;
  error?: string | null;
  // What was sent: the real photo, or a generated record for a slip with none.
  kind?: "photo" | "generated" | null;
}

export interface Expense {
  occurredAt: number;
  amountMinor: number;
  currency?: string;
  merchant?: string | null;
  description?: string | null;
  categoryUid?: string | null;
  paymentMethodUid?: string | null;
  accountUid?: string | null;
  installments?: number;
  interestBp?: number;
  locationLabel?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  isBusiness?: boolean;
  source?: "manual" | "scanned" | "import" | "mcp";
  // True when a photo exists somewhere (it may still be uploading).
  hasReceipt?: boolean;
  receiptMime?: string | null;
  // The bank line this slip was created from or matched to, if any.
  bankRef?: string | null;
  // Set by the phone when its accountant tray already handled the slip.
  transmittedAt?: number | null;
  accountant?: AccountantState;
  updatedAt?: number;
}

export interface Income {
  occurredAt: number;
  amountMinor: number;
  sourceName: string;
  accountUid?: string | null;
  note?: string | null;
  bankRef?: string | null;
  updatedAt?: number;
}

export interface Transfer {
  occurredAt: number;
  amountMinor: number;
  fromAccountUid: string;
  toAccountUid: string;
  note?: string | null;
  bankRef?: string | null;
  updatedAt?: number;
}

export interface Calendar {
  accountId: string;
  accountEmail: string;
  googleCalendarId: string;
  summary: string;
  color?: string | null;
  primary?: boolean;
  accessRole?: "owner" | "writer" | "reader" | "freeBusyReader" | string;
  timeZone?: string | null;
  updatedAt?: number;
}

export interface CalendarEvent {
  // The calendar record uid. Null means "the default calendar", resolved by
  // the server when it first writes the event to Google.
  calendarUid?: string | null;
  title: string;
  note?: string | null;
  location?: string | null;
  startsAt: number;
  endsAt: number;
  allDay?: boolean;
  // RRULE/EXDATE lines for a series created in Spindle. Google-born recurring
  // events arrive expanded, one record per instance.
  recurrence?: string[] | null;
  reminders?: number[] | null;
  // Set by the phone on a routine it owns (one recurring Google event).
  deviceSeries?: boolean;
  // Google bookkeeping; never set by a client.
  googleId?: string | null;
  etag?: string | null;
  recurringEventId?: string | null;
  // Set on instances of a series that the phone already renders from its own
  // routine, so it does not draw them twice.
  instanceOfSpindleSeries?: boolean;
  htmlLink?: string | null;
  origin?: "spindle" | "google";
  updatedAt?: number;
}

export interface Setting {
  value: unknown;
  updatedAt?: number;
}

export interface SyncRecord<T = unknown> {
  entity: Entity;
  uid: string;
  data: T;
  deleted: boolean;
  updatedAt: number;
  seq: number;
  origin: string;
}

export interface PushChange {
  entity: Entity;
  uid: string;
  deleted?: boolean;
  data?: unknown;
  updatedAt: number;
}

export interface PushRequest {
  changes: PushChange[];
}

export interface PushResult {
  applied: number;
  // Changes the server already had a newer version of. The client should take
  // the server's copy, which arrives on the next pull.
  stale: { entity: Entity; uid: string }[];
  rejected: { entity: Entity; uid: string; error: string }[];
  cursor: number;
}

export interface PullResult {
  records: SyncRecord[];
  cursor: number;
  more: boolean;
}

// Setting uids the server understands.
export const SETTING_DEFAULT_CALENDAR = "default_calendar";
export const SETTING_BANK_MAPPING = "bank_mapping";
