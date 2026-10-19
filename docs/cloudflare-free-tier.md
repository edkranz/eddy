# Cloudflare free tier: the limits Eddy depends on

Eddy runs on Workers Free. Personal use fits comfortably; this note is for deciding when inviting more people means
moving to Workers Paid ($5 USD a month minimum). Limits checked 2026-10-19 (#1 - Cloudflare free tier).

## Limits

| Limit (Workers Free) | Value | Source |
|---|---|---|
| CPU | 10 ms per invocation (HTTP, Cron Triggers, queue consumers) | https://developers.cloudflare.com/workers/platform/pricing/ |
| Subrequests | 50 per invocation | https://developers.cloudflare.com/workers/platform/limits/ |
| Requests | 100,000 a day, reset at 00:00 UTC (error 1027 past it) | https://developers.cloudflare.com/workers/platform/limits/ |
| Cron Triggers | 5 per account, shared with strava-gateway (Eddy uses 2) | https://developers.cloudflare.com/workers/platform/limits/ |
| D1 queries | 50 per invocation | https://developers.cloudflare.com/d1/platform/limits/ |
| D1 rows | 5M read and 100k written a day; queries fail until 00:00 UTC past either | https://developers.cloudflare.com/d1/platform/pricing/ |
| D1 storage | 500 MB per database, 5 GB per account | https://developers.cloudflare.com/d1/platform/limits/ |
| KV | 100k reads and 1,000 writes a day, 1 GB stored | https://developers.cloudflare.com/workers/platform/pricing/ |
| R2 | 10 GB-month, 1M Class A and 10M Class B operations a month (not enabled yet) | https://developers.cloudflare.com/r2/pricing/ |
| Queues | On Free since 2026-02-04: 10,000 operations a day (write, read, delete each count), 24 h retention | https://developers.cloudflare.com/changelog/2026-02-04-queues-free-plan/ , https://developers.cloudflare.com/queues/platform/pricing/ |

## How Eddy fits

- **The 15-minute cron** (`src/cron.ts`) spends at most `QUARTER_HOUR_QUERY_BUDGET` = 48 D1 queries: the Strava sweep's
  `CRON_QUERY_BUDGET` = 44 (the GTG enqueue, two claims and `CRON_BATCH` rows), then the account purges, bug reports
  and import followups, each only when its whole budget is left.
- **The nightly snapshot** (`src/cron/snapshots.ts`): the 17:00 UTC cron makes one D1 query and queues one message
  per user (`SNAPSHOT_SEND_BATCH` = 100 per send). The queue consumer takes one message at a time (`max_batch_size` 1),
  so each invocation runs the engine for one user: about 17 D1 queries (`SNAPSHOT_QUERY_BUDGET` = 40) and about 5 ms
  of CPU. A failure retries after `SNAPSHOT_RETRY_DELAY_S` = 300 s, up to 3 times.
- **Queue operations:** about 3 per user a night (write, read, delete), so 10,000 a day covers roughly 3,000 users.
- **Training state on demand** (`GET /v1/training-state`, MCP `get_training_state`) runs the same load and engine per
  request, inside the request's own 50 queries and 10 ms.

## When to move to Workers Paid

Any of these is the signal:

- "Exceeded CPU" errors in Workers observability (the engine on a long history, or a slow day for the platform).
- More than about 50k requests a day (half the daily limit).
- More than 2.5M D1 rows read a day (half), or a database over 400 MB.
- More than 500 KV writes a day (OAuth grants and tokens).
- A need for more than 10 GB of R2 (progress photos, once R2 is enabled).
- Snapshot messages expiring past the 24 h retention (the consumer falling behind a growing user list).
