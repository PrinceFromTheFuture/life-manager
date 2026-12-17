# Architecture

```
 phone (Flutter, SQLite)          Claude session (MCP client)        bank scrapers (this Mac)
        │  push/pull                     │  /mcp                           │  tools/bank-push.ts
        ▼                                ▼                                 ▼
 ┌──────────────────────── services/api (Bun + SQLite) ─────────────────────────┐
 │ records (sync log) · receipts (files) · jobs (durable queue) · tokens         │
 │ Google Calendar engine · accountant delivery · bank inbox · MCP server        │
 └─────────────┬───────────────────────────────┬─────────────────────────────────┘
               │ OAuth + REST + push channels  │ http://desk:5555 (private network)
               ▼                               ▼
        Google Calendar (N accounts)    services/desk (WhatsApp Web) → accountant
```

Everything runs on the Hetzner host as its own compose project, `spindle`.
It has its own network, volumes and Cloudflare Tunnel, and it shares nothing
with the other stacks on that host. The API listens on `127.0.0.1:8090` only.
The public way in is the tunnel, at `https://spindle.kantara.co.il`.

## Sync model

Every synced thing is a **record**: `(entity, uid, data, deleted, updatedAt,
seq, origin)`.

- `updatedAt` is the author's clock. A push older than the stored record is
  refused as *stale*, and the client gets the current copy back, so the
  last writer wins.
- `seq` is the server's order. Pull is `since=<cursor>` and pages by `seq`.
- Server-owned fields (Google ids and etags, accountant delivery state, a
  slip's `transmittedAt`) are merged back on every device or MCP push. A
  client can't erase them by sending an older shape.
- Bookkeeping the server does itself (writing a Google id back, for example)
  keeps `updatedAt` and bumps `seq`. Devices receive it, and it never beats a
  real edit.

Entities: `category, account, payment_method, expense, income, transfer,
calendar, calendar_event, setting`. Their shapes are in `packages/contracts`.

### On the phone

`apps/mobile/lib/core/sync` holds the engine, and each mini-app brings
adapters (`apps/*/data/sync`).

- **Change detection is a snapshot diff.** Each adapter returns its rows in
  the record shape. The engine fingerprints them (SHA-1 of canonical JSON) and
  compares the result with `sync_links.hash`. The repositories were not
  changed to track dirtiness, so nothing can forget to mark a row.
- **Push before pull.** Local edits reach the server before remote ones are
  applied. A record that comes back with the same hash as the local row is an
  echo and is skipped.
- **Writes go through the repositories.** A slip from MCP or a bank import
  posts its ledger line and feed row exactly as one typed on the phone would.
- **Receipt photos** are uploaded before their slip (`PUT /v1/receipts/:uid`),
  once per photo. Slips with photos made elsewhere are downloaded on arrival.
- **Calendar:**
  - A one-off block is one Google event.
  - A routine is one recurring Google event, an RRULE marked
    `deviceSeries: true`. Google's expanded instances of it are flagged and
    skipped, because the phone draws routines itself.
  - Recurring events made elsewhere arrive already expanded, as plain blocks.
  - Each block or routine has a `calendar_uid`. Null means the default
    calendar.
- **Triggers:**
  - in the foreground: on launch, on resume, 4 s after any write, and every
    2 min;
  - in the background: WorkManager runs a periodic job (15 min) plus a
    one-off "catch-up" job left behind whenever the app is backgrounded. Both
    need a network connection, so changes made offline go up when the
    connection returns.

## Google Calendar

- **Accounts.** Any number of Google accounts can connect. OAuth runs offline
  with `prompt=consent select_account`. Refresh tokens are sealed with
  AES-256-GCM under `SPINDLE_SECRET_KEY`.
- **Reading.** Each calendar is read with `events.list` and a sync token
  (`singleEvents=true`, `showDeleted`, 180 days back). A `410` triggers a full
  resync.
- **Freshness.** Push channels (`events.watch`) call
  `/v1/google/webhook`. A 3-minute poll is the safety net if a channel is
  missed or expires.
- **Writing.** Writes are queued jobs.
  - Updates use `If-Match` etags. On a `412` the later edit wins.
  - A move within one account uses `events.move`. A move to another account
    recreates the event there and deletes the original.
- **Default calendar.** New events go to the `default_calendar` setting.
  The default is chosen on the phone (Sync screen) or over MCP
  (`set_default_calendar`).
- **Backlog.** Events saved before any account was connected are written as
  soon as one is (`flushPending`).

## Accountant delivery

- **When.** An expense that is `isBusiness` and not yet sent is queued
  (`accountant.deliver`) as soon as it is saved, from any source: the phone,
  MCP, or a bank import.
- **Photo.** If the slip has a photo, the photo is sent. A slip saved with no
  photo still counts as a deduction: the server renders a bilingual "manual
  record" PNG instead.
- **Waiting for the upload.** A business slip whose photo is still uploading
  waits up to `RECEIPT_GRACE_MINUTES` (240) before falling back to the manual
  record.
- **Confirmation.** The desk is called with `?wait=1`, so the server records
  a send only after WhatsApp confirms it. Failures retry with exponential
  backoff (30 s up to 2 h, 12 attempts) and are listed by
  `accountant_status`.

## Bank inbox

The scrapers run on the Mac. `tools/bank-push.ts` sends the scraped rows, and
never the bank credentials. Rows are staged in `bank_transactions`, keyed by
`provider:account:identifier`. From there:

- **`reconcile_bank`** links each line to an existing slip with the same
  amount within ±3 days, on the mapped payment method.
- **`import_bank_lines`** promotes lines that have no slip:
  - charges become expenses;
  - refunds and Bit receipts become income;
  - Bit → bank becomes a transfer.

The mapping comes from the `bank_mapping` setting. Its keys are
`Max:3512`, `Isracard:1609`, `Bit` and `Bit:bank`.

## Auth

| Who | Credential | Scope |
| --- | --- | --- |
| Operator | `SPINDLE_ADMIN_TOKEN` (env) | everything, `/v1/admin/*` |
| Phone | device token from a 6-digit pairing code | sync, receipts, Google, accountant |
| Claude / MCP | `spn_m_…` token | `/mcp` |

Only SHA-256 hashes of tokens are stored. The Google connect link is a
one-time URL with a signed state, so no token ever rides in a URL.
