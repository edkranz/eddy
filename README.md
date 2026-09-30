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

## Reference data

```bash
pnpm seed:fetch    # downloads the pinned free-exercise-db into data/sources/ (gitignored)
pnpm seed:build    # regenerates backend/seed/reference.sql, ios/Eddy/Resources/reference.json, data/version.json
```

The version only bumps when content changes, and each row keeps the version it last changed in, so
`GET /v1/reference?since=N` returns real deltas. Commit the regenerated files.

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
