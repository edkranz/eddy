# Plan reconciliation (binding for every executor)

The ten milestone plans were written in parallel against `00-contracts.md`. The M1 plans were prototyped and verified on this machine. The later plans could not see M1's actual code, so they contain assumed names. **Where a later plan conflicts with this file, or with code that already exists, this file and the existing code win.** Before each task:

- **Assumed names:** grep the real names from the code, then adapt the plan's call sites.
- **Contracts file:** apply the plan's edits to `00-contracts.md` in the order the tasks run.

## R1. iOS sync identity (from M1b)

- `SyncRecord` identifies rows by **`syncId: String`**, not `id: UUID`, because `Exercise` is both a reference model and a synced model.
- The protocol also has `createdAt` and `fetchDirty(in:)`.
- Every later iOS model must conform using M1b's actual protocol in `ios/Eddy/Core/Sync/SyncRecord.swift`. Keep `id: UUID` as a property where a plan uses it, and derive `syncId` from it.

## R2. Equipment vocabulary (from M1a)

The vocabulary is:

```
barbell, ez_bar, dumbbell, kettlebell, cable, machine, bands, medicine_ball, exercise_ball,
foam_roller, bench, pull_up_bar, dip_bars, rings, parallettes, other
```

- `[]` means body weight only. `parallettes` is **added** here for M5; add it to M1a's `EQUIPMENT` constant.
- The M5 and M7 JSON data use free-exercise-db strings. Normalise them when you write the files:

  | M5/M7 string | Normalised value |
  |---|---|
  | `"body only"` | `[]` (remove the entry) |
  | `"pull-up bar"` | `pull_up_bar` |
  | `"dip bars"` | `dip_bars` |

- The data build's validation must reject any string outside the vocabulary.

## R3. MCP server shape (from M4)

- There is **no `McpAgent` and no Durable Object.** M4 uses the stateless `createMcpHandler` (`agents/mcp/server`) with `@modelcontextprotocol/server` **v2**.
- Tool groups keep the `register<Group>Tools(server: McpServer, ctx: ToolContext)` shape used by the M5, M6, M8 and M9 plans. Register them by **appending to `MCP_REGISTRARS` in `backend/src/mcp/registry.ts`**, never by editing `EddyMcp.init()`.
- Import `McpServer` from the package M4 actually installed. Adapt `registerTool` call signatures to the v2 SDK API used in M4's tool files, and copy the pattern from an existing M4 tool.
- MCP test helpers: reuse M4's test client helper. Don't create a new one.

## R4. MuscleMap region IDs

M1a seeds bare IDs such as `"deltoids"`. **M3 Task (MuscleMap mapping) rewrites them** to the verified `"<front|back>:<raw>"` format. That is intended: M3's mapping is authoritative from then on.

## R5. Skill unlock criterion (M5)

- A set meets a reps or hold criterion when it **reaches the target, whatever its RIR**.
- `max_rir` in criteria is informational only: the app shows it as coaching advice. It must **not** exclude easier sets from unlocking.
- Change M5's engine and tests to match.

## R6. Plan validation (M4, M8)

- `validatePlan` must **not** include the candidate plan's own sets in `ctx.events`. Other planned sessions before the candidate date are included.
- M8's `gtg_fatigue` warning is skipped for a muscle that already has an `under_recovered` warning in the same result, to avoid duplicates.

## R7. SwiftData file protection (M1b, M8)

- The SwiftData store must use **`completeUntilFirstUserAuthentication`** protection, which is the iOS default for app containers. It must never use `complete`, so that GTG notification actions can write while the phone is locked.
- If M1b sets an explicit protection class, change it.

## R8. Test tooling versions

- Keep M1a's verified pins: `vitest ~3.2.4` and `@cloudflare/vitest-pool-workers 0.12.21`, with `compatibility_date 2026-03-01`.
- Upgrade to Vitest 4 and the current pool only if a later milestone's dependency (for example `agents` or the MCP SDK) fails under them. Do it as a separate task: update `compatibility_date` and fix config breakages, and record the change here.
- **M4 result:** `agents@0.24.0`, `@modelcontextprotocol/server@2.0.0`/`client@2.0.0` and `@cloudflare/workers-oauth-provider@1.2.1` run under these pins, so no upgrade was made.

## R9. Shared curated data files

- M5 and M7 both append to `data/curated/exercises-extra.json`.
- M7 must check for ID clashes with M5's step exercises. Where the same stretch already exists as a flexibility-step exercise, reuse it rather than adding a duplicate.

## R10. Actions that need the user

- **M9 AFCD:** ask the user before passing `--accept-afcd-licence`, because that flag accepts the FSANZ licence. Until they answer, use the committed test fixture.
- **Deploy (M1a Task 20+):** first `wrangler deploy` and custom-domain creation on `eddy.au`. These are the user's own account and domain, and the user said "build everything", so go ahead: first check that the zone exists (`wrangler` / the API). If it doesn't, report it. Do not change existing DNS records on the zone.
- **Apple Developer portal** steps (contracts §11) are always the user's to do.

## R11. Screens edited by later plans

- M2, M3, M6, M7, M8 and M9 edit screens that M1b creates, such as Today, Settings, the live workout and History.
- Before editing, open the real file and find the matching view. Insert the plan's view or modifier at the equivalent spot.
- Do not recreate screens that already exist.
