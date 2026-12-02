# Eddy

A personal all-in-one training app (workouts, recovery, skills, protein) with a Claude integration.
Design: [docs/superpowers/specs/2026-09-30-aio-fit-design.md](docs/superpowers/specs/2026-09-30-aio-fit-design.md).
Cross-milestone contracts: [docs/superpowers/plans/00-contracts.md](docs/superpowers/plans/00-contracts.md).

```
backend/   Cloudflare Worker (Hono, D1): REST /v1
data/      seed builders: free-exercise-db + curated muscles → backend/seed/reference.sql, ios/Eddy/Resources/reference.json
ios/       SwiftUI app (milestone 1b)
docs/      spec, plans, research
```

## Local development

Requirements: Node 26, pnpm 11 (`corepack enable`), and for iOS later, Xcode 26.2.

```bash
pnpm install                     # installs backend + data; approves the workerd/esbuild build scripts
pnpm test                        # backend (Workers runtime, local D1) + data tests
pnpm typecheck
```

Run the API locally on http://localhost:8787 with a local D1 database:

```bash
cp backend/.dev.vars.example backend/.dev.vars   # DEV_AUTH=1 and a local SESSION_SECRET
cd backend
pnpm db:migrate:local            # wrangler d1 migrations apply eddy --local
pnpm db:seed:local               # loads muscles + exercises from seed/reference.sql
pnpm dev                         # wrangler dev
```

Try it:

```bash
TOKEN=$(curl -s -X POST localhost:8787/v1/auth/dev -H 'content-type: application/json' \
  -d '{"apple_sub":"me"}' | node -pe 'JSON.parse(require("fs").readFileSync(0)).access_token')
curl -s -X POST localhost:8787/v1/sync -H "authorization: Bearer $TOKEN" \
  -H 'content-type: application/json' -d '{"cursor":0,"changes":[]}'
curl -s -X POST localhost:8787/v1/import/hevy/preview -H "authorization: Bearer $TOKEN" \
  -H 'content-type: text/csv' --data-binary @backend/test/fixtures/hevy-kg.csv
```

`/v1/auth/dev` only exists when `DEV_AUTH=1` (local and tests). It is never set in production.

## Installing on an iPhone

Put your signing team in the gitignored `ios/Config/Local.xcconfig`, then generate the project and run the `Eddy`
scheme on your iPhone from Xcode:

```
DEVELOPMENT_TEAM = <your team ID>
```

```bash
cd ios && xcodegen generate --spec project.yml && open Eddy.xcodeproj
```

**Signing in without Apple.** The sign-in screen also offers **Sign in with access key**: paste any `eddy_` key
(Settings › API keys on a signed-in device). To create the very first account without Sign in with Apple:

```bash
pnpm --filter backend bootstrap-owner --remote --out ~/eddy-access-key.txt   # --local (default) for wrangler dev
```

It refuses when the database already has a user (`--user <id>` mints another key for that user instead), writes
the key to the `--out` file (mode 0600) and prints only the path. That account shows **Link Sign in with Apple** in
Settings, so you can switch to Apple sign-in later.

### Changelog and versions

[CHANGELOG.md](CHANGELOG.md) is the source of what changed. Add a bullet under **Unreleased** with each user-visible
change (the factory's Build worker does this for its PRs). After an update the app shows that version's changes once,
and Settings › About › What's new keeps the history.

Releases happen on main. When CHANGELOG.md changes there (and after every factory merge),
[release.yml](.github/workflows/release.yml) runs `pnpm -C data changelog release auto`: Unreleased becomes the next
dated version (patch when every entry is under Fixed, minor otherwise), `ios/Eddy/Resources/changelog.json` and
`ios/Config/Version.xcconfig` (the app's `MARKETING_VERSION`) are rebuilt, and it commits them, tags `vX.Y.Z` and
publishes a GitHub Release. **Actions › Release › Run workflow** picks a major bump by hand. That commit touches `ios/`,
so Xcode Cloud's TestFlight workflow builds it. After editing CHANGELOG.md by hand run `pnpm -C data changelog build` (a
test fails when the bundled files are stale). `ios/scripts/release-testflight.sh` still releases and uploads from a Mac
(`BUMP=auto|major|minor|patch`).

### Installing with a free Apple ID

A free Apple ID ("Personal Team") cannot sign Sign in with Apple, App Groups, HealthKit background delivery or
Health Records. Add this to `ios/Config/Local.xcconfig` (with your Personal Team ID as `DEVELOPMENT_TEAM`):

```
EDDY_FREE_SIGNING = YES
```

and run `xcodegen generate` again. The build then uses the bundle IDs `au.eddy.app.dev` / `au.eddy.app.dev.widgets`,
signs with `Eddy.free.entitlements` (HealthKit only) and hides Sign in with Apple, so sign in with an access key.
Apple Health still works but syncs only while Eddy is open. Free profiles expire after 7 days: run it from Xcode
again to renew. `ios/scripts/check-signing.sh` checks both modes' bundle IDs and entitlements.

## Reference data

```bash
pnpm seed:fetch    # downloads the pinned free-exercise-db into data/sources/ (gitignored)
pnpm seed:build    # regenerates backend/seed/reference.sql, ios/Eddy/Resources/reference.json, data/version.json
```

The version only bumps when content changes, and each row keeps the version it last changed in, so
`GET /v1/reference?since=N` returns real deltas. Commit the regenerated files.

Every deploy runs `reference.sql`, so each statement is an upsert that leaves an unchanged row alone: re-running
it writes no D1 rows (D1's free tier allows 100,000 rows written a day, and `INSERT OR REPLACE` used to spend about
9,000 per deploy). After changing only the SQL emitter, `pnpm -C data emit-sql` rewrites the seed from
`reference.json` without the fetched sources.

## Deploy

```bash
cd backend
bash scripts/deploy.sh --check   # reports prerequisites and planned actions; changes nothing
EDDY_ZONE_READY=1 bash scripts/deploy.sh
```

Prerequisites (the script stops with exit code 2 and lists what is missing):

1. `pnpm exec wrangler login` (CI uses `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` secrets).
2. The `eddy.au` zone on the same Cloudflare account, for the `api.eddy.au` custom domain. Confirm with `EDDY_ZONE_READY=1`.

On first run the script creates the `eddy` D1 database (location hint `oc`), writes its ID into
`backend/wrangler.jsonc` (commit that), applies migrations, loads the seed, deploys, and sets a random
`SESSION_SECRET` if the Worker has none. CI deploys on pushes to `main` only when the repository variable
`EDDY_DEPLOY_ENABLED` is `true`.
