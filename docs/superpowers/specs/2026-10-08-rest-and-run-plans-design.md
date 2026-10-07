# Rest days and planned runs: design

Date: 2026-10-08 · Status: draft for review · Owner: Ed

## 1. Why

Claude can only plan strength sessions: a plan is a list of exercises.
- When the coaching skill prescribes rest, it has nowhere to write it, so Today shows "No plan yet".
- Runs reach Eddy only as Apple Health imports. Claude can't plan one, and the app never ties a run back to a plan.

Ed wants Claude to say "today is a rest day" or "easy 8 km this morning, push this evening", and to have the app show it and track it.

## 2. Decisions (from brainstorming, 2026-10-08)

- **New kinds:** **rest** and **run** (engine/conditioning and other activities are out of scope for now).
- **Model:** one plans table with a **`kind`** column (`strength` | `run` | `rest`), so runs and rest days inherit sync, start time, reminders, status, variant groups and multiple plans per day.
- **Run completion:** **auto-matched from Apple Health** runs, with a manual "Mark done" and an "Unlink" fallback.
- **GTG on rest days:** a **user setting** (`gtg.pause_on_rest_days`, default **off**, so prompts continue). Claude doesn't decide this per day.
- **Today:** shows every plan of the day as its own card, ordered by start time.

## 3. Data model

### 3.1 `planned_workouts` (migration `0016_plan_kinds.sql`)

```sql
ALTER TABLE planned_workouts ADD COLUMN kind TEXT NOT NULL DEFAULT 'strength';   -- strength|run|rest
ALTER TABLE planned_workouts ADD COLUMN activity_id TEXT;                        -- run: matched activities.id, NULL = none
ALTER TABLE planned_workouts ADD COLUMN match_locked INTEGER NOT NULL DEFAULT 0; -- 1 = user unlinked or linked by hand; auto-match leaves it alone
```

- `doc` stays a JSON column, and its shape depends on `kind`. Strength docs are unchanged (`TemplateDoc`).
- **Old clients:** app builds before this change decode every plan's `doc` as a `TemplateDoc`, which needs at least one block, so a run or rest plan would fail to decode on them. The sync contract version therefore moves to **4**. Pulls for clients reporting a version below 4 leave out `run` and `rest` plans. Strength plans default to `kind = 'strength'` and behave exactly as before for every client.

### 3.2 Run doc (`RunDoc`, zod + Swift)

```jsonc
{
  "v": 1,
  "type": "easy",              // easy | recovery | tempo | intervals | long | race
  "distance_km": 8,            // optional, 0.1–100
  "duration_min": 45,          // optional, 1–600
  "pace": { "from": "5:15", "to": "5:30" },   // optional, min:sec per km, from ≤ to; mutually exclusive with hr_zone
  "hr_zone": 2,                // optional, 1–5
  "description": "6 × 800 m @ 5k pace, 2 min jog",  // optional, ≤ 500 chars
  "notes": "Flat route"        // optional, ≤ 500 chars
}
```
Valid only if it has at least one of `distance_km`, `duration_min` or `description`.

### 3.3 Rest doc (`RestDoc`)

```jsonc
{ "v": 1, "note": "Walk 30 min, mobility optional" }   // note optional, ≤ 300 chars
```

### 3.4 Rules (server-side validation, plus engine warnings)

- **Exclusive rest:** a `rest` plan can't share its date with another non-deleted, non-skipped plan of any kind.
  - Creating one on a date with sessions fails with `409 rest_conflict`, which lists the other plans.
  - Creating a session on a rest date fails the same way.
  - Claude resolves it by updating or deleting one of them.
- **Runs:**
  - may have `start_time` and `remind_before_min` like any plan;
  - may share a date with strength plans and other runs;
  - can't be in a variant group (variants are location alternatives for strength sessions).
- **New engine warning `run_leg_spacing`:** a hard run (`tempo`, `intervals`, `long` or `race`) planned within 24 h of a planned or completed heavy leg session, measured by planned start times (`planStartEpoch`, falling back to `preferred_training_time`). Its message gives the gap in hours. This turns the existing rule in the instructions ("keep hard or long runs at least 6 h, ideally 24 h, away from heavy leg sessions") into a real warning.
- **Load projection:** runs and rest days aren't strength sessions, so the recovery and plan-validation engine ignores them, as it does today. Imported runs keep counting toward recovery as they do now.
  - Future work: project a *planned* run's leg load into `under_recovered` checks for the days after it.

### 3.5 Run matching (server, during sync apply)

When `activities` rows of type `run` are applied (pushed by the phone's Health import) and are not duplicates (§ existing duplicate detection):
1. Find the user's planned runs on the activity's local date (settings time zone) where `status IN ('planned','started')`, `activity_id IS NULL` and `match_locked = 0`.
2. Pick the one whose planned start (`planStartEpoch`; untimed plans count as noon local) is nearest the activity's `started_at`. A tie goes to the earlier-created plan.
3. Set `activity_id` and `status = 'done'`, and bump `server_seq` so the phone pulls the change.

Edge cases:
- **A matched activity is later deleted or marked a duplicate:** the plan returns to `planned` with `activity_id = NULL`, unless `match_locked`.
- **User actions:**
  - **"Unlink":** sets `activity_id = NULL`, `match_locked = 1`, `status = 'planned'`.
  - **"Mark done" with no match:** `status = 'done'`, `match_locked = 1`.
  - **"Link to…"**, picking a run from that day: sets `activity_id` and `match_locked = 1`.
- **Order of arrival:** matching runs whichever arrives last, plan or activity. Creating or updating a planned run also tries to match it against existing runs on that date.

## 4. Claude (MCP) and the coaching skill

**`create_planned_workout` / `update_planned_workout`:**
- Gain `kind` (default `strength`).
- For `run`, a `run` object in RunDoc's fields; for `rest`, a `rest` object with `note`.
- `items` (exercises) are required only for `strength`.
- Responses include `kind`, the doc, `starts_at`/`remind_at` as today, and the warnings.
- `409 rest_conflict` errors explain the fix.

**Reads:**
- **`get_planned_workouts`:** returns `kind`. For matched runs it adds `actual: { activity_id, distance_km, duration_min, pace_min_per_km, hr_avg }`, computed from the activity.
- **`get_training_state`:** its `upcoming` lists runs and rest days by kind.

**`SERVER_INSTRUCTIONS` and the morning-plan instructions:**
- Write rest days explicitly. Don't leave a day empty.
- Plan runs with `kind: "run"`.
- Check `run_leg_spacing`.
- Review last week's planned vs actual runs.

**Skill (`skills/eddy-coach/SKILL.md`):**
- The same changes.
- §"Three or more days without a real rest day: prescribe rest" now writes a `rest` plan.
- Coach notes can hold a weekly run template.

## 5. App

**Today** lists the day's plans as cards, in start-time order (untimed last). Strength cards are unchanged.
- **Rest card:**
  - title "Rest", Claude's note, and an `EddyStatusTag` "Rest" (outlined);
  - no Start, no Skip, no reminder;
  - if `gtg.pause_on_rest_days` is on, a line "GTG paused today".
- **Run card:**
  - **Planned:**
    - the type as the title ("Easy run", "Intervals"), targets on one line (`8 km · 45 min · 5:15–5:30/km` or `Zone 2`), then the description and notes;
    - the start time and reminder as on strength cards;
    - actions: **Mark done** and **Skip**, plus an overflow menu with **Link to a run…** when unmatched Health runs exist that day. There's no Start.
  - **Matched:**
    - a green ✓ Done tag;
    - "Planned 8 km · 45 min → Ran 8.2 km · 42:10 · 5:08/km". Each actual figure is shown next to its target, never coloured;
    - **Unlink** in the menu.
- **"Plan ready" notification:** covers rest days and runs, e.g. "Tomorrow: Rest day" or "Tomorrow: Easy run 8 km at 06:30".
- **Reminders:** runs get reminders like other plans, with no Start action (a day-before style category: In N min and Skip). Rest days get none.
- **GTG:**
  - Runs don't create GTG holds (holds are about the same muscles; running isn't in the GTG muscle set). Revisit if a GTG program trains legs.
  - With `gtg.pause_on_rest_days` on, the day's GTG prompts, snoozes and the GTG day Live Activity are suppressed on rest dates. Programs and logging stay available.
- **History calendar and This week:** a run marker (●) and a rest marker (–) on planned days. Matched runs show as done.
- **Settings › Notifications › GTG:** a "Pause on rest days" toggle, synced, default off.
- **Live Activity:** none for runs.

## 6. Sync and contracts

- The `planned_workouts` sync columns gain `kind`, `activity_id` and `match_locked`. iOS `PlannedWorkout` gets matching properties.
- `kind`, `doc` and `match_locked` can be written by clients. `activity_id` can only be written by user actions (link/unlink), sent as a normal sync push and validated: the activity must exist, be the user's, be a run, and fall on the plan's date.
- Sync contract version 4 (§3.1): pulls filter `run`/`rest` plans for clients reporting < 4.
- `00-contracts.md` gains these columns and the RunDoc/RestDoc shapes. `NotificationPrefs` gains `gtg.pause_on_rest_days` (backend zod + iOS, unknown-key preserving).

## 7. Testing

**Backend:**
- RunDoc/RestDoc validation, including boundaries and "needs a target".
- Rest exclusivity, both directions.
- Runs can't join variant groups.
- MCP create, update and get for each kind, including `actual`.
- `run_leg_spacing` at 23 h vs 25 h, and with untimed plans.
- Matching:
  - nearest start, ties, two runs on one day;
  - activity first vs plan first;
  - duplicate activities ignored;
  - a deleted activity unmatches the plan;
  - `match_locked` respected;
  - link/unlink validation;
  - user scoping.
- Old-client filtering by contract version.
- Migration on existing data: every row's `kind` is `strength`.

**iOS:**
- PlannedWorkout decoding per kind.
- Today ordering and cards per kind.
- Run card planned vs matched formatting (pace math, units).
- Mark done, link and unlink.
- GTG pause on rest days: prompts, snoozes and the activity suppressed; the setting off by default.
- Plan-ready and reminder copy per kind.
- Lock-screen budget tests are unaffected.

## 8. Out of scope (later)

- Engine/conditioning and other activity kinds.
- Structured interval blocks and Watch workouts.
- Planned-run load in recovery projections.
- Pushing runs to Strava.
