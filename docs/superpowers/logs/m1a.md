# M1a execution log: deviations from the plan

Plan: `docs/superpowers/plans/2026-09-30-m1a-backend-foundation.md`. Binding overrides: `01-reconciliation.md`.
Each entry: task, what differed, why.

## Task 10: equipment vocabulary gains `parallettes`

- **What differed:** `data/src/vocab.ts` `EQUIPMENT` includes `parallettes` (before `other`). Added the test
  "equipment vocabulary > includes parallettes" to `data/test/muscles.test.ts`.
- **Why:** reconciliation R2 (binding) adds it for M5's step exercises.

## Test counts

- **What differed:** data reports 40 tests (plan: 39), because of the R2 test above. Backend matches the plan: 126.

## Task 20: actionlint not run

- **What differed:** Step 2 (download actionlint 1.7.12 from GitHub releases and run it) was skipped. The workflow is
  the plan's text verbatim, which the plan reports as actionlint-clean when it was prototyped.
- **Why:** actionlint is not installed here, and downloading and running a release binary was not approved for this
  session. Run `actionlint .github/workflows/ci.yml` (e.g. `brew install actionlint`) to re-check.

## Task 20: contracts §12 lists `parallettes`

- **What differed:** item 3 of the appended §12 includes `parallettes` in the vocabulary.
- **Why:** reconciliation R2.

## Deploy (R10): done by hand, not by `deploy.sh`

- **Zone check:** `eddy.au` is active on the logged-in account (Cloudflare API, `zones?name=eddy.au`).
- **What differed:** I ran the steps one at a time instead of `deploy.sh`:
  1. `wrangler d1 create eddy --location oc`, and wrote its ID into `backend/wrangler.jsonc`
     (`d9f9f6ae-069e-4c57-8e23-a755c3b96825`).
  2. Applied the migrations remotely and loaded `seed/reference.sql` remotely.
  3. Deployed once with a temporary config that had no routes and `workers_dev: false`.
  4. `wrangler secret put SESSION_SECRET` with a fresh random 48-character value. The value was not recorded.
  5. Ran a dry-run `domains/changeset` for `api.eddy.au`: `conflicting: []`, and no other Worker owns the hostname.
  6. Ran `wrangler deploy` with the real config, which attached the `api.eddy.au` custom domain.
- **Why:**
  - In a non-TTY shell, `wrangler deploy` sets `override_existing_dns_record: true` for custom domains.
  - The OAuth token cannot read DNS records.
  - The dry run proved nothing existing would be overwritten before the domain was attached.
  - `deploy.sh` would also have set a 64-character secret, but the task asked for 48 characters.
- **Smoke test:**
  - `GET https://api.eddy.au/v1/reference` returns 401 `unauthorized`.
  - `/v1/health` returns `{"ok":true}`.
  - `POST /v1/auth/dev` returns 404, which shows `DEV_AUTH` is not set in production.
