# Operations

Host: Hetzner main (`ssh Hetzner-main`). The Spindle stack lives in
`/opt/spindle` and in the compose project `spindle`.

**Other stacks on this host (Kantara and anything else) are not part of this
project. Never stop, prune, rebuild or edit them.** Use
`docker compose -p spindle …` or the `spindle-*` container names, never a
global `docker system prune`.

```
/opt/spindle/.env             secrets (600). Template: infra/hetzner/env.example
/opt/spindle/cloudflared/     tunnel credentials + config.yml
/opt/spindle/repo/            checkout used by deploy.sh
/opt/spindle/backups/         nightly-ish DB copies made by each deploy (last 14)
volume spindle-data           /data: spindle.db + receipts/
volumes accountant-desk-*     WhatsApp session for the desk
```

## Deploy

A push to `main` that touches `services/`, `packages/contracts/` or
`infra/hetzner/` runs `.github/workflows/deploy.yml`. It runs the tests, then
runs `infra/hetzner/deploy.sh` over SSH. The script backs up the DB, builds,
runs `up -d`, and waits on `/health`.

To deploy by hand on the host:

```bash
sudo /opt/spindle/repo/infra/hetzner/deploy.sh
```

## Public hostname

The DNS record in the **kantara.co.il** zone must be:

```
spindle  CNAME  1ce0f454-bed5-4a70-b109-a99037428b43.cfargotunnel.com  (proxied)
```

Check it with `curl https://spindle.kantara.co.il/health`, which returns
`{"ok":true,…}`.

## Pair a phone

On the host:

```bash
curl -s -X POST -H "Authorization: Bearer $(sudo grep ^SPINDLE_ADMIN_TOKEN= /opt/spindle/.env | cut -d= -f2-)" http://127.0.0.1:8090/v1/admin/pair
```

Then on the phone, open Account → Sync & calendars and enter the six-digit
code. Codes expire after 15 minutes and work once.

## Add the MCP server to a Claude session

Issue a token on the host:

```bash
curl -s -X POST -H "Authorization: Bearer $ADMIN" -H 'Content-Type: application/json' \
  -d '{"name":"claude","scope":"mcp"}' http://127.0.0.1:8090/v1/admin/tokens
```

Then add it in the session:

```bash
claude mcp add --transport http spindle https://spindle.kantara.co.il/mcp --header "Authorization: Bearer spn_m_…"
```

Tools:

- `list_lookups`, `list_expenses`, `month_summary`
- `create_expense`, `update_expense`, `delete_expense`, `create_income`
- `send_to_accountant`, `accountant_status`
- `list_calendars`, `set_default_calendar`
- `list_events`, `create_event`, `update_event`, `delete_event`
- `reconcile_bank`, `map_bank_account`, `import_bank_lines`, `ignore_bank_line`

To revoke a token: `GET /v1/admin/tokens` lists them, and
`DELETE /v1/admin/tokens/:id` revokes one.

## Google Calendar

1. Google Cloud console:
   - Create an OAuth client of type **Web application**.
   - Set the authorized redirect URI to
     `https://spindle.kantara.co.il/v1/google/callback`.
   - Enable the **Google Calendar API**.
   - Add the scopes `calendar` and `userinfo.email`.
   - While the app is in testing, add each of your Google accounts as a
     test user.
2. Put `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` in `/opt/spindle/.env`,
   then run `docker compose -p spindle -f /opt/spindle/repo/infra/hetzner/docker-compose.yml up -d api`.
3. On the phone, open Sync & calendars → Google Calendar → **Connect**, once
   per account. Sign-in happens on Google's own page in the browser.
4. Under **New events go to**, pick the default calendar.

## Accountant desk (WhatsApp)

- If the Sync screen says "WhatsApp not connected", tap **Show QR** and scan
  it from WhatsApp → Linked devices on the sending phone.
- Or watch the QR in the logs: `docker logs -f spindle-desk`.
- Check what is waiting or failed with `GET /v1/accountant/status` or the MCP
  tool `accountant_status`.
- `POST /v1/accountant/retry` requeues failed deliveries.

`DESK_ENV=prod` sends to the accountant. `dev` sends to the test number.

## Bank lines

The scrapers run on the Mac and write to `~/Projects/bank-export/exports/`.
Push the per-card files (`*-max.csv`, `*-isracard.csv`) and the Bit sheet:

```bash
SPINDLE_TOKEN=spn_d_… bun tools/bank-push.ts ~/Projects/bank-export/exports/2026-1*-max.csv ~/Projects/bank-export/exports/2026-1*-isracard.csv --bit bit.csv
```

Then, from a Claude session with the MCP:

1. `map_bank_account`:
   - `Max:3512` → its payment method;
   - `Isracard:1609` → Debit Card One Zero;
   - `Bit` → the Bit account;
   - `Bit:bank` → the bank account Bit pays out to.
2. `reconcile_bank` links lines to slips that already exist.
3. `import_bank_lines` turns the rest into slips, income and transfers. Use
   `ignore_bank_line` for anything that should never become one.

## Backups and restore

Each deploy writes `/opt/spindle/backups/spindle-<time>.db` (`VACUUM INTO`).
Receipt files live in the `spindle-data` volume, under `/data/receipts`.

To restore: stop the api, copy the backup over `/data/spindle.db` in the
volume, then start the api again. Then re-pair each phone (Sync screen →
Unpair, then pair with a new code). Pairing resets the phone's cursor, so it
pulls the restored log from the start, and its next push fills in anything
newer that the phone holds.
