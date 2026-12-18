import { createHash, randomBytes, randomUUID } from "node:crypto";
import { config, googleConfigured } from "./config.ts";
import { open, seal } from "./crypto.ts";
import type { Db } from "./db.ts";
import type { Jobs } from "./jobs.ts";
import type { RecordStore } from "./records.ts";
import { HOME_ZONE, zonedDate, zonedMidnight } from "./time.ts";
import {
  SETTING_DEFAULT_CALENDAR,
  type Calendar,
  type CalendarEvent,
  type SyncRecord,
} from "../../../packages/contracts/src/index.ts";

// Google Calendar, for any number of Google accounts.
//
// The phone never talks to Google. It edits records; the server turns those
// into Google writes through the job queue, and turns Google's changes into
// records through incremental sync (sync tokens), woken by push notifications
// and backed by polling. Either side can be offline for as long as it likes.

const SCOPES = ["openid", "email", "https://www.googleapis.com/auth/calendar"];
const API = "https://www.googleapis.com/calendar/v3";
const WINDOW_BACK_DAYS = 180;

export const SYNC_ACCOUNT = "google.syncAccount";
export const SYNC_CALENDAR = "google.syncCalendar";
export const WRITE_EVENT = "google.write";
export const WATCH_CALENDAR = "google.watch";

type AccountRow = {
  id: string;
  email: string;
  refresh_token_enc: string;
  access_token: string | null;
  access_expires_at: number | null;
  last_error: string | null;
};

type CalendarRow = {
  uid: string;
  account_id: string;
  calendar_id: string;
  sync_token: string | null;
  last_synced_at: number | null;
  channel_id: string | null;
  channel_token: string | null;
  resource_id: string | null;
  channel_expires_at: number | null;
};

export class GoogleError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

/**
 * Google's public holiday calendars ("Holidays in Israel", "Jewish Holidays",
 * …). Every account carries its own copy, so syncing them shows each holiday
 * several times a day; they are left out entirely.
 */
export function isHolidayCalendar(calendarId: string): boolean {
  return calendarId.endsWith("#holiday@group.v.calendar.google.com");
}

export function calendarUidFor(accountId: string, calendarId: string): string {
  return `gcal_${createHash("sha1").update(`${accountId}|${calendarId}`).digest("hex").slice(0, 16)}`;
}

export function eventUidFor(calendarUid: string, eventId: string): string {
  return `g_${calendarUid.slice(5)}_${eventId}`.slice(0, 200);
}

type GoogleEvent = {
  id: string;
  status?: string;
  etag?: string;
  summary?: string;
  description?: string;
  location?: string;
  htmlLink?: string;
  updated?: string;
  start?: { date?: string; dateTime?: string; timeZone?: string };
  end?: { date?: string; dateTime?: string; timeZone?: string };
  recurrence?: string[];
  recurringEventId?: string;
  reminders?: { useDefault?: boolean; overrides?: { method: string; minutes: number }[] };
};

export function fromGoogle(event: GoogleEvent, calendarUid: string, zone = HOME_ZONE): CalendarEvent {
  const allDay = Boolean(event.start?.date && !event.start?.dateTime);
  const startsAt = allDay
    ? zonedMidnight(event.start!.date!, zone)
    : Date.parse(event.start?.dateTime ?? "") || 0;
  const endsAt = allDay
    ? zonedMidnight(event.end?.date ?? event.start!.date!, zone)
    : Date.parse(event.end?.dateTime ?? "") || startsAt;
  return {
    calendarUid,
    title: event.summary ?? "(no title)",
    note: event.description ?? null,
    location: event.location ?? null,
    startsAt,
    endsAt: Math.max(endsAt, startsAt),
    allDay,
    recurrence: event.recurrence ?? null,
    reminders: event.reminders?.useDefault
      ? null
      : (event.reminders?.overrides ?? []).filter((r) => r.method === "popup").map((r) => r.minutes),
    googleId: event.id,
    etag: event.etag ?? null,
    recurringEventId: event.recurringEventId ?? null,
    htmlLink: event.htmlLink ?? null,
    origin: "google",
  };
}

export function toGoogle(data: CalendarEvent, zone = HOME_ZONE): Record<string, unknown> {
  const body: Record<string, unknown> = {
    summary: data.title,
    description: data.note ?? "",
    location: data.location ?? "",
  };
  if (data.allDay) {
    body.start = { date: zonedDate(data.startsAt, zone) };
    // Google's end date is exclusive: the day after the last day covered.
    const lastDay = zonedDate(Math.max(data.endsAt - 1, data.startsAt), zone);
    body.end = { date: zonedDate(zonedMidnight(lastDay, zone) + 36 * 3_600_000, zone) };
  } else {
    body.start = { dateTime: new Date(data.startsAt).toISOString(), timeZone: zone };
    body.end = { dateTime: new Date(Math.max(data.endsAt, data.startsAt)).toISOString(), timeZone: zone };
  }
  if (data.recurrence && data.recurrence.length > 0) body.recurrence = data.recurrence;
  if (data.reminders != null) {
    body.reminders = {
      useDefault: false,
      overrides: data.reminders.slice(0, 5).map((minutes) => ({ method: "popup", minutes })),
    };
  }
  return body;
}

export class Google {
  constructor(
    private readonly db: Db,
    private readonly records: RecordStore,
    private readonly jobs: Jobs,
    private readonly fetcher: typeof fetch = fetch,
  ) {
    jobs.register(SYNC_ACCOUNT, (p) => this.syncAccount(p.accountId));
    jobs.register(SYNC_CALENDAR, (p) => this.syncCalendar(p.calendarUid));
    jobs.register(WRITE_EVENT, (p) => this.writeEvent(p.uid));
    jobs.register(WATCH_CALENDAR, (p) => this.watch(p.calendarUid));

    records.onChange(({ record }) => {
      if (record.entity !== "calendar_event") return;
      if (record.origin !== "device" && record.origin !== "mcp") return;
      this.jobs.enqueue(WRITE_EVENT, record.uid, { uid: record.uid });
    });
  }

  // ------------------------------------------------------------------ OAuth

  connectUrl(): string {
    if (!googleConfigured()) throw new Error("Google OAuth is not configured on the server");
    const state = randomBytes(18).toString("base64url");
    this.db.query("DELETE FROM oauth_states WHERE expires_at < ?").run(Date.now());
    this.db.query("INSERT INTO oauth_states (state, expires_at) VALUES (?, ?)").run(state, Date.now() + 15 * 60_000);
    const params = new URLSearchParams({
      client_id: config.googleClientId,
      redirect_uri: `${config.publicUrl}/v1/google/callback`,
      response_type: "code",
      scope: SCOPES.join(" "),
      access_type: "offline",
      prompt: "consent select_account",
      include_granted_scopes: "true",
      state,
    });
    return `https://accounts.google.com/o/oauth2/v2/auth?${params}`;
  }

  async handleCallback(code: string, state: string): Promise<{ email: string }> {
    const valid = this.db
      .query<{ state: string }, [string, number]>("DELETE FROM oauth_states WHERE state = ? AND expires_at >= ? RETURNING state")
      .get(state, Date.now());
    if (!valid) throw new Error("This sign-in link has expired. Start again from Spindle.");

    const response = await this.fetcher("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        code,
        client_id: config.googleClientId,
        client_secret: config.googleClientSecret,
        redirect_uri: `${config.publicUrl}/v1/google/callback`,
        grant_type: "authorization_code",
      }),
    });
    const token = (await response.json()) as {
      access_token?: string;
      refresh_token?: string;
      expires_in?: number;
      id_token?: string;
      error_description?: string;
    };
    if (!response.ok || !token.access_token) {
      throw new Error(`Google refused the sign-in: ${token.error_description ?? response.status}`);
    }
    const claims = JSON.parse(Buffer.from(token.id_token!.split(".")[1]!, "base64url").toString()) as {
      sub: string;
      email: string;
    };
    const existing = this.account(claims.sub);
    const refresh = token.refresh_token ?? (existing ? open(existing.refresh_token_enc) : null);
    if (!refresh) throw new Error("Google did not return offline access. Remove Spindle's access in your Google account and connect again.");

    this.db
      .query(
        `INSERT INTO google_accounts (id, email, refresh_token_enc, access_token, access_expires_at, created_at)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT (id) DO UPDATE SET email = excluded.email, refresh_token_enc = excluded.refresh_token_enc,
           access_token = excluded.access_token, access_expires_at = excluded.access_expires_at, last_error = NULL`,
      )
      .run(claims.sub, claims.email, seal(refresh), token.access_token, Date.now() + (token.expires_in ?? 3600) * 1000, Date.now());

    this.jobs.enqueue(SYNC_ACCOUNT, claims.sub, { accountId: claims.sub });
    return { email: claims.email };
  }

  accounts(): { id: string; email: string; lastError: string | null; calendars: number }[] {
    return this.db
      .query<{ id: string; email: string; last_error: string | null; calendars: number }, []>(
        `SELECT a.id, a.email, a.last_error, (SELECT COUNT(*) FROM google_calendars c WHERE c.account_id = a.id) AS calendars
         FROM google_accounts a ORDER BY a.created_at`,
      )
      .all()
      .map((row) => ({ id: row.id, email: row.email, lastError: row.last_error, calendars: row.calendars }));
  }

  async disconnect(accountId: string): Promise<void> {
    const account = this.account(accountId);
    if (!account) return;
    for (const cal of this.calendarRows().filter((c) => c.account_id === accountId)) {
      await this.stopWatch(cal).catch(() => undefined);
      this.dropCalendar(cal.uid);
    }
    try {
      await this.fetcher(`https://oauth2.googleapis.com/revoke?token=${encodeURIComponent(open(account.refresh_token_enc))}`, {
        method: "POST",
      });
    } catch {
      // Revocation is a courtesy; the local copy is gone either way.
    }
    this.db.query("DELETE FROM google_accounts WHERE id = ?").run(accountId);
  }

  private account(id: string): AccountRow | null {
    return this.db.query<AccountRow, [string]>("SELECT * FROM google_accounts WHERE id = ?").get(id) ?? null;
  }

  private calendarRows(): CalendarRow[] {
    return this.db.query<CalendarRow, []>("SELECT * FROM google_calendars").all();
  }

  private calendarRow(uid: string): CalendarRow | null {
    return this.db.query<CalendarRow, [string]>("SELECT * FROM google_calendars WHERE uid = ?").get(uid) ?? null;
  }

  private async accessToken(accountId: string): Promise<string> {
    const account = this.account(accountId);
    if (!account) throw new Error(`unknown Google account ${accountId}`);
    if (account.access_token && (account.access_expires_at ?? 0) > Date.now() + 60_000) return account.access_token;
    const response = await this.fetcher("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: config.googleClientId,
        client_secret: config.googleClientSecret,
        refresh_token: open(account.refresh_token_enc),
        grant_type: "refresh_token",
      }),
    });
    const token = (await response.json()) as { access_token?: string; expires_in?: number; error?: string };
    if (!response.ok || !token.access_token) {
      const message = `token refresh failed: ${token.error ?? response.status}`;
      this.db.query("UPDATE google_accounts SET last_error = ? WHERE id = ?").run(message, accountId);
      throw new Error(message);
    }
    this.db
      .query("UPDATE google_accounts SET access_token = ?, access_expires_at = ?, last_error = NULL WHERE id = ?")
      .run(token.access_token, Date.now() + (token.expires_in ?? 3600) * 1000, accountId);
    return token.access_token;
  }

  private async call<T>(
    accountId: string,
    method: string,
    path: string,
    opts: { query?: Record<string, string>; body?: unknown; headers?: Record<string, string> } = {},
  ): Promise<T> {
    const url = new URL(path.startsWith("http") ? path : `${API}${path}`);
    for (const [k, v] of Object.entries(opts.query ?? {})) url.searchParams.set(k, v);
    for (let attempt = 0; attempt < 2; attempt++) {
      const token = await this.accessToken(accountId);
      const response = await this.fetcher(url, {
        method,
        headers: {
          Authorization: `Bearer ${token}`,
          ...(opts.body !== undefined ? { "Content-Type": "application/json" } : {}),
          ...(opts.headers ?? {}),
        },
        body: opts.body !== undefined ? JSON.stringify(opts.body) : undefined,
      });
      if (response.status === 401 && attempt === 0) {
        this.db.query("UPDATE google_accounts SET access_expires_at = 0 WHERE id = ?").run(accountId);
        continue;
      }
      if (response.status === 204) return undefined as T;
      const text = await response.text();
      if (!response.ok) throw new GoogleError(response.status, `${method} ${url.pathname}: ${response.status} ${text.slice(0, 300)}`);
      return (text ? JSON.parse(text) : undefined) as T;
    }
    throw new GoogleError(401, "unauthorised");
  }

  // ------------------------------------------------------------- read side

  async syncAccount(accountId: string): Promise<void> {
    const account = this.account(accountId);
    if (!account) return;
    const seen = new Set<string>();
    let pageToken: string | undefined;
    do {
      const page = await this.call<{
        items: { id: string; summary: string; summaryOverride?: string; backgroundColor?: string; primary?: boolean; accessRole: string; timeZone?: string; deleted?: boolean; hidden?: boolean }[];
        nextPageToken?: string;
      }>(accountId, "GET", "/users/me/calendarList", { query: { maxResults: "250", ...(pageToken ? { pageToken } : {}) } });
      for (const item of page.items ?? []) {
        // Not added to `seen`, so a holiday calendar synced before is dropped
        // below, along with its events.
        if (item.deleted || isHolidayCalendar(item.id)) continue;
        const uid = calendarUidFor(accountId, item.id);
        seen.add(uid);
        const data: Calendar = {
          accountId,
          accountEmail: account.email,
          googleCalendarId: item.id,
          summary: item.summaryOverride ?? item.summary,
          color: item.backgroundColor ?? null,
          primary: item.primary ?? false,
          accessRole: item.accessRole,
          timeZone: item.timeZone ?? null,
        };
        const existing = this.records.get<Calendar>("calendar", uid);
        if (!existing || existing.deleted || JSON.stringify(existing.data) !== JSON.stringify({ ...existing.data, ...data })) {
          this.records.put("calendar", uid, { ...(existing?.data ?? {}), ...data }, { origin: "google", force: true });
        }
        this.db
          .query("INSERT INTO google_calendars (uid, account_id, calendar_id) VALUES (?, ?, ?) ON CONFLICT (uid) DO NOTHING")
          .run(uid, accountId, item.id);
        this.jobs.enqueue(SYNC_CALENDAR, uid, { calendarUid: uid });
      }
      pageToken = page.nextPageToken;
    } while (pageToken);

    for (const cal of this.calendarRows().filter((c) => c.account_id === accountId && !seen.has(c.uid))) {
      await this.stopWatch(cal).catch(() => undefined);
      this.dropCalendar(cal.uid);
    }
    this.ensureDefaultCalendar();
    this.flushPending();
  }

  private dropCalendar(uid: string): void {
    for (const event of this.records.list<CalendarEvent>("calendar_event")) {
      if (event.data.calendarUid === uid && event.data.origin === "google") {
        this.records.put("calendar_event", event.uid, null, { deleted: true, origin: "google", force: true });
      }
    }
    this.records.put("calendar", uid, null, { deleted: true, origin: "google", force: true });
    this.db.query("DELETE FROM google_calendars WHERE uid = ?").run(uid);
  }

  /** Picks a default the first time any calendar exists, so new events have a home. */
  ensureDefaultCalendar(): string | null {
    const current = this.records.get<{ value: string }>("setting", SETTING_DEFAULT_CALENDAR);
    const calendars = this.records.list<Calendar>("calendar");
    if (current && !current.deleted && calendars.some((c) => c.uid === current.data.value)) return current.data.value;
    const pick =
      calendars.find((c) => c.data.primary && c.data.accessRole === "owner") ??
      calendars.find((c) => c.data.accessRole === "owner" || c.data.accessRole === "writer");
    if (!pick) return null;
    this.records.put("setting", SETTING_DEFAULT_CALENDAR, { value: pick.uid }, { origin: "server", force: true });
    return pick.uid;
  }

  defaultCalendar(): string | null {
    return this.ensureDefaultCalendar();
  }

  async syncCalendar(calendarUid: string): Promise<void> {
    const cal = this.calendarRow(calendarUid);
    if (!cal) return;
    const calRecord = this.records.get<Calendar>("calendar", calendarUid);
    const zone = calRecord?.data.timeZone ?? HOME_ZONE;
    const spindleSeries = new Set(
      this.records
        .list<CalendarEvent>("calendar_event")
        // Only routines a phone owns: it draws those itself. A recurring event
        // made over MCP has no local routine, so its instances stay visible.
        .filter((r) => r.data.deviceSeries === true && r.data.recurrence?.length && r.data.googleId)
        .map((r) => r.data.googleId!),
    );

    let syncToken = cal.sync_token;
    let pageToken: string | undefined;
    let nextSyncToken: string | undefined;
    const full = !syncToken;
    const seen = new Set<string>();
    let pages = 0;
    try {
      do {
        const query: Record<string, string> = { maxResults: "2500", singleEvents: "true", showDeleted: "true" };
        if (syncToken) query.syncToken = syncToken;
        else query.timeMin = new Date(Date.now() - WINDOW_BACK_DAYS * 86_400_000).toISOString();
        if (pageToken) query.pageToken = pageToken;
        const page = await this.call<{ items?: GoogleEvent[]; nextPageToken?: string; nextSyncToken?: string }>(
          cal.account_id,
          "GET",
          `/calendars/${encodeURIComponent(cal.calendar_id)}/events`,
          { query },
        );
        for (const event of page.items ?? []) {
          const uid = this.uidForGoogleEvent(calendarUid, event.id);
          seen.add(uid);
          this.applyRemote(uid, calendarUid, event, zone, spindleSeries);
        }
        pageToken = page.nextPageToken;
        nextSyncToken = page.nextSyncToken ?? nextSyncToken;
        pages++;
      } while (pageToken && pages < 40);
    } catch (error) {
      if (error instanceof GoogleError && error.status === 410) {
        // Google forgot our place; start over from a full read.
        this.db.query("UPDATE google_calendars SET sync_token = NULL WHERE uid = ?").run(calendarUid);
        this.jobs.enqueue(SYNC_CALENDAR, `${calendarUid}:full`, { calendarUid });
        return;
      }
      throw error;
    }

    if (full) {
      // Anything we hold from Google for this calendar that a full read did
      // not return no longer exists there.
      for (const record of this.records.list<CalendarEvent>("calendar_event")) {
        if (record.data.calendarUid === calendarUid && record.data.origin === "google" && !seen.has(record.uid)) {
          if (record.data.startsAt >= Date.now() - WINDOW_BACK_DAYS * 86_400_000) {
            this.records.put("calendar_event", record.uid, null, { deleted: true, origin: "google", force: true });
          }
        }
      }
    }
    this.db
      .query("UPDATE google_calendars SET sync_token = ?, last_synced_at = ? WHERE uid = ?")
      .run(nextSyncToken ?? syncToken, Date.now(), calendarUid);

    if (!cal.channel_expires_at || cal.channel_expires_at < Date.now() + 86_400_000) {
      this.jobs.enqueue(WATCH_CALENDAR, calendarUid, { calendarUid });
    }
  }

  /** An event Spindle created keeps its own uid; anything else gets a derived one. */
  private uidForGoogleEvent(calendarUid: string, eventId: string): string {
    const own = this.db
      .query<{ uid: string }, [string, string]>(
        `SELECT uid FROM records WHERE entity = 'calendar_event'
           AND json_extract(data, '$.googleId') = ? AND json_extract(data, '$.calendarUid') = ? LIMIT 1`,
      )
      .get(eventId, calendarUid);
    return own?.uid ?? eventUidFor(calendarUid, eventId);
  }

  private applyRemote(uid: string, calendarUid: string, event: GoogleEvent, zone: string, spindleSeries: Set<string>): void {
    const existing = this.records.get<CalendarEvent>("calendar_event", uid);
    if (event.status === "cancelled") {
      if (existing && !existing.deleted) {
        this.records.put("calendar_event", uid, null, { deleted: true, origin: "google", force: true });
      }
      return;
    }
    if (existing && existing.data.etag && existing.data.etag === event.etag) return;
    const remote = fromGoogle(event, calendarUid, zone);
    if (remote.recurringEventId && spindleSeries.has(remote.recurringEventId)) remote.instanceOfSpindleSeries = true;
    // A Spindle-born event keeps its origin, so the phone still treats it as its own.
    if (existing?.data.origin === "spindle") remote.origin = "spindle";
    const updated = Date.parse(event.updated ?? "") || Date.now();
    this.records.put("calendar_event", uid, { ...(existing?.data ?? {}), ...remote }, {
      origin: "google",
      updatedAt: Math.max(updated, existing?.updatedAt ?? 0),
      force: true,
    });
  }

  // ------------------------------------------------------------ write side

  private resolveTarget(data: CalendarEvent): CalendarRow | null {
    const uid = data.calendarUid ?? this.defaultCalendar();
    if (!uid) return null;
    // A calendar that is gone (disconnected, or left out of sync) is not a
    // reason to write the event somewhere else: it simply stays unwritten.
    const cal = this.calendarRow(uid);
    if (!cal) return null;
    const role = this.records.get<Calendar>("calendar", uid)?.data.accessRole;
    return role === undefined || role === "owner" || role === "writer" ? cal : null;
  }

  /**
   * The event Google already has that this unwritten one merely repeats: same
   * calendar, title and times. A client that lost track of where a row came
   * from sends such copies; writing them would duplicate the calendar.
   */
  private googleTwin(uid: string, data: CalendarEvent, calendarUid: string): boolean {
    if (data.recurrence?.length) return false;
    return (
      this.db
        .query<{ uid: string }, [string, string, string, number, number]>(
          `SELECT uid FROM records
           WHERE entity = 'calendar_event' AND deleted = 0 AND uid != ?
             AND json_extract(data, '$.googleId') IS NOT NULL
             AND json_extract(data, '$.calendarUid') = ?
             AND json_extract(data, '$.title') = ?
             AND json_extract(data, '$.startsAt') = ?
             AND json_extract(data, '$.endsAt') = ?
           LIMIT 1`,
        )
        .get(uid, calendarUid, data.title, data.startsAt, data.endsAt) !== null
    );
  }

  /**
   * Events made in Spindle that never reached Google: saved before any
   * account was connected, or before Google sign-in was set up at all.
   */
  flushPending(): number {
    if (!googleConfigured() || !this.defaultCalendar()) return 0;
    let queued = 0;
    for (const record of this.records.list<CalendarEvent>("calendar_event")) {
      const data = record.data;
      if (record.deleted || data.googleId || data.origin === "google" || data.instanceOfSpindleSeries) continue;
      this.jobs.enqueue(WRITE_EVENT, record.uid, { uid: record.uid });
      queued++;
    }
    return queued;
  }

  /** Finds where an event lives on Google now, which may differ from where it is asked to be. */
  private liveCalendar(record: SyncRecord<CalendarEvent>): CalendarRow | null {
    const home = (record.data as CalendarEvent & { liveCalendarUid?: string }).liveCalendarUid ?? record.data.calendarUid;
    return home ? this.calendarRow(home) : null;
  }

  async writeEvent(uid: string): Promise<void> {
    if (!googleConfigured()) return;
    const record = this.records.get<CalendarEvent>("calendar_event", uid);
    if (!record) return;
    const data = record.data;

    if (record.deleted) {
      if (!data.googleId) return;
      const live = this.liveCalendar(record);
      if (!live) return;
      try {
        await this.call(live.account_id, "DELETE", `/calendars/${encodeURIComponent(live.calendar_id)}/events/${encodeURIComponent(data.googleId)}`);
      } catch (error) {
        if (error instanceof GoogleError && (error.status === 404 || error.status === 410)) return;
        throw error;
      }
      return;
    }

    if (data.instanceOfSpindleSeries) return; // the series owns it

    const target = this.resolveTarget(data);
    // Nothing connected yet: flushPending writes it once an account is.
    if (!target) return;
    const body = toGoogle(data);

    if (!data.googleId) {
      if (this.googleTwin(uid, data, target.uid)) {
        // Tombstoned, so the client that sent the copy drops it too.
        this.records.put("calendar_event", uid, null, { deleted: true, origin: "server", force: true });
        return;
      }
      const created = await this.call<GoogleEvent>(target.account_id, "POST", `/calendars/${encodeURIComponent(target.calendar_id)}/events`, { body });
      this.records.patch<CalendarEvent & { liveCalendarUid: string }>("calendar_event", uid, {
        googleId: created.id,
        etag: created.etag ?? null,
        htmlLink: created.htmlLink ?? null,
        calendarUid: target.uid,
        liveCalendarUid: target.uid,
        origin: data.origin ?? "spindle",
      });
      return;
    }

    let live = this.liveCalendar(record) ?? target;
    if (live.uid !== target.uid) {
      if (live.account_id === target.account_id) {
        await this.call(live.account_id, "POST", `/calendars/${encodeURIComponent(live.calendar_id)}/events/${encodeURIComponent(data.googleId)}/move`, {
          query: { destination: target.calendar_id },
        });
      } else {
        // Across accounts there is no move: recreate, then remove the old one.
        const created = await this.call<GoogleEvent>(target.account_id, "POST", `/calendars/${encodeURIComponent(target.calendar_id)}/events`, { body });
        await this.call(live.account_id, "DELETE", `/calendars/${encodeURIComponent(live.calendar_id)}/events/${encodeURIComponent(data.googleId)}`).catch(() => undefined);
        this.records.patch<CalendarEvent & { liveCalendarUid: string }>("calendar_event", uid, {
          googleId: created.id,
          etag: created.etag ?? null,
          liveCalendarUid: target.uid,
          htmlLink: created.htmlLink ?? null,
        });
        return;
      }
      live = target;
    }

    const path = `/calendars/${encodeURIComponent(live.calendar_id)}/events/${encodeURIComponent(data.googleId)}`;
    let updated: GoogleEvent;
    try {
      updated = await this.call<GoogleEvent>(live.account_id, "PATCH", path, {
        body,
        headers: data.etag ? { "If-Match": data.etag } : {},
      });
    } catch (error) {
      if (!(error instanceof GoogleError) || error.status !== 412) throw error;
      // Someone changed it on Google too. The later edit wins.
      const remote = await this.call<GoogleEvent>(live.account_id, "GET", path);
      const remoteUpdated = Date.parse(remote.updated ?? "") || 0;
      if (remoteUpdated > record.updatedAt) {
        this.records.put("calendar_event", uid, { ...data, ...fromGoogle(remote, live.uid), origin: data.origin }, {
          origin: "google",
          updatedAt: remoteUpdated,
          force: true,
        });
        return;
      }
      updated = await this.call<GoogleEvent>(live.account_id, "PATCH", path, { body });
    }
    this.records.patch<CalendarEvent & { liveCalendarUid: string }>("calendar_event", uid, {
      etag: updated.etag ?? null,
      liveCalendarUid: live.uid,
      htmlLink: updated.htmlLink ?? null,
    });
  }

  // ------------------------------------------------------- push channels

  async watch(calendarUid: string): Promise<void> {
    const cal = this.calendarRow(calendarUid);
    if (!cal || !config.publicUrl.startsWith("https://")) return;
    await this.stopWatch(cal).catch(() => undefined);
    const id = randomUUID();
    const token = randomBytes(18).toString("base64url");
    try {
      const channel = await this.call<{ resourceId: string; expiration?: string }>(
        cal.account_id,
        "POST",
        `/calendars/${encodeURIComponent(cal.calendar_id)}/events/watch`,
        { body: { id, type: "web_hook", address: `${config.publicUrl}/v1/google/webhook`, token, params: { ttl: "604800" } } },
      );
      this.db
        .query("UPDATE google_calendars SET channel_id = ?, channel_token = ?, resource_id = ?, channel_expires_at = ? WHERE uid = ?")
        .run(id, token, channel.resourceId, Number(channel.expiration ?? Date.now() + 6 * 86_400_000), calendarUid);
    } catch (error) {
      // Some calendars (holidays, other people's) refuse push channels. Polling
      // still covers them; do not retry forever.
      if (error instanceof GoogleError && (error.status === 400 || error.status === 403 || error.status === 404)) {
        this.db.query("UPDATE google_calendars SET channel_expires_at = ? WHERE uid = ?").run(Date.now() + 2 * 86_400_000, calendarUid);
        return;
      }
      throw error;
    }
  }

  private async stopWatch(cal: CalendarRow): Promise<void> {
    if (!cal.channel_id || !cal.resource_id) return;
    await this.call(cal.account_id, "POST", "/channels/stop", { body: { id: cal.channel_id, resourceId: cal.resource_id } });
    this.db.query("UPDATE google_calendars SET channel_id = NULL, resource_id = NULL, channel_token = NULL WHERE uid = ?").run(cal.uid);
  }

  /** Google's push ping. It carries no data; it only says "something changed". */
  handleWebhook(headers: Headers): boolean {
    const channelId = headers.get("x-goog-channel-id");
    const token = headers.get("x-goog-channel-token");
    if (!channelId) return false;
    const cal = this.db
      .query<CalendarRow, [string]>("SELECT * FROM google_calendars WHERE channel_id = ?")
      .get(channelId);
    if (!cal || cal.channel_token !== token) return false;
    if (headers.get("x-goog-resource-state") !== "sync") {
      this.jobs.enqueue(SYNC_CALENDAR, cal.uid, { calendarUid: cal.uid });
    }
    return true;
  }

  /** The safety net under push: sweep every account on a timer. */
  pollAll(): void {
    for (const account of this.accounts()) this.jobs.enqueue(SYNC_ACCOUNT, account.id, { accountId: account.id });
    this.flushPending();
  }
}
