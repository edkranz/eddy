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

- `doc` stays a JSON column, and its shape depends on `kind`. Strength docs are unchanged (`TemplateDoc`). `RunDoc` and `RestDoc` are strict: a doc with any other key (such as a TemplateDoc's `blocks`) is neither.
- **Old clients:** app builds before this change decode every plan's `doc` as a `TemplateDoc`, which needs at least one block, so a run or rest plan would fail to decode on them. The sync contract version therefore moves to **4**. Pulls for clients reporting a version below 4 leave out `run` and `rest` plans. Strength plans default to `kind = 'strength'` and behave exactly as before for every client.
  - Such a client can still hold a stale strength copy of a plan that Claude later turned into a run or rest day. A push from a client below 4 that touches a stored `run` or `rest` plan is rejected: `invalid_doc` when it carries a doc that doesn't fit the stored kind, otherwise `invalid_kind` (status changes and deletes included).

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
  - **On sync** a pushed plan row is rejected with `rest_conflict` when it becomes live (new, restored from skipped, undeleted, or moved to another date or kind) on a date with another live plan and one of the two is a rest plan. Other rows of the same push count as they will be after it, so a push that deletes the rest day and restores the session is accepted. Edits to a plan that was already live on its date are always accepted, so the phone's offline changes are never stranded.
- **Runs:**
  - may have `start_time` and `remind_before_min` like any plan;
  - may share a date with strength plans and other runs;
  - can't be in a variant group (variants are location alternatives for strength sessions).
- **New engine warning `run_leg_spacing`:** a hard run (`tempo`, `intervals`, `long` or `race`) planned within 24 h of a planned or completed heavy leg session, measured by planned start times (`planStartEpoch`, falling back to `preferred_training_time`). Its message gives the gap in hours. This turns the existing rule in the instructions ("keep hard or long runs at least 6 h, ideally 24 h, away from heavy leg sessions") into a real warning.
- **Load projection:** runs and rest days aren't strength sessions, so the recovery and plan-validation engine ignores them, as it does today. Imported runs keep counting toward recovery as they do now.
  - Future work: project a *planned* run's leg load into `under_recovered` checks for the days after it.

### 3.5 Run matching (server, during sync apply)

When `activities` rows of type `run` are applied (pushed by the phone's Health import) and are not duplicates (§ existing duplicate detection), the user's run plans on each touched local date (settings time zone) are reconciled:
1. **Candidates:** plans with `status IN ('planned','started','done')`, `activity_id IS NULL` and `match_locked = 0`, and the day's live, non-duplicate runs that no plan holds yet. `done` is included so a run the user marked done by hand still gets its Health run when it syncs later.
2. **Window:** a timed plan can only take a run that starts within **±3 h** of its planned start (`planStartEpoch`). An untimed plan can take any run on its local date, and counts as noon local for ordering. A 07:00 shakeout therefore never completes an 18:00 "Intervals" plan.
3. **Pairing:** build every eligible (plan, run) pair and sort by |planned start − `started_at`|. Ties go to the earlier-created plan, then the earlier run. Take pairs greedily, nearest first, skipping any plan or run already taken. The result doesn't depend on the order in which runs arrive.
4. Set `activity_id` and `status = 'done'` (a `done` plan stays done), and bump `server_seq` so the phone pulls the change.

Each write is guarded by the state that matching read. A match lands only on a live run plan still on that date, unlocked, with no activity and a matchable status. An unmatch lands only while the plan still holds the same activity and is unlocked. So a plan that the user skips, deletes, locks or links during matching is left alone.

Edge cases:
- **A matched activity is later deleted or marked a duplicate:** the plan loses `activity_id` and a `done` plan returns to `planned`, unless `match_locked`. This includes a plan that the user marked done before the run attached: the server can't tell the two apart.
- **User actions** (ordinary pushes of the plan row):
  - **"Unlink"** and **"Mark not done":** set `activity_id = NULL`, `match_locked = 1`, `status = 'planned'`.
  - **"Mark done" with no match:** sets `status = 'done'` and `match_locked = 0`, with `activity_id` still NULL. The plan stays eligible, so a Health run within the window that syncs later attaches to it, and the plan stays done.
  - **"Link to…"**, picking a run from that day: sets `activity_id`, `status = 'done'` and `match_locked = 1`. The run can be in the same push as the plan row.
- **Order of arrival:** matching runs whichever arrives last, plan or activity. Creating or updating a planned run re-matches its date and its old date. This includes a run whose kind Claude changes, so another plan can take a run it gave up.

## 4. Claude (MCP) and the coaching skill

**`create_planned_workout` / `update_planned_workout`:**
- Gain `kind` (default `strength`).
- For `run`, a `run` object in RunDoc's fields; for `rest`, a `rest` object with `note`.
- `items` (exercises) are required only for `strength`.
- Responses include `kind`, the doc, `starts_at`/`remind_at` as today, and the warnings.
- `409 rest_conflict` errors explain the fix.

**Reads:**
- **`get_planned_workouts`:** returns `kind`. For matched runs it adds `actual: { activity_id, distance_km, duration_min, pace, pace_min_per_km, hr_avg }`, computed from the activity. `pace` is `"m:ss"` per km rounded to the second (the format of the plan's pace targets). `pace_min_per_km` gives the same pace in decimal minutes and is kept for older callers. The tool description states both units.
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
- `kind`, `doc` and `match_locked` can be written by clients. `activity_id` can only be written by user actions (link/unlink), sent as a normal sync push and validated: the activity must exist (stored, or an `activities` row in the same push), be the user's, be a run, and fall on the plan's date.
- Rest exclusivity applies to pushes as described in §3.4 (`rest_conflict`).
- Sync contract version 4 (§3.1): pulls filter `run`/`rest` plans for clients reporting < 4, and their pushes can't change stored run or rest plans.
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
  - the ±3 h window: a 07:00 shakeout and an 18:05 run against an 18:00 plan, in one push and in separate pushes in both orders;
  - globally nearest pairing;
  - a plan marked done (unlocked) takes a run that syncs later;
  - guarded writes: a plan skipped, deleted, locked, moved or linked between read and write is left alone;
  - a link to a run in the same push;
  - re-matching the old date when a run plan moves or changes kind, and no cap on the number of dates;
  - activity first vs plan first;
  - duplicate activities ignored;
  - a deleted activity unmatches the plan;
  - `match_locked` respected;
  - link/unlink validation;
  - user scoping.
- Rest exclusivity on sync: restoring a skipped or deleted plan onto a rest date is rejected; edits to plans that were already live are accepted.
- Old-client filtering by contract version, and pushes below contract 4 rejected for stored run and rest plans.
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
