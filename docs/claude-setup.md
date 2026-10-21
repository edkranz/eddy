# Connecting Claude to Eddy

Eddy runs a remote MCP server at **`https://api.eddy.au/mcp`**. Through it, Claude reads your training state, history and preferences, and writes planned workouts. The plans appear on the app's **Today** tab.

This is the owner's doc: deploy-side setup, scheduled routines and troubleshooting. For copy-paste setup of any MCP client (claude.ai, Claude Code, ChatGPT, Cursor, VS Code, Codex, Gemini CLI and others), see the public page **https://api.eddy.au/docs/mcp** (rendered by `backend/src/web/mcp-docs.ts`). Its content lives in `backend/src/agent-setup/content.ts`, which also feeds `GET /v1/agent-setup` and the app's native "Connect an agent" screen (the empty Today row "No plan yet. Ask your agent", and **Settings → Agent → Connect an agent**). Edit the content there, then run `pnpm -C backend agent-setup:export` to refresh the iOS fixture.

There are two ways to sign in:

| Where you use Claude | How it signs in | Status |
|---|---|---|
| Claude Code on your computer, cron jobs, desktop scheduled tasks, cloud routines with a key | An Eddy API key (`eddy_…`) in the `Authorization` header | Works now |
| claude.ai (web, desktop and mobile apps) and cloud routines that use connectors | An OAuth connector. You sign in with Apple once | Needs the Apple web setup below. Until then, the sign-in page says "Sign in with Apple is not configured yet" |

## Quick start: Claude Code with an API key

1. Create a key in one of two places. Eddy shows a new key only once, and both places also have a **Copy command** button that gives you the command in step 2.
   - In the Eddy app, open **Settings → Agent → API keys** and tap **+**. Name the key (for example "Claude Code") and copy it.
   - In a browser, open **https://api.eddy.au**, click **Sign in with Apple** (use the Apple ID you use in the app), type a name and click **Create key**.
2. Add the server:

   ```bash
   claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer eddy_..."
   ```

   Add `--scope user` to make Eddy available in every project.
3. Check the connection: run `claude mcp list` and look for `eddy` marked as connected, or run `/mcp` inside Claude Code.
4. Plan a session: in Claude Code, run the slash command `/mcp__eddy__morning_plan` (you can add a date), or ask "Use Eddy to plan today's workout."

The access key written by `pnpm --filter backend bootstrap-owner` (see the README, "Installing on an iPhone") is an ordinary API key, so it also works in step 2.

To revoke a key, swipe left on it in the app and tap **Revoke**, or click **Revoke** next to it at https://api.eddy.au. Anything that uses the key stops working immediately.

The web page signs in only an Apple ID that already has an Eddy account. Sign in on the iPhone first. Its session lasts 30 days; **Sign out** ends it.

## One-time server setup for the claude.ai connector and the web key manager (owner only)

The API is deployed, the OAuth KV namespace (`eddy-api-OAUTH_KV`) exists and is bound in `backend/wrangler.jsonc`, and the D1 migrations are applied. Only the Apple web sign-in is missing. The same setup switches on both the claude.ai connector's sign-in and the key manager at https://api.eddy.au:

1. Apple Developer portal. `asc` can do the first and last steps; the middle ones need the portal web page (developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → Services IDs):
   - Create the Services ID `au.eddy.web`: `asc web service-ids create --identifier au.eddy.web --name "Eddy Web" --confirm`.
   - Turn on Sign in with Apple for it, with `au.eddy.app` as the primary App ID, so the web and the app give you the same Apple user ID.
   - Set the domain to `api.eddy.au` and the return URL to `https://api.eddy.au/oauth/apple/callback`.
   - Create a Sign in with Apple key for the primary App ID and save its `.p8` file: `asc web sign-in-keys create --name "Eddy Web SIWA" --bundle-id <au.eddy.app resource id> --output-dir ~/.eddy-secrets --confirm`. The file is `AuthKey_<KEY_ID>.p8`.
2. Add the three secrets from `backend/`. Each command reads the value from standard input, so the key never appears on screen:

   ```bash
   printf %s "<Team ID>" | npx wrangler secret put APPLE_TEAM_ID
   printf %s "<Key ID>"  | npx wrangler secret put APPLE_KEY_ID
   npx wrangler secret put APPLE_PRIVATE_KEY < ~/.eddy-secrets/AuthKey_<KEY_ID>.p8
   ```

   Secrets apply without a redeploy.
3. Check the setup:
   - `curl https://api.eddy.au/.well-known/oauth-protected-resource/mcp` returns JSON whose `resource` is `https://api.eddy.au/mcp`.
   - Opening the connector's sign-in page, or **Sign in with Apple** at https://api.eddy.au, no longer shows "Sign in with Apple is not configured yet".

## claude.ai connector

1. In claude.ai, open **Customize → Connectors**, click **+**, then **Add custom connector**.
2. Set the name to `Eddy` and the URL to `https://api.eddy.au/mcp`. Leave the OAuth client fields empty, because Eddy supports dynamic client registration.
3. Click **Connect**. Eddy's page asks whether to allow Claude. Click **Continue with Apple**, then sign in with the Apple ID you use in the app.
4. In a chat, turn on the Eddy connector and ask "Plan today's workout with Eddy." For the full planning procedure, choose the **morning_plan** prompt from the connector's prompt list.

To revoke access, remove the connector in claude.ai. Access tokens last one hour, and Claude refreshes them for up to 90 days.

## Scheduled morning plan

Every option below runs the same coaching procedure. The routine follows the **eddy-coach** skill (`skills/eddy-coach/SKILL.md`) when it is installed, and otherwise the planning procedure on the server (the `morning_plan` prompt and the `get_planning_instructions` tool). The rules live in the skill and on the server, not in the prompt, so the prompt can't drift. The source of the prompt is `docs/coach/scheduled-prompt.md`.

Paste this as the routine's prompt:

```text
Run the eddy-coach morning check-in for today. Use the Eddy connector for everything; Strava is not used. Follow the eddy-coach skill. If it isn't available, call get_planning_instructions and follow it. Write today's session into Eddy as a planned workout, or a rest plan, so it shows on the Today screen. Reply with the short output only.
```

Both the skill and the server put structured data first: the weekly schedule, exercise settings, limitations, coach tasks and equipment profiles hold what Eddy can store and check, and `coach_notes` keeps only judgement, at most 3,000 characters. `set_training_preferences` and `update_settings` return `coach_notes_warnings` for lines that belong in a structured field, and `get_planning_instructions` ends with a "Coach notes check" when the notes have such lines or reach 2,400 characters. `docs/coach/coach-notes-initial.md` is an example of lean notes.

### Updating the eddy-coach skill

The skill installed on claude.ai is a copy, so update it whenever `skills/eddy-coach/SKILL.md` changes:

1. Zip the `skills/eddy-coach` folder (the zip holds the folder, with `SKILL.md` inside).
2. In claude.ai, open **Settings → Capabilities → Skills**, remove the old **eddy-coach** skill and upload the zip.
3. Start a chat and ask "Run the eddy-coach morning check-in for today" to check the skill loads.

For Claude Code, copy the folder to `~/.claude/skills/eddy-coach/`.

### Option A: on your Mac, with the API key from `claude mcp add`

Create a **Local** routine in the Claude desktop app (**Code → Routines → New routine → Local**) and paste the routine prompt. Or use cron, with the same prompt (copy the skill to `~/.claude/skills/eddy-coach/` first, as in "Updating the eddy-coach skill" above; without it the run falls back to `get_planning_instructions`):

```cron
7 6 * * * cd ~ && /usr/local/bin/claude -p "Run the eddy-coach morning check-in for today. Use the Eddy connector for everything; Strava is not used. Follow the eddy-coach skill. If it isn't available, call get_planning_instructions and follow it. Write today's session into Eddy as a planned workout, or a rest plan, so it shows on the Today screen. Reply with the short output only." --allowedTools "mcp__eddy,Skill" >> ~/Library/Logs/eddy-morning.log 2>&1
```

### Option B: a cloud routine with the API key

1. In a repository that the routine clones (this one, for example), commit this `.mcp.json`:

   ```json
   {
     "mcpServers": {
       "eddy": {
         "type": "http",
         "url": "https://api.eddy.au/mcp",
         "headers": { "Authorization": "Bearer ${EDDY_API_KEY}" }
       }
     }
   }
   ```

2. In the routine's cloud environment, add `EDDY_API_KEY` as an API credential or environment variable.
3. Under **Network access → Custom**, allow the domain `api.eddy.au`.

### Option C: a cloud routine with the claude.ai connector (no key needed)

This option needs the Apple web setup above.

1. Add the claude.ai connector first. Cloud routines use your claude.ai connectors, not servers you added with `claude mcp add`.
2. In Claude Code, run `/schedule daily at 6:07am plan my Eddy workout`, or create the routine at claude.ai/code/routines.
3. Paste the routine prompt, and keep only the **Eddy** connector turned on.
4. Click **Run now** once. Open the run and check that it called `create_planned_workout`.
5. Open the Eddy app. The plan appears on Today with its rationale.

## What Claude can do

- **Read:**
  - `get_training_state` (recovery %, weekly sets, next targets, deload flags)
  - `get_workout_history`
  - `get_exercise_progress`
  - `search_exercises`
  - `list_routines`
  - `list_equipment_profiles`
  - `get_planned_workouts`
  - the `eddy://docs/training-science` resource
- **Write:**
  - `create_planned_workout`, `update_planned_workout` and `delete_planned_workout`. Eddy validates every plan against projected recovery, weekly volume and equipment, and returns warnings. Warnings never block a plan.
  - `create_routine` and `update_routine`
  - the coach's structured records: `set_weekly_schedule`, `set_exercise_settings`, `upsert_limitation`, `upsert_coach_task` and `set_trend_exclusion`
  - `set_training_preferences` (including `coach_notes`, the coach's judgement only)
- **Report:** `report_bug` files a bug or a feature suggestion in Eddy as a GitHub issue: when a tool errors, returns implausible data or lacks something you need (`kind: "feature"` for a suggestion).
- **Can't:** delete a plan you have already started or finished, or change a finished one. On a started plan you can change the exercises, name and rationale (the app applies the new exercises to the ones with no logged sets and keeps what the athlete logged), but not its date, kind or equipment profile. Only the app marks a plan started or done. If you discard a workout that you started from a plan, the plan goes back to "planned".

## Troubleshooting

- **401 from `/mcp`:** the key was revoked or mistyped, or the OAuth token expired. Create a new key, or reconnect the connector.
- **"Sign in with Apple is not configured yet":** the server has no Apple web secrets. Use an API key, or finish the one-time setup above.
- **"No Eddy account for this Apple ID — sign in on the iPhone first":** the web key manager never creates accounts. Sign in with Apple in the app first, or, for an account created with an access key, link Sign in with Apple in the app's Settings. Then try the web page again.
- **"exercise 'x' not found; did you mean …":** Claude used an exercise id that doesn't exist. It should retry with one of the suggested ids. The server instructions tell Claude to use only ids that `search_exercises` returned.
- **The plan was created but isn't in the app:** pull down to refresh on Today. Plans sync like any other data.
- **Two plans on the same day:** Claude created variants for different equipment profiles, with the same `variant_group`. Pick where you're training with the selector at the top of the card.
- **Photos say "Photo storage not set up yet":** R2 is not enabled on the Cloudflare account. This doesn't affect Claude. See `docs/superpowers/logs/m4.md` (Deploy).
