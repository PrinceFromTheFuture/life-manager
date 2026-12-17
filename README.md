# Spindle

A personal life app (receipts and money, calendar, gym, groceries) and the
small services around it.

```
apps/mobile          Flutter app (Android), package com.amirw.shopping_list
services/api         Sync API + MCP server (Bun, SQLite)
services/desk        WhatsApp desk that delivers business receipts to the accountant
packages/contracts   The sync record shapes shared by all of the above
infra/hetzner        Compose stack, tunnel config and deploy script for the server
tools                Operator CLIs (bank import)
```

See `docs/ARCHITECTURE.md` for how sync, Google Calendar, MCP and accountant
delivery fit together, and `docs/OPERATIONS.md` for running it.
