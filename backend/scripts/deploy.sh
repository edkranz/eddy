#!/usr/bin/env bash
# Deploys the Eddy API to Cloudflare (D1 migrations + reference seed + Worker).
#
# Usage: bash scripts/deploy.sh [--check]
#   --check   report prerequisites and planned actions only; change nothing.
#
# Prerequisites (contracts §11). When one is missing the script lists it and exits 2 without changing anything:
#   1. Wrangler is logged in (`pnpm exec wrangler login`), or CLOUDFLARE_API_TOKEN (+ CLOUDFLARE_ACCOUNT_ID) is set.
#   2. The eddy.au zone is on the same Cloudflare account. Wrangler cannot check this, so confirm it with EDDY_ZONE_READY=1.
set -euo pipefail
cd "$(dirname "$0")/.."

CHECK_ONLY=0
[[ "${1:-}" == "--check" ]] && CHECK_ONLY=1
wr() { pnpm exec wrangler "$@"; }
PLACEHOLDER=00000000-0000-0000-0000-000000000000

missing=()
if ! wr whoami >/dev/null 2>&1; then
  missing+=("Cloudflare login: run 'pnpm exec wrangler login' (CI: set CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID)")
fi
if [[ "${EDDY_ZONE_READY:-}" != "1" ]]; then
  missing+=("Custom domain: add the eddy.au zone to this Cloudflare account, then re-run with EDDY_ZONE_READY=1")
fi
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "Deploy prerequisites missing (nothing was changed):"
  printf '  - %s\n' "${missing[@]}"
  exit 2
fi

current_id=$(grep -o '"database_id": *"[^"]*"' wrangler.jsonc | sed 's/.*"\([^"]*\)"$/\1/')
if [[ "$current_id" == "$PLACEHOLDER" ]]; then
  existing=$(wr d1 list --json 2>/dev/null | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const db=JSON.parse(s).find(d=>d.name==="eddy");process.stdout.write(db?db.uuid:"")})')
  if [[ -z "$existing" ]]; then
    if [[ $CHECK_ONLY == 1 ]]; then
      echo "Would run: wrangler d1 create eddy --location oc, then write its ID into wrangler.jsonc"
    else
      wr d1 create eddy --location oc
      existing=$(wr d1 list --json | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>process.stdout.write(JSON.parse(s).find(d=>d.name==="eddy").uuid))')
    fi
  fi
  if [[ -n "$existing" && $CHECK_ONLY == 0 ]]; then
    sed -i.bak "s/$PLACEHOLDER/$existing/" wrangler.jsonc && rm wrangler.jsonc.bak
    echo "wrangler.jsonc now points at D1 database $existing. Commit this change."
  elif [[ -n "$existing" ]]; then
    echo "Would write existing D1 database ID $existing into wrangler.jsonc"
  fi
else
  echo "D1 database: $current_id"
fi

if [[ $CHECK_ONLY == 1 ]]; then
  wr queues list 2>/dev/null | grep -q eddy-snapshots || echo "Would run: wrangler queues create eddy-snapshots"
  echo "Would run: d1 migrations apply eddy --remote; d1 execute eddy --remote --file seed/reference.sql; deploy;"
  echo "           and set SESSION_SECRET if the Worker has none."
  exit 0
fi

wr d1 migrations apply eddy --remote
# Upserts that skip unchanged rows (data/src/sql.ts): an unchanged seed writes no D1 rows.
wr d1 execute eddy --remote --file seed/reference.sql
# The nightly snapshot queue (wrangler.jsonc `queues`) must exist before the deploy that binds it.
wr queues list 2>/dev/null | grep -q eddy-snapshots || wr queues create eddy-snapshots
wr deploy
if ! wr secret list --format json 2>/dev/null | grep -q '"SESSION_SECRET"'; then
  echo "Setting a random SESSION_SECRET (first deploy)."
  openssl rand -base64 48 | tr -d '\n' | wr secret put SESSION_SECRET
fi
echo "Deployed. Check: curl https://api.eddy.au/v1/health"
