# Weekly template: design

Date: 2026-10-08 · Status: draft for review · Owner: Ed

## 1. Why

Eddy exists so the coaching agent works from structured data, not free-text coach notes. The weekly schedule is still prose:
- Coach notes read "Tue: Gym day 3, Wed: office, pull-up + push-up GTG, easy 4 km run, Thu: Gym day 1 …", with the session contents in prose too.
- Routines, GTG weekdays, equipment-profile weekdays and run/rest plan kinds now exist. Nothing says "Tuesday = Gym day 3 at 18:00, remind 30 min before; Wednesday = easy 4 km run; Thursday = rest".
- So the agent re-derives the week from prose every morning, and the notes drift from the data.

A weekly template puts the schedule in Eddy. The agent plans each day from it, and the app shows what's coming.

## 2. Decisions

- **One template per user** (v1). The template is the set of the user's live slots; there is no parent table. Multiple templates add one later (§9).
- **Slots:** each ISO weekday (1 = Mon … 7 = Sun) has 0–4 slots, ordered by start time (untimed last, then `sort`). A slot is:
  - **strength:** `routine_id`, optional `equipment_profile_id`;
  - **run:** a `RunDoc` (rest/run spec §3.2);
  - **rest:** optional note (`RestDoc`);
  - plus optional `start_time` (HH:MM local), `remind_before_min` and `label`. Rest slots have no time or reminder, as rest plans don't.
- **Rest is alone on its weekday**, the same rule as plans.
- **The template is a plan source, not a plan.** Planned workouts still exist per date and win over the template. The agent (morning_plan) starts from the date's slots, adapts them to recovery and engine state, and writes the plans. Coach notes no longer restate the schedule.
- **Whole-day hand-over:** once a date has any non-deleted plan (any status, any kind), its template slots are ignored for that date by the app and by `has_plans` (§5). The agent may deliberately drop or swap a slot; per-slot links would leave ghosts.
- **Reminders come only from plans.** A slot's `start_time` and `remind_before_min` are copied onto the plan the agent writes. Template slots alone never notify and never hold GTG prompts. One source of notifications, and a day the agent changed never fires a stale template reminder.
- **Existing weekday fields stay.**
  - GTG `weekdays` are unchanged: GTG is a separate daily habit. The week view shows each day's GTG programs read-only.
  - Equipment profile `default_weekdays` is unchanged and not derived from the template (it also covers days with no strength slot, e.g. "Wed: office"). For a plan written from a strength slot, the profile is: today's pick (`today_profile`) > the slot's `equipment_profile_id` > `default_weekdays`. `equipment_profile_today` itself is unchanged.
- **Editing the template never touches existing plans.** Changes apply from the next plan the agent writes.
- **App placement: Train › Week** (a new chip after Routines), not Settings. Slots point at routines, which live on Train, and GTG programs, shown on each day, live there too. Settings holds preferences you set once; the week is something you look at.
- **Migration** for the current user: the agent builds the template from coach notes once, then trims the schedule out of them (§6).

## 3. Data model

### 3.1 `weekly_template_slots` (migration `0017_weekly_template.sql`)

```sql
CREATE TABLE weekly_template_slots (
  id TEXT PRIMARY KEY,
  weekday INTEGER NOT NULL,               -- ISO 1 = Mon … 7 = Sun
  kind TEXT NOT NULL DEFAULT 'strength',  -- strength | run | rest
  routine_id TEXT,                        -- strength only: routines.id
  equipment_profile_id TEXT,              -- strength only, optional
  doc TEXT,                               -- JSON: RunDoc (run), RestDoc (rest), NULL (strength)
  start_time TEXT,                        -- 'HH:MM' local (user_settings.timezone); not on rest
  remind_before_min INTEGER,              -- 0–1440, needs start_time
  label TEXT,                             -- optional, ≤ 60 chars, e.g. "Office"
  sort INTEGER NOT NULL DEFAULT 0,        -- tie-break within a day
  user_id TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT,
  server_seq INTEGER NOT NULL DEFAULT 0);
CREATE INDEX idx_weekly_template_slots_sync ON weekly_template_slots(user_id, server_seq);
CREATE INDEX idx_weekly_template_slots_day ON weekly_template_slots(user_id, weekday) WHERE deleted_at IS NULL;
```

One row per slot rather than one JSON blob on `user_settings`. Sync is last-writer-wins per row, so an app edit to Tuesday and an agent edit to Saturday don't clobber each other. It also mirrors `planned_workouts`, and each routine reference is validated on its own row.

### 3.2 Slot (wire and MCP)

```jsonc
// strength
{ "id": "…", "weekday": 2, "kind": "strength", "routine_id": "…", "equipment_profile_id": "…",
  "start_time": "18:00", "remind_before_min": 30, "label": null, "sort": 0 }
// run (doc = RunDoc)
{ "id": "…", "weekday": 3, "kind": "run", "doc": { "v": 1, "type": "easy", "distance_km": 4, "hr_zone": 2 },
  "start_time": null, "remind_before_min": null, "label": "Office" }
// rest (doc = RestDoc)
{ "id": "…", "weekday": 4, "kind": "rest", "doc": { "v": 1, "note": "Walk 30 min" } }
```

### 3.3 Rules (server validation; the same checks on sync and in MCP)

| Rule | Reason |
|---|---|
| `weekday` is 1–7 | `invalid_weekday` |
| `kind` is strength, run or rest | `invalid_kind` |
| strength: `routine_id` is a live routine of the user (stored or in the same push); `doc` is null | `invalid_routine`, `invalid_doc` |
| strength: `equipment_profile_id` null or a live profile of the user | `invalid_profile` |
| run: `doc` is a valid RunDoc; rest: `doc` is a RestDoc or null; neither has a routine or profile | `invalid_doc` |
| `start_time` is HH:MM; `remind_before_min` 0–1440 and only with `start_time`; neither on rest | `invalid_start_time`, `invalid_reminder` |
| `label` ≤ 60 chars | `invalid_label` |
| at most 4 live slots per weekday | `too_many_slots` |
| a rest slot is the only live slot on its weekday | `rest_conflict` |

- **When rules run on sync:** the plan rule applies. The routine, profile, `too_many_slots` and `rest_conflict` checks run when a row becomes live: new, undeleted, or moved to another weekday or kind. They also run when its `routine_id` or `equipment_profile_id` changes. Other rows of the same push count as they will be after it. Edits to an already-live slot (time, label, note) are always accepted, so offline edits are never stranded.
- **Deleted references:** a slot whose routine or profile was later deleted stays. Reads mark it (`routine.missing: true`, or `equipment_profile: null` with `profile_missing: true`). The agent replans it. The app shows "Routine deleted". `delete_routine` and `delete_equipment_profile` responses list the slots that used them.

## 4. Agent (MCP) and coaching skill

### 4.1 Tools

**`get_weekly_template`** (read-only, no input). Returns the whole week with references resolved, plus the read-only context the app shows:

```jsonc
{ "days": [ { "weekday": 2, "day": "Tue",
    "slots": [ { "id": "…", "kind": "strength", "start_time": "18:00", "remind_before_min": 30, "label": null,
                 "routine": { "id": "…", "name": "Gym day 3", "missing": false },
                 "equipment_profile": { "id": "…", "name": "Gym" } } ],
    "gtg": [ { "program_id": "…", "exercise": "Pull-up", "reps_per_set": 5 } ],   // active programs on this weekday
    "default_equipment_profile": { "id": "…", "name": "Gym" } } /* … all 7 days … */ ],
  "empty_weekdays": [6] }
```
A run slot has `run` (RunDoc), and a rest slot has `rest: { note }`, as plans do.

**`set_weekly_template`**: replaces the week, or only the listed weekdays. All or nothing.

```ts
SetWeeklyTemplateInput = {
  weekdays?: (1|2|3|4|5|6|7)[],   // replace only these days; omitted = replace all 7 (days with no slots become empty)
  slots: {
    weekday: 1..7,
    kind?: 'strength' | 'run' | 'rest',          // default strength
    routine?: string,                            // strength: routine id or exact name (list_routines)
    equipment_profile?: string | null,           // strength: profile id or name
    run?: RunDoc fields (v optional),            // run
    rest?: { note?: string },                    // rest
    start_time?: 'HH:MM' | null, remind_before_min?: number | null, label?: string | null,
  }[],                                           // max 28; every slot's weekday must be in `weekdays` when given
}
```
- Writes tombstone the replaced days' live slots and insert new rows, in one batch.
- It fails with the §3.3 reasons, and `routine_not_found` / `profile_not_found` suggest the closest names.
- It returns the same shape as `get_weekly_template`.
- The description says: read the template first, pass whole days, and this never changes existing plans.

**`get_training_state`** adds `template_days`: today and the next 6 days, the same window as `upcoming`.

```jsonc
"template_days": [ { "date": "2026-10-08", "weekday": 4, "has_plans": false, "slots": [ /* resolved, as above */ ] } ]
```
`has_plans` is true when the date has any non-deleted plan, which means the template no longer applies to it (§2). `GET /v1/training-state` is unchanged.

### 4.2 Instructions

**`SERVER_INSTRUCTIONS`**, new bullet:
- The weekly template (`get_weekly_template`, `get_training_state.template_days`) is the user's standing schedule. Plan each day from its slots: a strength slot's routine (adapt its doc with `next_target` and recovery), a run slot's RunDoc, or a rest slot as a rest plan.
- Copy the slot's `start_time` and `remind_before_min`. A template time counts as known, not guessed.
- The plan's profile is today's pick, else the slot's, else the weekday default.
- Deviate when recovery, pain or missed days call for it, and say so in the rationale.
- Change the schedule with `set_weekly_template`, not coach notes. Template slots never notify; only plans do.

**`buildMorningPlanPrompt`:**
- New step 1a: read `template_days` for the date. If `has_plans` is false, its slots are the starting point for step 6.
- Step 6 starts from the slot's routine (`list_routines`), not a blank design. With no slots, fall back to coach notes and preferences as today.
- Step 7 copies the time and reminder from the slot.

### 4.3 Skill (`skills/eddy-coach/SKILL.md`)

- **§1:** coach notes hold profile, goals, policies, progressions and *why*. The schedule (which session, run or rest on which day, at what time, with which reminder) lives in the weekly template. Remove "weekly run template" from the coach-notes list.
- **§2:** add `get_weekly_template` on Mondays and whenever the week is discussed.
- **§4 rule 6:** "take today's session from the template slot(s) for today (`template_days[0]`)". Runs come from run slots.
- **§5.5:** "Weekly template changes: `set_weekly_template`, plus `update_routine`/`create_routine` for session contents. Record only the reason in coach notes."
- **§7 review:** count template adherence (slots planned vs done) alongside plan adherence.
- **One-off migration**, new §1 step 4. If `get_weekly_template` is empty and coach notes describe a weekly schedule:
  1. Create any routine the notes describe only in prose (`create_routine`, in a "Program" folder).
  2. Write the template with `set_weekly_template`, including times and reminder preferences.
  3. Replace the schedule in coach notes with one line: "Schedule: Eddy weekly template (migrated YYYY-MM-DD)".
  4. Say what was created in one line.

  Run it once. The marker line stops a repeat.

## 5. App

### 5.1 Train › Week

The chips become Routines, **Week**, Skills, Mobility, GTG, Library. The page has seven compact rows, Mon to Sun, in one Grey Ledger card (`EddyListSection`). Today's row has a `•` beside the day name.

```
TUE  18:00  Gym day 3 · Gym · 30 min before
WED  ●      Easy run 4 km · Z2 · Office
            GTG  Pull-up 5 · Push-up 10            (ink2, read-only)
THU  –      Rest · Walk 30 min
SAT         Nothing scheduled                       (ink2)
```

- **Markers** come from `PlanKindMarker`: ● run, – rest, none for strength. GTG lines are read-only; tapping one opens that GTG program.
- **Tapping a day** opens the day editor sheet. It lists the slots; swipe to delete. **Add** opens a menu: Routine…, Run…, Rest.
  - **Routine:** routine picker (all routines, by folder), equipment profile (default "Weekday default"), time toggle and picker, reminder (Off, 10, 15, 30, 45, 60 min, 2 h), label.
  - **Run:** the run plan fields (type, distance, duration, pace or zone, description, notes), plus time, reminder and label.
  - **Rest:** note.
- **Rest exclusivity in the UI:** adding Rest to a day with slots asks "Replace Tuesday's 2 slots with Rest?". Adding a slot to a rest day replaces the rest slot after the same confirmation. Add is disabled at 4 slots.
- **Footer:** "Your agent plans each day from this week. Changing it doesn't change plans already made."
- **Empty template:** one line "No weekly plan yet. Add slots here, or ask your agent to set one up", plus the per-day rows.
- **Deleted routine:** "Routine deleted" in ink2, and the row opens the editor.

### 5.2 Today

- **No plans today, template slots exist:** a **Scheduled** section, in place of the plain AskAgentRow. It shows a quiet card with an outlined `EddyStatusTag("Scheduled")`, ink2 text and the slots in Week-row format, and no Start, Skip or reminder actions. Below it, AskAgentRow reads "Not planned yet. Ask your agent".
- **Any non-deleted plan today:** the Scheduled card is hidden and plan cards show as today.
- **No plans, no slots:** unchanged.
- **This week** (`UpcomingPlansView`): a day with no plans shows its slots in ink2 with an outlined "Scheduled" tag, instead of "Nothing planned".

### 5.3 Notifications

None from the template (§2). Reminders, "Plan ready", GTG holds before sessions and Live Activities still come from plans only. If the agent doesn't plan a day, no reminder fires. The Scheduled card is how the user sees what was meant to happen.

## 6. Sync and contracts

- **`SYNC_TABLES.weekly_template_slots`:**
  - columns `id, weekday, kind, routine_id, equipment_profile_id, doc, start_time, remind_before_min, label, sort`;
  - `json: ['doc']`;
  - `defaults: { kind: 'strength', sort: 0 }`.
- **Validator:** `sync/template.ts` applies §3.3 with the plan validators' "becomes live" logic. Sync reasons are as in §3.3.
- **Contract version 5.** Older iOS builds skip tables they don't model on pull (`SyncEngine`: "a table from a newer milestone: ignore") and never push them, so no server filtering is needed. iOS `SyncEngine.contractVersion` becomes 5, and the bump re-pulls from cursor 0, so slots the agent wrote before the update arrive. The `SyncRequest.contract` doc comment notes 5.
- **iOS:**
  - `WeeklyTemplateSlot` SwiftData model, `SyncRecord`, registered in `SyncRegistry`;
  - `doc` decoded as `RunDoc`/`RestDoc` by kind;
  - fixture `ios/EddyTests/Fixtures/sync-tables.json` regenerated.
- **`00-contracts.md`** gains §20: the migration, the table, the reasons, `template_days`, the two tools, and the profile precedence.

## 7. Testing

**Backend:**
- Every §3.3 rule on MCP and on sync: boundaries, a routine in the same push, a deleted routine.
- `rest_conflict` both ways, including a push that deletes a rest slot and adds a session in one go.
- Edits to already-live slots accepted.
- `too_many_slots` at 4 vs 5.
- `set_weekly_template`:
  - whole week vs `weekdays` scope;
  - a slot outside the scope rejected;
  - all or nothing on any error;
  - name resolution and suggestions;
  - old rows tombstoned and new ones get `server_seq`.
- `get_weekly_template`: GTG per weekday (active only), default profile, `missing` flags.
- `get_training_state.template_days`:
  - the weekday in the user's timezone around midnight;
  - `has_plans` with skipped, done and deleted plans.
- Delete responses list affected slots.
- User scoping.
- A contract-4 pull still succeeds with slot rows present.

**iOS:**
- Slot decoding per kind.
- Week rows: ordering, untimed last, GTG lines, deleted routine.
- Day editor:
  - rest replacement confirmation;
  - the 4-slot cap;
  - reminder needs a time.
- Today: Scheduled shown with no plans, hidden once any plan syncs, absent with no slots.
- This week: Scheduled rows.
- No notification scheduled from slots (`NotificationScheduler` input unchanged).
- Contract 5 re-pull.

**Skill/prompt:**
- The morning-plan prompt snapshot includes the template step.
- Migration instruction present, with the marker line.

## 8. Out of scope

- Alternating weeks, blocks and periodisation.
- Multiple or named templates.
- Plans created automatically from the template without the agent.
- Reminders from template slots.
- Variant groups in the template.
- Per-slot links from plans to slots.
- Template-level engine warnings (e.g. `run_leg_spacing` across the week). Plans still get them.

## 9. Open questions

1. **Start from Scheduled?** Should the Scheduled card offer "Start routine" on a strength slot (the same as starting it from Train, no plan created) when the agent hasn't planned the day? Recommend: yes, as a plain link. It keeps the athlete training if a morning run fails.
2. **Agent authority over the template.** May the agent change the template without asking, as the skill already allows for "evolving the weekly template", or must it confirm first because the user now edits it in the app too? Recommend: change it and say so in one line.
3. **Whole day or per slot.** Hide all of a date's slots once any plan exists (proposed), or link plans to slots (`planned_workouts.template_slot_id`) so a morning run plan doesn't hide the evening gym slot until it is planned? Recommend whole day for v1: morning_plan writes the whole day at once.
