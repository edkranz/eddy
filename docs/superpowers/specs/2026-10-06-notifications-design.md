# Eddy notifications: settings, live workout, grease the groove

- **Date:** 2026-10-06 (revised the same day after user review)
- **Status:** Built in one branch (`claude/notifications`). The open questions (§16) took their proposed defaults,
  and every timing below is a user setting (§5.1, "Timing"). The optional muscle-ready alerts were left out.
- **Extends:** [2026-09-30-aio-fit-design.md](2026-09-30-aio-fit-design.md) (§10 iOS, §10 GTG, §14 rows 1, 4 and 8)
  and [2026-10-05-eddy-v1.1-design.md](2026-10-05-eddy-v1.1-design.md) (§3 MCP parity).
- **Binding contracts:** [00-contracts.md](../plans/00-contracts.md). Where this spec changes a contract, §13 lists the change.

> **User decisions (2026-10-06 review)**
>
> 1. **Local notifications only.** The backend only stores data and returns it: no push, no cron, no background job,
>    no work the server starts by itself. The app works out every notification, including when to hold GTG prompts,
>    from synced data. Persisting the user's choices (notification settings, a manual GTG pause) is fine, and so are
>    `get_settings` and `update_settings`.
> 2. **No quiet hours.** Silencing is iOS's job (Focus, Scheduled Summary).
> 3. **A planned workout's time and its reminder are fields of the plan** (`create_planned_workout` and
>    `update_planned_workout`). A plan without a time gets no reminder. There is no fallback to a general
>    training-time setting.

## 1. Summary

Eddy is a native SwiftUI iPhone app (iOS 26, Swift 6, SwiftData). Its Cloudflare Worker backend (Hono and D1) stores
and returns synced data, and also serves the MCP server Claude uses. There is no Android or web client. Every
notification today is **local**, and this spec keeps it that way.

Three notification features already exist, each built separately:

- a rest-timer Live Activity and a "Rest over" notification (M1);
- lock-screen cues for the guided mobility player (M7);
- grease-the-groove (GTG) prompts with Done, Skip and "Other reps…" actions, on a rolling 72-hour schedule (M8).

None of them has a user setting, each asks for notification permission on its own, and they share iOS's limit of
64 pending notifications without coordinating.

This spec adds four things:

1. **Notification settings.** One settings screen with a master switch, a switch per category, GTG options and clear
   permission states. The settings sync, and Claude can read and change them.
2. **Plan start time and reminder.** A planned workout gains a local start time (`start_time`) and a reminder
   offset (`remind_before_min`). Claude sets both through MCP. The app schedules the reminder from them, and uses the
   start time to hold GTG prompts before the session.
3. **A live workout Live Activity.** It replaces the rest-only one and runs for the whole workout. It shows the
   current exercise, set, target and rest countdown, with buttons for Done set, Skip and Pause.
4. **Live GTG:**
   - Snooze, and action titles that say the reps ("Done · 5 reps");
   - today's progress in each prompt;
   - protection against logging the same prompt twice from two devices;
   - a manual pause;
   - **holding prompts before planned sessions, worked out on the device**;
   - an optional GTG Live Activity for the day.

## 2. Goals and non-goals

**Goals**

- **G1. One place for every notification setting.** The user controls every notification from one screen. The
  choices sync across devices and reach Claude through `get_settings` and `update_settings`.
- **G2. Lock-screen workout logging.** During a workout, the lock screen and Dynamic Island show what to do next, and
  the user can log the set, skip, or pause the rest without unlocking.
- **G3. A reminder only when one was asked for.** A planned workout reminds the user exactly when the plan says. A
  plan that has no time or no reminder sends nothing.
- **G4. Better GTG prompts.** Prompts are easier to act on (Snooze, "Done · 5 reps"), show progress, never log
  twice, and hold off before a planned session that trains the same muscles.
- **G5. One permission flow, one notification handler, one budget.** The features stop competing for permission
  prompts and for the 64-notification limit.
- **G6. Correct in hard cases.** Behaviour stays correct across:
  - DST changes;
  - time-zone changes;
  - a killed app;
  - sign-out;
  - more than one device.
- **G7. No new server work.** The backend's only new work is to store and validate new fields.

**Non-goals**

- **Server push** (APNs), **server-scheduled work** (new crons or background jobs) and **server-computed notification
  inputs**. The existing nightly recovery-snapshot cron (`backend/src/cron.ts`) is left untouched; this spec adds
  nothing to it.
- **Quiet hours** and **Focus filters.** iOS Focus and Scheduled Summary handle silencing.
- **Android, web push and the browser Notification API.** No such client exists (`ios/project.yml`,
  `TARGETED_DEVICE_FAMILY: "1"`).
- **A watchOS app.** iPhone notifications and their actions already mirror to Apple Watch, and Live Activities appear
  in the Smart Stack automatically.
- **Social, marketing or streak notifications.**
- **Replacing GTG's per-program schedule.** `window_start`, `window_end`, `interval_min` and `weekdays` stay on
  `gtg_programs`.
- **A general reminder setting** (for example "always remind me 30 min before"). Each plan carries its own reminder
  (decision 3).

## 3. Current state

### 3.1 Platform

| Area | Where | Notes |
|---|---|---|
| iOS app | `ios/Eddy/**`, `ios/project.yml` | SwiftUI on iOS 26.0, Swift 6 with strict concurrency, SwiftData. `UIBackgroundModes: [fetch]`; `NSSupportsLiveActivities: true`. |
| Widget extension | `ios/EddyWidgets/EddyWidgetsBundle.swift`, `RestTimerLiveActivity.swift` | Contains only `RestTimerLiveActivity`. |
| Shared code | `ios/Shared/RestTimerAttributes.swift` | Compiled into both the app and the extension. `ContentState { endsAt, detail }`. |
| Entitlements | `ios/Eddy/Eddy.entitlements`, `ios/EddyWidgets/EddyWidgets.entitlements`, `*.free.entitlements` | App Group `group.au.eddy.app` on a paid team only. Free signing has none, and "Nothing reads the group container". No `aps-environment`; no time-sensitive entitlement. `ios/scripts/check-signing.sh` checks both signing modes. |
| Backend | `backend/src/**`, `backend/wrangler.jsonc` | Worker plus D1. The only cron is `0 17 * * *`, the nightly recovery snapshot (`src/cron.ts`, `src/cron/snapshots.ts`). No push code. |

### 3.2 Existing notification code

**Rest timer (M1)**

- `ios/Eddy/Features/Workout/RestTimer.swift` holds the pure `RestTimerState`. It supports start, adjust and skip,
  but not pause.
- `ios/Eddy/Features/Workout/RestTimerController.swift`:
  - `RestTimerController` owns the timer.
  - `SystemRestAlertPresenter` starts or updates a `RestTimerAttributes` Live Activity and schedules the
    `eddy.rest-timer` "Rest over" notification (a `UNTimeIntervalNotificationTrigger`).
  - It keeps the activity id only in memory. After the app is killed and relaunched it requests a second activity
    instead of adopting the first.
  - `prepareRestTimer()` (`ios/Eddy/App/AppModel.swift`) asks for `[.alert, .sound]` permission on every workout
    start.
- `ios/Eddy/Features/Workout/LiveWorkoutView.swift` starts the timer when a set is ticked, with the detail text
  "\<exercise\> · set N of M". `RestTimerBar` has −15, +15 and Skip buttons.

**Guided mobility (M7)**

- `ios/Eddy/Features/Mobility/Guided/GuidedBackgroundCues.swift` schedules up to 20 `eddy.guided.N` notifications
  and asks for permission itself.

**GTG (M8)**

- `ios/Eddy/Core/GTG/NotificationScheduler.swift` is pure:
  - a 72-hour horizon;
  - a DST-safe `wallClock`;
  - `budget(otherPending:)`, which returns `min(56, 60 − other pending)`;
  - `suppressUntil`, which holds prompts until the next local midnight while a workout under 4 hours old is open.
- `ios/Eddy/Core/GTG/GTGNotificationService.swift`:
  - `reschedule()` runs one at a time and asks for permission when triggered in the foreground;
  - `removeAll()` runs on sign-out;
  - `guidedSessionStartedAt` pauses prompts during a guided session;
  - the `GTGNotificationCenter` protocol lets tests use a fake.
- `ios/Eddy/Core/GTG/GTGNotificationContent.swift`:
  - category `GTG_PROMPT` with actions `GTG_DONE`, `GTG_SKIP` and `GTG_OTHER` (text input);
  - identifier prefixes `gtg.<epoch>`, `gtgretry.` and `gtgtest.`;
  - the programs travel in `userInfo["gtg_programs"]`.
- `ios/Eddy/Core/GTG/GTGNotificationDelegate.swift` is the app's only `UNUserNotificationCenterDelegate`. It is
  installed in `ios/Eddy/App/AppModel+GTG.swift`.
- `GTGActionParser.swift` parses the "Other reps…" reply.
- `GTGLogStore.swift` (a `@ModelActor`) writes `GTGSet` rows in the background.
- `ios/Eddy/Features/GTG/GTGLifecycleModifier.swift` reschedules on:
  - sign-in;
  - app activation;
  - a change to any program;
  - a workout opening or closing.
- `BackgroundRefresh` (`au.eddy.app.refresh`) calls `AppModel.handleAppRefresh()`, which tops the GTG schedule back
  up.
- `ios/Eddy/Features/GTG/GTGTodayCard.swift` shows the next prompt, today's totals, a quick +N log button, and the
  engine's warning.

**Backend GTG**

- `backend/migrations/0008_gtg.sql` creates the GTG tables.
- `backend/src/engine/gtg.ts` has `gtgPromptTimes`, `gtgSessionWarnings` and `gtgState`.
- `backend/src/engine/gtg-rule.ts` holds the `gtg_fatigue` plan rule. It runs inside `create_planned_workout` and
  `update_planned_workout` requests, and the warning (with the GTG program's `exercise_id` and the `muscle_id`) is
  **stored on the plan row** in `engine_warnings`. The row then syncs to the app.
- `backend/src/mcp/instructions.ts` tells Claude to "suggest pausing the program … or skipping prompts before that
  session". No tool can skip prompts yet.

### 3.3 Planned workouts carry only a date

- `planned_workouts` (`backend/migrations/0004_claude.sql`) holds `date` (a local `YYYY-MM-DD`), name, status,
  created_by, rationale, equipment profile, variant_group, doc and engine_warnings. **It has no time.**
- When validating a plan, the server places the session at `user_settings.preferred_training_time`:
  - `backend/src/plans/validation-service.ts:68`;
  - `backend/src/plans/other-planned.ts:45`;
  - `backend/src/gtg/repo.ts` (`listUpcomingPlannedSessions`).
- The defaults come from `backend/src/plans/settings.ts` (`DEFAULT_TRAINING_TIME = '07:00'`).
- Only MCP can set `preferred_training_time`. The iOS Settings screen has no row for it.
- The MCP tools live in `backend/src/mcp/tools/plans.ts`. Their schemas (`CreatePlanInput`, `UpdatePlanInput`,
  `UpdatePlanToolInput`) are in `backend/src/plans/service.ts`.
- The REST endpoint `POST /v1/plans/validate` uses `ValidatePlanRequest` (`backend/src/shared/plans.ts`).
- The app writes plans only through sync, and today only changes their status (`TodayActions`).
- The iOS model is `ios/Eddy/Core/Models/PlannedWorkout.swift`.
- Planning guidance that mentions plan creation:
  - `backend/src/mcp/morning-plan.ts` (step 7);
  - `skills/eddy-coach/SKILL.md` (§5 "Write the plan into Eddy").

### 3.4 Settings storage and sync

- `user_settings` holds one row per user, with `id = user_id`. It is registered in `backend/src/db/sync-tables.ts`
  with JSON columns `plates`, `bands`, `preferences` and `today_profile`.
- On iOS it is the `UserSettings` model (`ios/Eddy/Core/Models/UserSettings.swift`), written through
  `ios/Eddy/Features/Settings/SettingsStore.swift`.
- **Sync is last-writer-wins per row**, by `updated_at` (`SyncRecord.shouldApply`; `applyChanges` in
  `backend/src/sync/service.ts`).
- **The server keeps any column a client leaves out** (`encode()` and `writeStatement`). Older builds therefore
  never clear a column they do not know.
- **Per-table checks** live in `ROW_VALIDATORS`.
- **`naturalKey`** rejects a second row that duplicates a natural key under a different id
  (`backend/src/sync/dedupe.ts`).
- **The sync contract is exported to iOS** with `pnpm -C backend sync-tables:export`, which writes
  `ios/EddyTests/Fixtures/sync-tables.json`. Columns the backend adds before iOS does are listed in
  `IOS_PENDING_COLUMNS`.
- MCP has `get_settings` and `update_settings` (`backend/src/mcp/tools/settings.ts`, `backend/src/settings/service.ts`).
- In-progress workouts never sync (`LiveWorkoutHoldback` in `ios/Eddy/Core/Sync/SyncEngine.swift`).

### 3.5 Gaps

1. No notification settings exist. GTG can only be stopped by pausing each program.
2. Four places ask for notification permission, and a denied permission is never explained:
   - `RestTimerController.swift`;
   - `GuidedBackgroundCues.swift`;
   - `GTGNotificationService.swift`;
   - `GTGProgramEditorView.swift:88`.
3. The Live Activity covers only the rest, has no buttons, and is not adopted again after a relaunch.
4. GTG prompts lack several things:
   - no Snooze and no progress;
   - the same prompt can be logged twice from two devices;
   - no hold before sessions;
   - a time-zone change reschedules only on the next app open (deferred in `docs/superpowers/logs/m8.md`).
5. Plans have no time, so the app cannot remind the user. Nothing tells the user that Claude has written a plan.

## 4. Notification inventory

| Category | Trigger | Scheduled by | Identifier | Interruption | Setting |
|---|---|---|---|---|---|
| Rest over | Rest timer ends | iOS, time interval | `eddy.rest-timer` (unchanged) | `.timeSensitive` with the entitlement, otherwise `.active` | `live_workout.rest_alert` |
| Live workout | Workout start to finish | ActivityKit, local updates | activity `WorkoutActivityAttributes` | n/a | `live_workout.live_activity` |
| Guided cue | Step boundaries | iOS, time interval | `eddy.guided.N` (unchanged) | `.active` | `live_workout.rest_alert` is not `off` |
| GTG prompt | Program schedule | iOS, time interval (rebuilt on every reschedule; a calendar trigger would fire the second 02:30 of a fall-back night at the first) | `gtg.<epoch>` (unchanged) | `.active` | `gtg.enabled` |
| GTG snooze | Snooze action | iOS, time interval | `gtgsnooze.<epoch>` | `.active` | `gtg.enabled` |
| GTG retry | Bad "Other reps…" reply | iOS, after 1 s | `gtgretry.<uuid>` (unchanged) | `.active` | `gtg.enabled` |
| GTG day | GTG window | ActivityKit | activity `GTGDayAttributes` | n/a | `gtg.live_activity` |
| GTG held | A hold before a session starts | iOS, time interval | `gtghold.<plan id>` | `.passive` | `gtg.pause_before_sessions` and `gtg.notify_pauses` |
| Workout reminder | `start_time − remind_before_min` (§6) | iOS, calendar | `plan.remind.<plan id>`, or `plan.remind.<date>.<variant_group>` for a group | `.active` | `workout_reminders.enabled` |
| Plan ready | Sync pulls a new or changed Claude plan for today or tomorrow | iOS, immediate | `plan.ready.<plan id>` | `.passive` | `plan_ready.enabled` |

All identifiers move into one `NotificationIdentifiers` enum, so the prefix checks and the sign-out sweep cover every
category.

## 5. Settings

### 5.1 Data model

**One synced JSON column, `user_settings.notifications`.** This follows the `today_profile` and `preferences`
precedent.

- It syncs with no new table, SwiftData model, registry entry or sign-out wipe entry.
- `get_settings` and `update_settings` expose it as plain persisted data.
- The server keeps a column that a client leaves out, so older builds are safe.
- **Trade-off:** last-writer-wins applies per row, so a notification toggle can collide with a simultaneous Claude
  `update_settings` call on another field. Every settings field already shares this risk. If it bites, move the
  column to a one-row `notification_settings` table; the wire shape stays the same.

**Wire shape.**

- `null` means every default applies.
- A missing key takes its default.
- Unknown keys are kept, so a newer client can add fields without an older one dropping them.

```jsonc
{
  "v": 1,
  "enabled": true,                                   // master switch (account level)
  "workout_reminders": {
    "enabled": true,                                 // when to remind is per plan (§6)
    "default_remind_before_min": 30,                 // 0..1440: pre-fills the app's plan editor; a plan's own value wins
    "snooze_min": 15                                 // 5..120: the reminder's "In N min" action
  },
  "plan_ready":        { "enabled": true },
  "live_workout": {
    "live_activity": true,
    "rest_alert": "sound",                           // "sound" | "silent" | "off"
    "time_sensitive": true,                          // rest-over breaks through Focus
    "rest_alert_lead_s": 0,                          // 0..30: fire the rest-over alert this early
    "rest_adjust_s": 15,                             // 5..60: the +/- rest step (Live Activity and rest bar)
    "finished_dismiss_min": 0,                       // 0..240: how long the finished Live Activity stays (0: it ends with the workout)
    "personal_records": true                         // PR toast in the app; notification when ticked from the lock screen
  },
  "gtg": {
    "enabled": true,
    "live_activity": true,
    "show_progress": true,                           // "4 sets (20 reps) today" in the prompt body
    "pause_before_sessions": true,                   // device-computed holds (§9.5)
    "pause_lead_h": 4,                               // 1..12: hold this long before a timed session
    "resume_after_h": 2,                             // 0..12: prompts resume this long after the start
    "fatigue_hold_all_day": true,                    // a gtg_fatigue plan holds that program from the start of its day
    "notify_pauses": false,                          // one passive "GTG held …" note per hold
    "snooze_min": 15,                                // 5..60
    "horizon_h": 72,                                 // 12..72: how far ahead prompts are scheduled
    "default_window": { "start": "09:00", "end": "17:00", "interval_min": 60 }  // prefills new programs (15..480)
  }
}
```

**No hard-coded timings.** Every user-meaningful timing is a field above, with a default, a range checked by the server
(`NOTIFICATION_RANGES`) and mirrored by the app (`NotificationPrefs.Range`), a stepper or picker in the app's
"Timing" section, and `get_settings` / `update_settings` access. Only technical limits stay constants: iOS's 64
pending requests (`NotificationBudget`), the 0.5 s Live Activity update throttle, the reminder look-ahead (3 days) and
the 15-minute plan-ready/reminder overlap.

There is no `recovery` (muscle-ready) section: that feature was dropped.

**Server (zod).** A new file, `backend/src/settings/notifications.ts`, exports:

- `NotificationPrefs`: every field has `.default(...)`; `.loose()` keeps unknown keys; HH:MM fields use
  `isHhMm` from `backend/src/lib/zoned.ts`.
- `resolveNotificationPrefs(raw)`: the prefs with defaults applied; an invalid stored leaf falls back to its default.
- `NotificationPrefsPatch`: a deep-partial, `.strict()` schema for MCP input. It accepts `v: 1`, so
  `get_settings.notifications` can be sent back whole with one change, and it is merged over the resolved prefs (an
  invalid stored leaf falls back to its default).

The server only validates, stores and returns these prefs. Nothing on the server acts on them.

**iOS.**

- `UserSettings` gains `var notifications: Data`, raw JSON like `preferences`. It is read in `apply` and written in
  `toRow`.
- `struct NotificationPrefs: Codable, Equatable, Sendable` (`ios/Eddy/Core/Notifications/NotificationPrefs.swift`)
  decodes with defaults. It merges its edits into the raw JSON, so unknown keys survive.
- `SettingsStore.setNotificationPrefs(_ edit: (inout NotificationPrefs) -> Void)` touches the row and saves. The
  caller then calls `app.requestSync()`.

**Device-only setting.** "Deliver on this iPhone" is stored in UserDefaults as `notifications.deliverOnThisDevice`
(default true). It never syncs.

**GTG columns.**

- `gtg_programs.paused_until TEXT NULL`: the ISO instant a manual pause ends. It is synced; the app and the engine's
  existing prompt projection both skip prompts before it (§9.4).
- `gtg_sets.prompt_at TEXT NULL`: the scheduled instant of the prompt this set answers. It is null for sets logged
  from Today or MCP.
  - `SYNC_TABLES.gtg_sets.naturalKey = ['program_id', 'prompt_at']`.
  - Rows whose key is null are never compared.

**Migration `backend/migrations/0013_notifications.sql`.** No backfill: `notifications` null means defaults, and the
GTG columns start null.

```sql
-- Notification settings and GTG prompt bookkeeping (docs/superpowers/specs/2026-10-06-notifications-design.md §5).
ALTER TABLE user_settings ADD COLUMN notifications TEXT;          -- JSON NotificationPrefs, NULL = defaults
ALTER TABLE gtg_programs ADD COLUMN paused_until TEXT;            -- ISO instant; prompts before it are skipped
ALTER TABLE gtg_sets ADD COLUMN prompt_at TEXT;                   -- ISO instant of the answered prompt
-- UNIQUE among live rows: the sync lookup rejects a second answer as `duplicate:`, and the index also stops two
-- concurrent pushes. A deleted set (tombstone) frees its prompt for another device's answer.
CREATE UNIQUE INDEX idx_gtg_sets_prompt ON gtg_sets(user_id, program_id, prompt_at) WHERE prompt_at IS NOT NULL AND deleted_at IS NULL;
```

The plan fields have their own migration (§6.2).

### 5.2 Settings screen

**Entry point.** `SettingsView` gets a new **"Notifications"** section directly after "Workout":
`NavigationLink("Notifications") { NotificationSettingsView() }`. The link's trailing value shows "On", "Off" or
"Off in iOS Settings".

**The screen.** `ios/Eddy/Features/Settings/NotificationSettingsView.swift`, top to bottom:

```
┌ Notifications ──────────────────────────────────────────┐
│ [Permission banner — varies by state, §5.3]             │
│                                                         │
│ Allow notifications                          [●]        │  master (synced)
│                                                         │
│ WORKOUTS                                                │
│ Workout reminders                            [●]        │
│   footer: "Sent for planned workouts that have a start  │
│   time and a reminder. Claude sets them when it plans;  │
│   change them on the plan in Today."                    │
│ Plan ready                                   [●]        │
│   footer: "When Claude writes today's or tomorrow's     │
│   plan."                                                │
│                                                         │
│ LIVE WORKOUT                                            │
│ Live Activity                                [●]        │  greyed + note if disabled in iOS
│ Rest-over alert             Sound and banner ›          │  Sound and banner / Banner only / Off
│ Break through Focus                          [●]        │  Time Sensitive; hidden without entitlement
│                                                         │
│ GREASE THE GROOVE                                       │
│ Prompts                                      [●]        │
│ Pull-ups · 09:00–17:00 · every 60 min   9/day  [●] ›    │  one row per program: active toggle, opens
│ Push-ups · 10:00–16:00 · every 90 min   5/day  [○] ›    │  GTGProgramEditorView
│ Show today's progress                        [●]        │
│ Lock-screen summary (Live Activity)          [●]        │
│ Hold before planned sessions                 [●]        │
│   Whole day when Eddy flags GTG fatigue      [●]        │  lead and resume times: TIMING
│   footer: "For planned workouts with a start time that  │
│   train the same muscles. If Eddy's plan check flagged  │
│   GTG fatigue, prompts hold from the start of that day."│
│ Tell me when prompts are held                [○]        │
│ Snooze for                              15 min ›        │
│ New program defaults          09:00–17:00, 60 min ›     │
│                                                         │
│ TIMING                                                  │
│ Suggested reminder                  30 min before ›     │  pre-fills "Time and reminder…"
│ Reminder snooze                            15 min [−+]  │
│ Rest alert early by                    At the end [−+]  │
│ Rest +/− buttons                             15 s [−+]  │
│ Remove finished workout               Immediately [−+]  │  then "After 5 min" … "After 240 min"
│ GTG hold before session                       4 h [−+]  │
│ GTG resume after start                        2 h [−+]  │
│ GTG snooze                                 15 min [−+]  │
│ GTG prompts scheduled ahead                  72 h [−+]  │
│                                                         │
│ THIS IPHONE                                             │
│ Deliver on this iPhone                       [●]        │  device-local
│ Send a test notification                                │
│ iOS notification settings ↗                             │  (Focus / Scheduled Summary live there)
└─────────────────────────────────────────────────────────┘
```

**Behaviour.**

- With the master switch off, every section is disabled but keeps its values. With a category off, its sub-rows are
  hidden.
- Every change goes through `SettingsStore`, then calls `app.requestSync()` and `app.notifications.rescheduleAll()`.
- **There is no training-time row** and no general "remind me N minutes before" setting. Reminder timing lives on
  each plan (§6).
- `preferred_training_time` stays as it is: Claude sets it through MCP, and server-side plan validation uses it only
  for plans without a `start_time` (§6.5). No notification reads it.
- **GTG schedules stay per program.** This screen lists the programs and links to the existing editor.
  `default_window` only prefills `GTGProgramDraft` and the omitted window of `create_gtg_program` (§11).
- **The GTG editor footer** "Prompts pause during a workout." gains "…and before planned sessions that train the same
  muscles" when `pause_before_sessions` is on.

### 5.3 Permission states

**`NotificationPermissionService`** (`ios/Eddy/Core/Notifications/NotificationPermissionService.swift`,
`@MainActor @Observable`):

- It wraps a `NotificationCenterClient` protocol that generalises `GTGNotificationCenter`; a typealias covers the
  move.
- It publishes `PermissionSnapshot { status, alert, sound, lockScreen, timeSensitive, liveActivities }`, refreshed on
  scene activation and from `ActivityAuthorizationInfo().activityEnablementUpdates`.
- `request()` asks for `[.alert, .sound, .providesAppNotificationSettings]`. iOS Settings then shows an "Eddy
  Notification Settings" link, which the delegate's `openSettingsFor` routes to `NotificationSettingsView`.
- It is the **only** caller of `requestAuthorization`. The four call sites in §3.5 call
  `permissions.requestIfUndetermined(reason:)` instead.

| State | When we ask | What the screen shows | Effect on scheduling |
|---|---|---|---|
| `.notDetermined` | Never at launch. Ask at the first meaningful moment: starting a workout, saving a GTG program, turning a category on, the first foreground after a program arrives by sync (as M8 does), or the first foreground after a plan with a reminder arrives. A one-screen explanation comes first, with **Turn on** and **Not now**. "Not now" waits 7 days before asking again. | A "Turn on notifications" button | Nothing is scheduled. Settings are still editable and saved. |
| `.denied` | Never; iOS will not prompt again. | "Notifications are off for Eddy in iOS Settings." with **Open Settings** (`UIApplication.openNotificationSettingsURLString`). Category rows say "Not delivered". | Nothing is scheduled. Live Activities still work if they are enabled. |
| `.provisional` | Eddy never asks for it, but handles it if granted (for example after a reinstall or under a management profile). | "Notifications arrive quietly in Notification Centre." with **Show on lock screen**, which calls `request()` to upgrade. | Scheduled. Actions work from Notification Centre. |
| Authorized, lock screen off | — | "Lock-screen display is off, so GTG prompts can't be logged from the lock screen." with **Open Settings** | Scheduled. |
| Authorized, Time Sensitive off | — | Footer: "Time Sensitive is off in iOS Settings." | Rest-over uses `.active`. |
| Live Activities disabled | — | The Live Activity rows are greyed: "Turned off in iOS Settings." | No activities are requested. |

A change in permission status triggers `rescheduleAll()`.

### 5.4 Sounds and haptics (this iPhone)

Settings gets a **"Sounds and haptics"** section after Notifications with two device-local switches (UserDefaults,
never synced, both on by default):

- **Sounds** (`eddy.sounds.enabled`, read by `SoundEffects` and `FeedbackSettings`). In the app: `set_logged` when a
  workout set is ticked, `gtg_logged` for a GTG tick, `rest_done` when a rest ends with the app open, `workout_done`
  on Finish. They play through an `.ambient` audio session, so the silent switch mutes them and music keeps playing.
  Notifications use `rest_done` (rest over) and `gtg_prompt` (GTG prompts and snoozes); with Sounds off they use the
  iOS default sound. iOS's own notification-sound setting still decides whether either plays. Changing the switch
  re-applies the pending rest-over alert and reschedules GTG prompts.
- **Haptics** (`eddy.haptics.enabled`). Views use `.sensoryFeedback`: a rigid impact when a set is ticked, `.success`
  for a GTG tick and on Finish. Paths without a view (a Live Activity button or a GTG notification action handled while
  the app is in front) use `Haptics` (a rigid tap and a light echo). In the background nothing plays: the Live
  Activity's update is the feedback.

The guided player's voice cues set their `.playback` + ducking category again before every activation, because a
sound effect may have switched the shared session to `.ambient` between cues.

## 6. Planned workout start time and reminder

### 6.1 Fields

Two new nullable fields on `planned_workouts`, settable from `create_planned_workout` and `update_planned_workout`.

**`start_time`** is a local wall time, `HH:MM` on a 24-hour clock, read together with the plan's existing `date`.
Example: `"17:30"`.

- **Time zone.** It is interpreted in `user_settings.timezone` when it is used, the same zone the plan's `date`
  already uses. It is not stored with an offset.
- **Why local wall time, and not an ISO datetime with an offset:**
  1. The plan is already keyed by a local `date`. Today grouping, the engine, `TrainingState` and the GTG schedule
     all work in local wall time. An ISO instant would repeat the date, and could disagree with it (an instant can
     land on a different local date after a time-zone change).
  2. Claude plans in local terms ("17:30 on Tuesday") and already reads `timezone` from `get_settings`. Asking it for
     a UTC offset invites errors near DST changes.
  3. If the user changes their time zone, "17:30" stays 17:30 local. That is what a training plan means.
  4. Converting to an instant reuses existing helpers:
     - on the server, `planStartEpoch` (`backend/src/lib/zoned.ts`, built on `wallTimeToEpoch`): a time inside a
       DST gap moves one hour later, and a repeated time takes its first occurrence. (`zonedDateTimeToEpoch` alone
       takes the second occurrence and, west of UTC, moves a gap time earlier, so plans do not use it.)
     - on iOS, a new `PlanTime.instant(date:startTime:timeZone:)` follows the same rule, and a test checks the two
       agree.

**`remind_before_min`** is an integer number of minutes before `start_time`, from 0 to 1440. `0` means "at the start
time". `1440` means 24 hours before the start (both sides compute `start − remind_before_min` minutes as an
instant, so across a DST change it is not always the same wall time the day before).

- **Why minutes-before, and not an absolute `notify_at`:**
  1. The reminder moves with the session. When Claude or the user moves the date or the start time, nothing goes
     stale and nothing has to be rewritten.
  2. There is nothing to cross-check: a `notify_at` could fall after the start, or on another day than the plan.
  3. It needs no time zone of its own.
  4. It matches how people state reminders ("30 minutes before").
- It requires `start_time`.

**When fields are missing:**

| `start_time` | `remind_before_min` | Result |
|---|---|---|
| null | null | **No reminder.** No GTG hold for this plan (§9.5). Server validation places the session at `preferred_training_time`, as it does today (§6.5). |
| set | null | No reminder. GTG holds use the start time. Validation and Today use the start time. |
| set | set | Reminder at `start − remind_before_min`, plus everything above. |
| null | set | **Rejected** (§6.3). |

### 6.2 Storage and sync

**Migration `backend/migrations/0014_plan_start_time.sql`:**

```sql
-- Planned workout start time and reminder (docs/superpowers/specs/2026-10-06-notifications-design.md §6).
ALTER TABLE planned_workouts ADD COLUMN start_time TEXT;          -- 'HH:MM' local (user_settings.timezone), NULL = untimed
ALTER TABLE planned_workouts ADD COLUMN remind_before_min INTEGER; -- 0..1440, NULL = no reminder; requires start_time
```

There is no backfill: existing plans stay untimed.

**Sync.**

- `SYNC_TABLES.planned_workouts.columns += 'start_time', 'remind_before_min'`.
- `ROW_VALIDATORS.planned_workouts` (`backend/src/sync/service.ts`) gains the checks in §6.3, with reasons
  `invalid_start_time` and `invalid_reminder`.
- The new columns go in `IOS_PENDING_COLUMNS` until the iOS model adds them. Then run `pnpm -C backend
  sync-tables:export`.
- Older app builds leave the columns out when they push a status change, and the server keeps the stored values.

**iOS model.** `PlannedWorkout` (`ios/Eddy/Core/Models/PlannedWorkout.swift`) gains:

- `var startTime: String?`
- `var remindBeforeMin: Int?`

Both are read and written in `toRow` and `apply`.

### 6.3 Validation

The same rules apply in zod (MCP), in the sync validator (app writes) and in the iOS editor.

- `start_time`: null, or a string that passes `isHhMm`. Error text: "start_time must be a 24-hour local time HH:MM,
  e.g. 17:30 (in the user's timezone from get_settings)".
- `remind_before_min`: null, or an integer from 0 to 1440. Error text: "remind_before_min must be 0-1440 minutes
  before start_time".
- **Combination.** A non-null `remind_before_min` needs the plan's resulting `start_time` to be non-null. Error text:
  "remind_before_min needs start_time; set start_time too, or pass remind_before_min: null".
- **Clearing.** In `update_planned_workout`, passing `start_time: null` also clears `remind_before_min`, and the
  response says so. This avoids a confusing error.
- **Locked plans.** Plans with status `started` or `done` reject changes to `start_time` and `remind_before_min`
  with the existing 409 `conflict` message (`updatePlannedWorkout`). Plans that are `planned` or `skipped` accept
  them.
- A start time already in the past is accepted (the plan is stored as given). The app simply schedules nothing for
  it.

### 6.4 API and MCP schema

**Schemas** (`backend/src/plans/service.ts`):

- `CreatePlanInput`:
  ```ts
  start_time: z.string().refine(isHhMm, …).optional()
    .describe("Local start time HH:MM in the user's timezone (get_settings.timezone), e.g. \"17:30\". Omit when the time is unknown: the app then sends no reminder and does not hold GTG prompts for this plan."),
  remind_before_min: z.number().int().min(0).max(1440).optional()
    .describe('Minutes before start_time to send the app reminder (0 = at the start, 1440 = 24 hours before). Needs start_time. Omit for no reminder.'),
  ```
- `UpdatePlanInput`: the same two fields, `.nullable().optional()`. Null clears a field (§6.3).
- `ValidatePlanRequest` (`backend/src/shared/plans.ts`, `POST /v1/plans/validate`) gains an optional `start_time`
  (`.nullable().optional()`: null or omitted validates at `preferred_training_time`, like an untimed plan).

**DTO.** `PlannedWorkoutDto` and `get_planned_workouts` return:

- `start_time` and `remind_before_min`;
- two derived, read-only fields, `starts_at` and `remind_at` (ISO instants, or null), so Claude can confirm what it
  set. They are computed from the stored row on each response and never stored.

**Tool descriptions** (`backend/src/mcp/tools/plans.ts`) for `create_planned_workout` and `update_planned_workout`:
"Set start_time when you know when the user will train (their coach notes, preferences or what they told you), and
remind_before_min when they want a reminder. Eddy validates recovery at start_time (otherwise at
preferred_training_time)."

### 6.5 Effect on existing server validation

Server validation runs only inside existing requests: it adds no server-initiated work, and no notification depends
on it.

- Wherever validation places a session, a plan's own `start_time` replaces `preferred_training_time` when set:
  - `validation-service.ts` (the candidate plan) and `plannedSessions`. With per-plan times, the earlier sessions
    (fatigue projection) run from today to the candidate's date and the later ones (straight-arm spacing) from its
    date to two days after; each keeps only the sessions before or after the candidate's start, so two plans on one
    day see each other. The candidate itself and its alternatives (its `variant_group` on its date) are left out;
  - `other-planned.ts:45`;
  - `gtg/repo.ts` `listUpcomingPlannedSessions`, which feeds `TrainingState.gtg[].warning`.
- `preferred_training_time` stays the fallback **for validation only**. Recovery warnings and the stored
  `gtg_fatigue` warning are then projected to the real session time.
- A plan whose time is changed later in the app (by sync) keeps its stored warnings until its next MCP update. The
  sync path does not re-run validation; that behaviour is unchanged.

### 6.6 Claude guidance

**`backend/src/mcp/instructions.ts`** gets a new bullet:

> When you create or update a plan, set start_time (local HH:MM) if you know when the user trains that day (coach
> notes, preferences, or what they told you), and remind_before_min if they want a reminder (ask once and record it
> in coach_notes, e.g. "remind 30 min before"). Without start_time the app sends no reminder and does not hold GTG
> prompts before the session. Never guess a time.

**The GTG bullet** adds:

> With pause_before_sessions on (get_settings.notifications.gtg) and a start_time on the plan, the app itself holds
> GTG prompts on the same muscles before the session (all day when the plan carries gtg_fatigue). You may accept
> gtg_fatigue for a timed plan instead of pausing the program. Use update_gtg_program(paused_until) to skip prompts
> manually.

**`backend/src/mcp/morning-plan.ts`, step 7** reads: "…with a short name, the doc, the equipment_profile,
start_time and remind_before_min when the coach notes or preferences give them, and a rationale…"

**`skills/eddy-coach/SKILL.md`:**

- §5 step 2's "Include:" list gains: "`start_time` (local HH:MM) when the coach notes or the athlete give a time for
  this weekday, and `remind_before_min` when the coach notes record a reminder preference; omit both otherwise".
- §1 notes that `preferred_training_time` is only the fallback for recovery projection when a plan has no
  `start_time`.

### 6.7 How the app schedules the reminder

`WorkoutReminderScheduler` (pure, `ios/Eddy/Core/Notifications/WorkoutReminderScheduler.swift`) runs on every
reschedule (§7.3).

**Input.** Planned workouts with `status == planned`, `startTime != nil`, `remindBeforeMin != nil` and a date from
today to +3 days, plus the settings time zone and prefs. If any plan of a date and `variant_group` is `started` or
`done`, the session is happening: the group's other variants get no reminder (and hold no GTG prompts, §9.5).

**Fire time.** `PlanTime.instant(date, startTime, tz) − remindBeforeMin × 60`. A fire time already in the past gets
nothing. Plan-ready (§8.4) covers a plan that arrives too late for its reminder.

**Variant groups.** Two or more planned plans that share a `variant_group` on the same date produce one reminder:

- at the **earliest** reminder instant among them;
- identifier `plan.remind.<date>.<variant_group>` (the date keeps a group label reused on another day from replacing
  it);
- copy that names the options.

Every other plan, including the only planned member left in a group, gets its own reminder, `plan.remind.<plan id>`.
Editing a time in the app ("Time and reminder…") writes it to every planned variant of that date and group, since
they share one reminder. Two separate sessions on one day (a morning run and
an evening lift) therefore remind separately.

**When a reminder is removed.**

- On the next reschedule after the plan becomes `started`, `done` or `skipped`, is deleted, or loses its time or
  reminder. This applies whether the change happened locally or arrived by sync.
- Stable identifiers mean a moved plan replaces its reminder instead of duplicating it.
- A pending reminder snooze (`….snooze`) is removed once none of its plans is still `planned`.

**Category `PLAN_REMINDER`.** Actions:

- **Start** (`.foreground`): opens Today and starts the plan through `TodayActions.start`. For a variant group it
  opens Today without starting, so the user can pick; for a plan dated another day (in the settings time zone) too.
- **In N min** (`workout_reminders.snooze_min`, default 15): a one-off `plan.remind.<id>.snooze` notification.
- **Skip today** (`.destructive`, runs in the background): `TodayActions.skip` for the plan or each variant, then
  a sync that the action waits for (iOS may suspend the app as soon as it returns).

**Category `PLAN_REMINDER.day_before`.** A reminder that fires on an earlier local date than its plan (e.g.
`remind_before_min` 1440) uses it: **In N min** and **Skip**, no Start, which would start tomorrow's session now.

| Case | Title | Body |
|---|---|---|
| One plan, 30 min before | Push A at 17:30 | Chest 94%, shoulders 91% recovered. *(the plan's `rationale`, else "6 exercises · 18 sets")* |
| Variant group | Today's session at 17:30 | Pull (Gym) or Pull (Home): open Eddy to pick. |
| `remind_before_min = 0` | Push A starts now | 6 exercises · 18 sets |
| `remind_before_min = 1440` | Tomorrow: Push A at 17:30 | *(rationale)* |

**Editing in the app.** The Today plan card menu (`ios/Eddy/Features/Today/PlanCardView.swift`) gets **Time and
reminder…**, shown only while the plan is `planned`. It opens a sheet with:

- a time picker plus a "No set time" option;
- a reminder picker: None, At start, 15 min, 30 min, 1 h, 2 h, 24 h before. Turning a time on for an untimed plan
  pre-fills `workout_reminders.default_remind_before_min`; a plan's own reminder (or its absence) always wins.

The sheet writes `startTime` and `remindBeforeMin` on the plan, touches it, and syncs. The same §6.3 rules apply, and
the reminder picker is disabled without a time.

## 7. Scheduling architecture

### 7.1 Everything on the device

Every notification is computed on the device from synced data:

- programs, GTG sets, plans (with `start_time` and `remind_before_min`) and settings, from SwiftData.

The backend stores and returns rows. It never sends, schedules or computes a notification.

This works offline and in free-signing builds. It reuses GTG's proven 72-hour local schedule, and local triggers
fire on time.

### 7.2 Components (iOS)

```
ios/Eddy/Core/Notifications/
  NotificationPrefs.swift              Codable prefs + defaults + JSON merge
  NotificationIdentifiers.swift        every prefix/id/category in one place
  NotificationPermissionService.swift  §5.3
  NotificationCenterClient.swift       protocol + System impl + (tests) fake; replaces GTGNotificationCenter
  NotificationBudget.swift             pure: splits the 64-request cap across categories (§7.4)
  NotificationCoordinator.swift        @MainActor; serialised rescheduleAll() → each scheduler; one SerialJobQueue
  EddyNotificationDelegate.swift       replaces GTGNotificationDelegate; routes by category
  PlanTime.swift                       pure: (date, HH:MM, tz) → instant, DST rule = server's planStartEpoch
  WorkoutReminderScheduler.swift       pure: plans + prefs + tz → [ReminderRequest]   (§6.7)
  PlanReadyDetector.swift              pure: (before, after) plan snapshots → plan-ready events
ios/Eddy/Core/GTG/                     (existing; extended)
  GTGHoldPlanner.swift                 pure: timed plans + programs + muscles → hold windows (§9.5)
  NotificationScheduler.swift          + paused_until, hold windows, snooze
  GTGNotificationContent.swift         + dynamic categories, progress body, snooze action
ios/Eddy/Core/LiveWorkout/
  LiveWorkoutCursor.swift              pure: next set to do (supersets, per-side, skips)
  WorkoutActivityController.swift      start/update/end/reconcile the workout Live Activity
  GTGDayActivityController.swift       the same for the GTG day activity
ios/Shared/
  WorkoutActivityAttributes.swift      replaces RestTimerAttributes.swift
  GTGDayAttributes.swift
  LiveWorkoutIntents.swift             LiveActivityIntent types (compiled into both targets)
ios/EddyWidgets/
  WorkoutLiveActivity.swift            replaces RestTimerLiveActivity.swift
  GTGDayLiveActivity.swift
```

`AppModel` gains `let notifications: NotificationCoordinator` and `let permissions: NotificationPermissionService`.
`gtg: GTGNotificationService` becomes one of the coordinator's schedulers.

### 7.3 When schedules are recomputed

`NotificationCoordinator.rescheduleAll(reason:)` runs one recompute at a time, on the one `SerialJobQueue` that
`GTGNotificationService` also uses for snoozes and sign-out removal. It is the app's only way to reschedule: GTG logs,
pauses, program edits and guided sessions call it too, so reminders and GTG never run side by side (each would size
its budget without the other's requests, and overlapping category writes could drop one). One recompute writes the
reminder and GTG categories in a single `setNotificationCategories` call, then reschedules reminders, then GTG. Each
scheduler replaces only its own identifier prefix. While signing out, reschedules do nothing, so none can add the old
account's notifications back between `removeAll()` and the wipe.

| Trigger | Today | New |
|---|---|---|
| Sign-in, launch, the app becoming active | GTG only (`GTGLifecycleModifier`) | All categories |
| Background refresh (`AppModel.handleAppRefresh`) | GTG top-up | All categories, then `PlanReadyDetector` |
| A GTG program changes | GTG | GTG, and the GTG day activity |
| Today's GTG sets change (lock screen, Today card or sync) | — | GTG (progress body), and the GTG day activity |
| `planned_workouts` change (status, date, `start_time`, `remind_before_min` or doc; local or by sync) | — | Reminders, plan-ready, GTG holds |
| `user_settings` change (`notifications`, `timezone`) | — (a time-zone change waits for the next open; the M8 deferred minor) | All categories |
| `NSSystemTimeZoneDidChange`, `UIApplication.significantTimeChangeNotification` | — | All categories |
| A workout or guided session starts or finishes | GTG suppress and restore | Plus the workout Live Activity start and end, and hiding or showing the GTG day activity |
| Permission change | — | All categories |
| Sign-out or account switch (`AppModel.resetAccountState`) | `gtg.removeAll()` | `notifications.removeAll()`: every Eddy notification pending or delivered, and every Live Activity ended at once |

`GTGLifecycleModifier` becomes `NotificationLifecycleModifier`. It gains `@Query`s for today's `GTGSet` rows, for
`PlannedWorkout` rows from today to +3 days, and for `UserSettings`.

### 7.4 The 64-request budget

`NotificationBudget.allocate(pendingOutsideScheduler:)` is pure and keeps the total at 60 or fewer. It fills
categories in priority order:

1. Rest over (1), and guided cues (up to 20, only while a guided session runs; GTG is already suppressed then).
2. GTG snooze and reminder snooze (1 each).
3. Workout reminders (up to 6).
4. GTG hold notes (up to 3).
5. GTG prompts get the rest, up to 56. This replaces `NotificationScheduler.budget(otherPending:)`.

### 7.5 Time zone

Every schedule, including plan start times, uses `user_settings.timezone`, as the engine and GTG already do. When
the phone's time zone differs, `NotificationSettingsView` shows:

> Your iPhone is in Europe/London but Eddy uses Australia/Sydney. Notifications follow Australia/Sydney.
> **[Switch to Europe/London]**

## 8. Live workout notifications

### 8.1 Live Activity (iOS)

`ios/Shared/WorkoutActivityAttributes.swift` replaces `RestTimerAttributes`:

```swift
struct WorkoutActivityAttributes: ActivityAttributes {
    var workoutId: String          // UUID wire string
    var workoutName: String
    var startedAt: Date
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case ready, resting, restPaused, finished }
        var phase: Phase
        var exerciseName: String          // "Bench Press"
        var setLabel: String              // "Set 3 of 4" / "Set 2 of 3 · Left" / "Warm-up 1"
        var target: String?               // "80 kg × 6–8" / "Hold 30 s" / "BW × 8–12"
        var previous: String?             // "Last: 80 × 8"
        var nextUp: String?               // "Next: Barbell Row · 60 kg × 8"
        var nextSetId: String?            // the set Done would complete; nil when every set is ticked
        var restEndsAt: Date?             // .resting
        var restRemainingS: Int?          // .restPaused
        var restTotalS: Int?
        var completedSets: Int
        var totalSets: Int
    }
}
```

A pure `WorkoutActivityState.make(session:cursor:timer:formatter:)` builds the state. A test keeps it under 2 KB
(ActivityKit's limit is 4 KB).

**Lifecycle (`WorkoutActivityController`).**

- **Start.** In `AppModel.startEmptyWorkout`, `startWorkout(routine:)` and `TodayActions.start`, when the master
  switch, `live_workout.live_activity` and `areActivitiesEnabled` are all on. `pushType: nil`: updates are local
  only.
- **Update.**
  - When a session change moves the cursor: complete, uncomplete, add or remove a set or exercise, swap, reorder.
  - On rest start, adjust, pause, resume and skip. `RestTimerController` calls the controller in place of
    `RestAlertPresenting.show`.
  - At most once every 0.5 s.
- **Rest over.** While resting, `staleDate = restEndsAt`. When the content goes stale the widget shows "Go". The "Rest
  over" notification supplies the sound.
- **End.**
  - On finish: a final state, ended with dismissal `.immediate` when `live_workout.finished_dismiss_min` is 0 (the
    default), else `.after` that many minutes.
  - On discard or sign-out: immediately.
- **Reconcile.** Runs at launch, when the app becomes active, and inside every intent.
  - With no active workout, end every activity.
  - Otherwise adopt the activity whose `workoutId` matches, and end the others.
  - Also end any leftover `RestTimerAttributes` activity, once.
  - This fixes the duplicate activity left by `SystemRestAlertPresenter`.
- **ActivityKit's 8-hour limit.** The existing 4-hour stale-workout rule (`NotificationScheduler.staleWorkoutAfter`)
  already covers it.

**Cursor (`LiveWorkoutCursor`, pure).** The next set is the first incomplete set that has not been skipped:

- in exercise order;
- inside a superset, round-robin (A1, B1, A2, B2), matching `restSeconds(after:)`;
- per-side rows one after the other.

"Skip set" adds the set id to `WorkoutSession.skippedSetIds`. That list is saved in UserDefaults under
`eddy.liveWorkout.skipped.<workoutId>` so it survives the app being killed. It never syncs.

**Presentation** (`ios/EddyWidgets/WorkoutLiveActivity.swift`):

| Phase | Lock screen | Dynamic Island compact / expanded | Buttons (`Button(intent:)`) |
|---|---|---|---|
| `ready` | **Bench Press** · Set 3 of 4<br>80 kg × 6–8 · Last: 80 × 8<br>`11 of 18 sets · 0:34:12` | `🏋 3/4` · `80×6–8` / name, target, previous | **Done set** · **Skip** |
| `resting` | **Rest** `1:42` (`Text(timerInterval:)`, with a progress ring)<br>Next: Bench Press · Set 3 of 4 · 80 kg × 6–8 | `⏱ 1:42` / countdown and next set | **Pause** · **+15 s** · **Skip rest** |
| `restPaused` | **Rest paused** `1:42`<br>Next: … | `⏸ 1:42` | **Resume** · **Skip rest** |
| stale (rest ended) | **Go** · Bench Press · Set 3 of 4<br>80 kg × 6–8 | `▶ 3/4` | **Done set** · **Skip** |
| `finished` | **Workout done** · 52 min · 18 sets · 6,420 kg | `✓` | none |

### 8.2 Interactive intents

`ios/Shared/LiveWorkoutIntents.swift` holds four `LiveActivityIntent`s. They run **in the app process**, and iOS
launches the app in the background when needed, so no App Group store is required.

| Intent | Parameters | Effect |
|---|---|---|
| `CompleteSetIntent` | `workoutId`, `setId` | `session.complete(set, fallback: previous)`, then starts the rest as `LiveWorkoutView`'s `onCompleted` does. |
| `SkipIntent` | `workoutId`, `setId?` | When ready: skip the set (cursor). When resting: `restTimer.skip()`. |
| `AdjustRestIntent` | `workoutId`, `seconds` | `restTimer.adjust(by:)`; the button's step is `live_workout.rest_adjust_s`. |
| `ToggleRestPauseIntent` | `workoutId` | The new `RestTimerState.pause(now:)` and `resume(now:)`. |

**Running an intent.**

- Each intent's `perform()` hops to the main actor and finds the live session through a `LiveWorkoutCommandHandler`
  registered with `AppDependencyManager.shared` in `EddyApp.init`.
  - `AppModel` moves to a process-wide `AppModel.shared`, so a cold background launch can reach it.
  - When no session is open, the handler calls `WorkoutSession.resume(in:)`. After a cold launch (the app was
    swiped away), the rest the Live Activity shows is taken back into the rest timer, so Pause, +N s and Skip rest
    still work.
- **Stale or mismatched ids do nothing.** The intent calls `reconcile()` instead. This also makes double taps safe.
- **After a change.** The handler updates the activity and reschedules `eddy.rest-timer`. The workout is saved to
  SwiftData on every change (`WorkoutSession.commit`).
- `CompleteSetIntent` posts `.eddyLiveWorkoutChanged`, so an open `LiveWorkoutView` refreshes.

### 8.3 Rest-over alert

`eddy.rest-timer` changes as follows:

- **Body:** names the next set ("Next: Bench Press · set 3 of 4 · 80 kg × 6–8").
- **Interruption level:** `.timeSensitive` when the entitlement is present, `time_sensitive` is on and iOS allows
  it; otherwise `.active`.
- **`rest_alert` setting:**
  - `"silent"` sends no sound;
  - `"off"` schedules no notification, though the Live Activity still counts down.
- **In the foreground**, the app plays its own sound and haptic (`SystemRestEndAlert`) and hides the banner (as
  today).
- **Pause and resume:** pausing removes the pending notification, and resuming schedules it again.
- **Lead:** `live_workout.rest_alert_lead_s` (default 0) fires the alert that many seconds before the rest ends.
- **Guided cues** (`GuidedBackgroundCues`) respect `rest_alert` and the master switch.
- **Settings changes** re-apply a pending rest-over alert: turning the master switch off, or setting `rest_alert`
  to `"off"`, removes it, and `"silent"`, `time_sensitive` and the lead apply at once.

### 8.4 Plan ready

**Plan ready** (`PlanReadyDetector`, pure).

- After every sync pull (in the foreground or during background refresh), it compares a snapshot of every
  `planned_workouts` row dated today or later (`id → updatedAt, createdBy, status, startTime, content`) with the last
  one, stored in UserDefaults. `content` is a SHA-256 fingerprint of the plan's name and doc (keys sorted). The
  snapshot reaches past tomorrow so that a plan written days ahead is already known when it rolls into tomorrow at
  midnight, and is not announced as new then.
- A Claude plan for today or tomorrow with status `planned` that is new, or whose content changed, produces **one** notification
  (`plan.ready.<plan id>`; sending it again replaces it). A time, reminder or status edit alone (often the user's own,
  from another device) is not news and sends nothing; neither does a snapshot stored by an earlier build.
- Nothing is sent when the plan's own reminder fires within 15 minutes, or when the app is in the foreground.
- Delivery depends on when iOS runs background refresh. That is opportunistic, roughly hourly
  (`BackgroundRefresh.schedule`). This limit is accepted under decision 1.

| Case | Title | Body |
|---|---|---|
| Today, timed, with reminder | Today's plan is ready | Pull + core at 17:30, reminder 30 min before. Lats 92% recovered. |
| Today, untimed | Today's plan is ready | Pull + core. Lats 92% recovered. |
| Tomorrow | Tomorrow's plan is ready | Pull + core at 07:00. |

### 8.5 One tick: what to do now

The workout Live Activity always shows the one thing to do now and one big tick, an inverse block (primary fill,
background-coloured check), that does it. `WorkoutActivityNow` (pure, `ios/Shared/LiveActivityNow.swift`) derives it
from the content state, so the lock screen, the Dynamic Island (expanded, compact, minimal) and the tests agree.

| State | Shows | Tick | Secondary (fine-line) |
|---|---|---|---|
| A set is next | `SET 3/4` (or `WARM-UP 1/2`, `NEXT EXERCISE · SET 1/3`) · Pull-up · `8 reps @ RIR 2` · Last: … | `CompleteSetIntent`: the set as prescribed (the plan's reps, the top of a range, beat last time's; an empty load takes last time's), then the rest starts | Skip set |
| Resting | `REST` · countdown · Next: Pull-up · Set 3/4 · 8 reps @ RIR 2 | `SkipIntent` without a set: the rest ends and the next set shows | +N s · Pause |
| Rest paused | `REST PAUSED` · remaining · Next: … | ends the rest | Resume |
| Rest over (stale) | `GO · SET 3/4` · Pull-up · … | logs the set as prescribed | Skip set |
| Every set ticked | `ALL SETS DONE` · Finish in Eddy | none | none |
| Finished | `DONE` · Workout done · summary | none (an outlined check) | none |

- Set labels read "Set 3/4", "Warm-up 1/2", "Set 2/3 · Left". Bodyweight targets read "8–12 reps"; with "Log effort
  (RIR)" on, a working set's prescribed effort follows ("@ RIR 2"). `startsExercise` marks the first set of an
  exercise for "Next exercise".
- A tick is idempotent: a second tap on a completed set id, or "end rest" with no rest running, does nothing.
- The tick plays the set-logged sound and haptic only when the app is in front (§5.4).

## 9. Grease-the-groove notifications

### 9.1 Prompt content and actions

These extend `GTGNotificationContent`.

**Dynamic categories.**

- `GTG_PROMPT` stays registered for prompts already pending.
- New single-program prompts use `GTG_PROMPT.r<reps>`, so the action reads **Done · 5 reps**.
- Merged prompts (two programs due at the same time) use `GTG_PROMPT.multi`, which reads **Done (both)**.
- Categories are registered again during `rescheduleAll`, in the same call as the reminder categories. The delegate
  matches the `GTG_PROMPT` prefix.

**Actions, in order:**

1. **Done · N reps**
2. **Other reps…**
3. **Snooze 15 min** (the length follows `snooze_min`)
4. **Skip**

All four run in the background.

**Progress body** (`show_progress`).

- A same-day prompt reads "Pull-ups × 5 · 4 sets (20 reps) today", counted with `GTGStats.today` when scheduled.
- A prompt for a later day has no count.
- Every change to today's sets reschedules (§7.3), so pending prompts stay current.

**`userInfo`** gains `prompt_at`, which is saved as `GTGSet.promptAt` (§9.3).

**`summaryArgument = "Grease the groove"`** groups the stack of prompts.

| Case | Title | Body |
|---|---|---|
| Prompt | Grease the groove | Pull-ups × 5 · 4 sets (20 reps) today |
| Merged | Grease the groove | Pull-ups × 5 · Push-ups × 10 |
| Snoozed | Grease the groove (snoozed) | Pull-ups × 5 |
| Bad reply (existing) | Couldn't log that | “abc” isn't a rep count. Reply with a number like 6, or one per exercise like 5,8. Pull-ups × 5 |
| Hold note (opt-in, passive) | GTG held until 19:30 | Pull day at 17:30 trains your lats. Prompts resume after it. |

### 9.2 Snooze

`GTG_SNOOZE` schedules a `gtgsnooze.<epoch>` notification at `now + snooze_min`, for the same programs. It is
skipped when:

- a regular prompt for any of those programs comes within `snooze_min + 5` minutes;
- it would land inside a hold (§9.5) or a manual pause;
- it would land after the window end plus half the interval.

Only one snooze is pending at a time, and a new one replaces the old. A skipped snooze leaves a pending one in place.
A snooze logs nothing.

### 9.3 Logging twice from two devices

- `GTGLogStore.log` writes `promptAt` from the notification.
- The server's `naturalKey ['program_id', 'prompt_at']` rejects a second row with `duplicate: …` (the sync service's
  existing behaviour).
- The iOS `SyncEngine` handles a `duplicate:` rejection for `gtg_sets` by **deleting the local row**, not by storing
  a `RejectedChange`, but only when that set has a `prompt_at` (any other set is kept as a `RejectedChange`). The
  winning row arrives on the next pull.
- A deleted set (tombstone) holds no key: the server's lookup skips deleted rows and the unique index covers only
  live ones, so deleting an answer on one device never turns another device's answer into a duplicate. This holds
  within one push too: a tombstone in the push that wins last-writer-wins frees its set's key and prompt for the other
  rows of that push (both checks below skip it), and it is written before them in the batch, so a set the user
  deleted offline never makes the set logged in its place a duplicate.
- `GTGLogStore` also refuses a second `(programId, promptAt)` that is already stored locally, for example from the
  Watch and the phone.
- A snooze (§9.2) and an "Other reps…" retry carry the original prompt's `prompt_at`, so answering them still keeps
  one row across devices.
- Sets logged from Today, from MCP, or from the GTG Live Activity button keep `prompt_at = null` and are never
  rejected.

**With adaptive schedules (§9.8).** Two devices can briefly show *different* prompts for the same slot: the phone
re-anchored on a set the watch (or iPad) has not pulled yet, so one prompts at 10:20 and the other at 10:00. The
natural key alone would keep both answers. The decision:

- **`prompt_at` stays the identity of the prompt as delivered** (the instant in the notification's `userInfo`, kept
  by snoozes and retries). The natural key and its unique index are unchanged and still catch the common case, where
  both devices had synced before scheduling and show the same prompt.
- **A prompt can be answered only until the next set is logged.** Every logged set restarts the adaptive schedule, so
  a prompt delivered before it is obsolete. `gtgAnswersConflict` (server) / `GTGSchedule.answersConflict` (iOS) say
  an answer Y (prompt `pY`, logged `tY`) duplicates a live set X of the same program when:
  - X answered a prompt too and the two prompt-to-answer spans overlap: `pX ≤ tY` and `pY ≤ tX` (equal prompts are
    the special case; it holds in either arrival order);
  - X has no prompt (Today, the Live Activity, MCP) and was logged between Y's prompt and Y's answer: `pY ≤ tX ≤ tY`.
- **Server:** the sync push checks a *new* `gtg_sets` row with a `prompt_at` against the stored live sets of its
  program (`backend/src/sync/gtg-prompts.ts`, after the natural key) and rejects it as
  `duplicate: prompt already answered by <id>`. The iOS `SyncEngine` already deletes the local copy on any
  `duplicate:` for a set with a `prompt_at`; the winner arrives on the next pull. Sets without a prompt are never
  rejected (that check is order-dependent only for them, and at worst keeps the double count the natural key alone
  would have kept). The check reads before the write, so two pushes at the same moment (or two answers in one push)
  could both pass it; after the write, each new answer is checked again against the sets written before it (lower
  `server_seq`), and a conflicting one is tombstoned and reported with the same `duplicate:` reason
  (`dropRacedAnswers`). D1 serialises writes, so the later writer always sees the earlier set and the earlier set
  stays.
- **Device:** `GTGLogStore` refuses the same answers locally (any set this device knows, logged since the prompt). On
  every GTG reschedule, including the one after a sync brings another device's set, delivered prompts and pending
  snoozes whose programs all have a set logged at or after their `prompt_at` are removed
  (`GTGSchedule.staleIdentifiers`), so the stale 10:00 prompt leaves the watch's lock screen as soon as it syncs.
- **Rejected alternative:** deriving the slot from synced sets (for example "the n-th prompt after the last set").
  Two unsynced devices would derive the same n from different anchors and collide on legitimate sets, and an older
  build has no slot at all.

### 9.4 Manual pause

`gtg_programs.paused_until` is a persisted user choice.

- **GTG detail screen:** **Pause until tomorrow** (next local midnight) and **Resume**. The GTG Live Activity has
  no pause button (its only action is `LogGTGSetIntent`).
- **MCP:** `update_gtg_program` takes `paused_until: ISO | "tomorrow" | null` (§11).
- **Effect on prompts:**
  - `NotificationScheduler.prompts` drops prompts before `paused_until`.
  - The engine's existing prompt projection does the same, inside the requests where it already runs, so stored
    `gtg_fatigue` warnings agree.
  - A `paused_until` in the past behaves like null.

### 9.5 Holding prompts before planned sessions (on the device)

**`GTGHoldPlanner`** (pure, `ios/Eddy/Core/GTG/GTGHoldPlanner.swift`) runs inside the GTG reschedule.

**Inputs**, all from synced or local data:

- active `GTGProgram`s;
- `PlannedWorkout`s with `status == planned` and a `startTime`, dated from yesterday (a late session's resume can
  cross midnight) to today + ⌈`horizon_h` / 24⌉ + 1 days (the prompt horizon, plus a session early the next day that
  holds from the evening before), excluding every variant of a date and `variant_group` that has a `started` or
  `done` member;
- each `Exercise.primaryMuscleIds` (`ios/Eddy/Core/Models/Exercise.swift`);
- the plan's `TemplateDoc` main blocks, using the server rule's filter: items with only warm-up sets do not count;
- the plan's stored `warnings` (`PlannedWorkout.warnings`);
- the prefs `gtg.pause_before_sessions` and `gtg.pause_lead_h`;
- the settings time zone.

**Rule**, for each timed plan P with start S = `PlanTime.instant(P.date, P.startTime, tz)`:

1. Find the programs whose exercise's primary muscles overlap the primary muscles of P's main-block exercises.
2. For each such program G, hold its prompts from `from` until `S + resume_after_h`:
   - `from` = `S − pause_lead_h`, normally;
   - `from` = the start of P's local day when `fatigue_hold_all_day` is on and P's stored `engine_warnings` holds a
     `gtg_fatigue` warning whose `exercise_id` is G's exercise.
3. Merge each program's windows.

**About the `gtg_fatigue` signal.**

- The warning is plain data stored on the plan row. Plan validation writes it when Claude creates or updates the
  plan.
- The hold works without it: plans with no warnings, or plans the app changed, just use the lead-time rule.

**Applying the holds.**

- `NotificationScheduler.prompts` takes `holds: [UUID: [DateInterval]]` and drops only the held program's share of a
  merged prompt.
- Starting the workout still suppresses all prompts until local midnight (`suppressUntil`, unchanged), so `S + 2 h`
  only matters when the session starts late or not at all.
- A hold disappears on the next reschedule after the plan is started, done, skipped, deleted, or loses its start
  time.

**Untimed plans never cause a hold.** This follows decision 3: no fallback time.

**What the user sees.**

- The GTG Today card and the GTG Live Activity show: "Held 13:30–19:30 · Pull day at 17:30 (same muscles: lats)".
- The optional hold note (§9.1) is sent at `from`.

**Server.** No change beyond §9.4. The engine computes and returns no hold windows.

### 9.6 GTG day Live Activity

**Attributes.** `GTGDayAttributes` has `date` and `timezone`. Its `ContentState` holds:

- `programs`: up to 3 entries of `{ id, name, repsPerSet, setsToday, repsToday }`;
- `nextPromptAt`;
- `heldUntil`;
- `holdReason`.

**Start.** Starting a Live Activity needs the app in the foreground. It starts when the app becomes active inside an
active program's window today, with:

- `gtg.live_activity` on;
- notifications enabled;
- Live Activities enabled;
- no live workout running.

Whether the **Done** action of a background notification may also start it is spike S1 (§10.4). The activity is
never started remotely (decision 1).

**Update.** After every GTG log (notification action, Today card or intent), and whenever a hold, a pause or the next
prompt changes.

**End.**

- When the latest window ends, showing "Today: 9 sets · 45 reps".
- Hidden when a workout starts.
- On sign-out.
- At the 8-hour limit. It is not restarted until the app is next opened.

**Copy.**

- **Lock screen:** **Grease the groove** · "Pull-ups 4 sets · 20 reps" · "Next prompt 14:00" with a countdown.
- **Button:** **+5 Pull-ups** (`LogGTGSetIntent`, a `LiveActivityIntent`, `prompt_at = nil`).
- **Held:** "Held until 19:30 · Pull day at 17:30".

**Tick and progress (added).** Each program row shows "4/9 sets · 20 reps" against today's prompts by its window
(`GTGDayAttributes.Program.targetSets`, `GTGStats.dailyTarget`; holds and pauses do not lower it) and has an inverse
tick block "✓ +5" (`LogGTGSetIntent`). Programs that prompt today take the 3 slots first. The next prompt is
`GTGScheduleInput.nextPrompt` (the adaptive schedule of §9.8; pauses, holds and an open workout count). The content
goes stale at the end of a hold or at the next prompt, so the widget redraws and shows the next countdown or "Prompt
due" until the app updates it.
The activity also starts (in the window, with the settings above) when the app comes to the foreground or the Today
tick logs a set.

### 9.7 Today GTG card

On a day with an active GTG program that runs today and is not paused past the end of today's window
(`GTGStats.dueToday`), Today's first section is the GTG card (`GTGTodayCard`):

- **Header:** "GREASE THE GROOVE", "Next prompt 14:00" and a live monospaced countdown. The next prompt is
  `GTGScheduleInput.today` (`GTGStats.today`): the adaptive schedule from today's sets (§9.8), manual pauses, holds
  before planned sessions and an open workout all count, so the countdown is the time the schedule really uses. Only
  today's prompts count down (days run midnight to midnight in the settings time zone): once today's GTG is done
  (every program's target reached, or no prompt of its schedule left today) the header reads "DONE FOR TODAY", and
  with no prompt left today for another reason (a hold or a workout to the end of the day) it shows nothing; never a
  countdown to a later day. Train → GTG, the program screen and the GTG day Live Activity (§9.6: its finished
  summary until the window closes; not started on a day already done) follow the same rule.
- **A row per program:** name, "4/9 sets · 20/45 reps today" with a thin progress line, the hold or pause, the
  fit-the-window shortfall ("2 sets won't fit before 17:00 at 30 min apart", §9.8), the engine's warning, the
  program's own next prompt when several are shown, and a max suggestion row when one is pending. Tapping the row
  opens the program.
- **The tick:** an inverse block "✓ +5". It logs one set at `reps_per_set` with `prompt_at = null` (§9.3: never
  rejected; like every set it moves the adaptive schedule, §9.8), plays the GTG-logged sound, a `.success` haptic and a bounce, and shows an outlined state for a
  moment (a second tap waits for it). The GTG day Live Activity updates at once, before the sync.

### 9.8 Adaptive schedule (rest-based or fit the window)

The prompt schedule follows the sets actually logged, from any path: a notification answer (Done, Other reps, Skip),
the Today tick, the GTG Live Activity tick, the program screen's "Log N reps now", MCP `log_gtg_set`, or another
device by sync. Each program chooses how, in `gtg_programs.schedule_mode` (set up and edited in the GTG program
editor, and by `create_gtg_program` / `update_gtg_program`).

**One algorithm, two ports.** `backend/src/engine/gtg-schedule.ts` (`gtgDaySchedule`) and
`ios/Eddy/Core/GTG/GTGSchedule.swift` (`GTGSchedule.day`) compute one local day of one program from that day's
*answers* (the program's live done or skipped sets). Both test suites run
`ios/EddyTests/Fixtures/gtg-schedule-cases.json` (early and late sets, skips, the window end, a pause, the minimum
spacing, both DST changes, New York). Change both and the fixture together.

- **Before the first answer of the day** both modes use the window's wall-clock grid, as before: `window_start`,
  `+interval` … ≤ `window_end` (DST gaps skipped, repeats once). The day's **target** is the grid's count
  (`GTGStats.dailyTarget`; there is no separate target column).
- **`rest` (the default).** The next prompt is the latest answer + `interval_min`, then every `interval_min`, kept
  inside [`window_start`, `window_end`]. Hourly, set logged at 09:30 → 10:30, 11:30 … 16:30 (not 10:00). Logged at
  09:10 → 10:10 … 16:10. A set at 08:30, before the window, makes the first prompt 09:30. Never past the window end,
  and nothing more once the target is done (sets logged ahead of the prompts can finish the day early).
- **`fit_window`.** After each answer, the sets still to do (target − done sets) are spread evenly from the answer
  (or `window_start`, if it came before the window) to `window_end`, the last one at `window_end`. 09:00–17:00
  hourly is 9 sets; set 1 at 09:05 → the other 8 at 10:04, 11:03, 12:03, 13:02, 14:01, 15:01, 16:00, 17:00. Ahead of
  schedule the spacing widens; behind, it narrows, but never below `min(min_spacing_min, interval_min)`. When the
  rest no longer fit, prompts come at that minimum and fewer are sent (`short` counts the rest): one set at 14:00
  with a 30 min minimum → 14:30 … 17:00, 6 prompts, 2 short. The Today card says "2 sets won't fit before 17:00 at
  30 min apart" while the window is open. Nothing more once the target is done.
- **Skips** restart the clock in both modes (the prompt was answered) but do not count toward the target, so
  `fit_window` re-spaces the same number of sets over less time.
- **Arithmetic.** Anchored prompts are integer milliseconds floored to the whole minute; spacing is real elapsed time
  (60 minutes of rest across a DST change), and an anchored day's window bounds use `planStartEpoch` /
  `PlanTime.instant` (a gap time moves forward).
- **Holds, pauses and workouts** drop prompts that fall inside them, exactly as before (§9.4, §9.5); they do not
  re-space the rest. The next logged set does.
- **Answering on time keeps the schedule.** Answering a rest prompt at its time re-anchors on the same chain, and a
  fit-the-window prompt re-spaces the same gaps (to the minute), so the engine's projection (every remaining prompt
  done) stays consistent.

**`min_spacing_min`: a per-program column (default 30, 10–240), not a notification setting.** It is a training
choice that depends on the exercise (pull-ups need more rest between sets than push-ups), it sits next to the mode in
the program editor, MCP sets it with the program, and the engine needs it for the same projection without loading
notification prefs. A value above the interval behaves as the interval (validated range only; the editor's stepper
stops at the interval).

**One source of truth on iOS.** `NotificationScheduler.prompts(…, sets:)` runs `GTGSchedule.day` per program and
day, and everything reads it: pending notifications (`GTGNotificationService`, which passes
`GTGScheduleInput.recentSets`), `GTGScheduleInput.nextPrompt` (the Today card countdown, the program screens and the
GTG day Live Activity's `nextPromptAt`), the snooze check, and the merged prompt instants. Holds, `paused_until` and
an open workout apply as before. Every GTG set change reschedules and refreshes the Live Activity: the logging paths
call `syncAfterGTGLog` (reschedule, then `refreshGTGDayActivity`), and `NotificationLifecycleModifier` watches today's
sets (id, `at`, status, deletion), so a set pulled by sync from another device moves the prompts too. The same
reschedule clears delivered prompts a later set made stale (§9.3).

**Server.** The backend stays persistence-only. `gtgPromptTimes(program, from, to, tz, sets)` uses the same
algorithm, so `gtg_fatigue` counts the prompts left after the last logged set, and `get_gtg_summary` returns
`schedule_mode`, `min_spacing_min` and `next_prompt_at` (the program's own schedule and pause; the app's holds and
workout suppression are device-only).

**Older builds.** An older app omits the two columns when it pushes a program, so the server keeps them (contracts
§12.5). `SyncEngine.contractVersion` is 3, so the first sync of the new build re-pulls everything before pushing and
rows pulled by an older build get the columns. Older builds keep their fixed grid until they update.

## 10. Platform details (iOS)

### 10.1 Entitlements and Info.plist (`ios/project.yml`, `ios/Eddy/Eddy.entitlements`)

| Item | Change | Free signing |
|---|---|---|
| `NSSupportsLiveActivities` | Already `true` | Works |
| `com.apple.developer.usernotifications.time-sensitive` | **Add** to `Eddy.entitlements` | Leave it out of `Eddy.free.entitlements` until a Personal Team is confirmed to sign it (§16 Q7). Without it, `.active` is used. |
| `UIBackgroundModes` | Unchanged (`fetch`) | — |
| `aps-environment` / `remote-notification` | **Not added** (decision 1) | — |
| App Group | Unchanged and not needed: intents run in the app process | Widgets get everything through `ContentState` |

`ios/scripts/check-signing.sh` gains checks for the time-sensitive key in each mode.

### 10.2 Delegate and routing

`EddyNotificationDelegate` replaces `GTGNotificationDelegate`. It is still installed in `AppModel.init`.

- **`didReceive`** routes by category prefix:
  - `GTG_PROMPT*` → the GTG flow, plus Snooze;
  - `PLAN_REMINDER` → Start, In 15 min, or Skip today (`PLAN_REMINDER.day_before`: In 15 min or Skip);
  - a plain tap → an `AppRoute` (`.today`, `.liveWorkout` or `.gtgProgram(id)`), consumed by `RootView`;
    `.liveWorkout` brings a minimised live workout back full screen.
- **`willPresent`**, in the foreground:
  - GTG prompts show a banner with sound;
  - rest-over, reminders, plan-ready and hold notes are hidden.
- **`openSettingsFor`** → `AppRoute.notificationSettings`.

### 10.3 Background behaviour

- Lock-screen actions and intents launch the app in the background.
- Background refresh stays the only periodic wake-up. Its handler calls `rescheduleAll` and `PlanReadyDetector`.
- `RootView` already asks for background refresh when Health is connected or a GTG program is active. It also asks
  whenever workout reminders or plan-ready are on, so a plan Claude writes later is still noticed.

### 10.4 Device spikes

- **S1. Starting a Live Activity from a background notification action.** Expected not to be allowed; confirm on a
  device. If it is allowed, add it as a second way to start the GTG day activity.
- **S2. Rest over in silent mode.** Compare a Time Sensitive notification with AlarmKit (iOS 26), which can sound
  through silent mode. AlarmKit needs `NSAlarmKitUsageDescription` and its own permission. Adopt it only if the user
  asks (§16 Q4).

## 11. API and MCP changes

All of these store, validate and return data. None adds server-initiated work.

**Sync** (`backend/src/db/sync-tables.ts`, `backend/src/sync/service.ts`):

- `user_settings`:
  - add `notifications` to the columns, as JSON;
  - validator: null or `NotificationPrefs`, with lenient unknown keys; failure reason `invalid_notifications`.
- `gtg_programs`: add `paused_until`. Validator: null or a full ISO-8601 instant (date, time with seconds, and `Z`
  or a `±HH:MM` offset; a bare date, a local time or a number is rejected), stored normalised to UTC.
- `gtg_programs` (§9.8, migration `0015_gtg_schedule_mode.sql`): add `schedule_mode` (`'rest'` | `'fit_window'`,
  NOT NULL DEFAULT `'rest'`; reason `invalid_schedule_mode`) and `min_spacing_min` (integer 10–240, NOT NULL DEFAULT
  30; reason `invalid_min_spacing`). A row that omits them keeps the stored values.
- `gtg_sets`:
  - add `prompt_at`, and set `naturalKey: ['program_id', 'prompt_at']`;
  - validator: null or a full ISO-8601 instant, as for `paused_until`;
  - a new answer to a prompt another live set already answered is rejected as `duplicate: prompt already answered by
    <id>` (§9.3, `sync/gtg-prompts.ts`).
- `planned_workouts`: add `start_time` and `remind_before_min`. Validator per §6.3.
- New columns go in `IOS_PENDING_COLUMNS` until the iOS models carry them. Then run `pnpm -C backend
  sync-tables:export` (`test/sync-contract.test.ts` fails while that file is stale).

**REST**

- `POST /v1/plans/validate` accepts an optional `start_time`.
- No new endpoints.

**MCP**

- **`get_settings`** returns `notifications` with defaults applied, plus a `notifications_note`: "Delivery also
  depends on iOS permission and Focus on the user's iPhone, which Eddy's server cannot see."
- **`update_settings`** accepts `notifications`:
  - it uses `NotificationPrefsPatch` and is deep-merged, and a null leaf resets that key to its default;
  - description: "Confirm with the user first";
  - errors are actionable, for example "gtg.pause_lead_h must be 1-12".
- **`create_planned_workout` and `update_planned_workout`** gain `start_time` and `remind_before_min` (§6.4). Their
  responses add `starts_at` and `remind_at`.
- **`get_planned_workouts`** returns the new fields.
- **`update_gtg_program`** accepts `paused_until`, as an ISO instant, `"tomorrow"` or null:
  - `"tomorrow"` means the next local midnight, computed with `loadPlanSettings` for the time zone;
  - a past instant is rejected: "paused_until is in the past; pass null to resume".
- **`create_gtg_program`** uses `notifications.gtg.default_window` when the window is omitted, instead of
  `09:00`/`17:00`/`60`.
- **`get_gtg_summary`** returns `paused_until`, and (§9.8) `schedule_mode`, `min_spacing_min` and `next_prompt_at`.
- **`create_gtg_program` and `update_gtg_program`** (§9.8) take `schedule_mode` (`"rest"` default, or
  `"fit_window"`) and `min_spacing_min` (10–240, default 30). `SERVER_INSTRUCTIONS` and the eddy-coach skill say
  prompts follow logged sets and to ask which mode the user wants.
- **`SERVER_INSTRUCTIONS`, `morning-plan.ts` and `skills/eddy-coach/SKILL.md`** change as described in §6.6.
- **v1.1 §3 rules still apply:**
  - writes go through `writeSyncedRow`;
  - every query is scoped by user;
  - every tool has a test, including user scoping.

## 12. Edge cases

| Case | Behaviour |
|---|---|
| Permission not yet asked, and Claude creates a GTG program or a plan with a reminder | The first time the app is opened, the explanation screen appears (§5.3). Background paths never prompt. |
| Permission denied | Nothing is scheduled. Settings explain why and link to iOS Settings. Live Activities still run if they are enabled. The GTG Today card says "Notifications are off: log from here." |
| Provisional permission | Scheduled and delivered quietly. The banner offers an upgrade. |
| Live Activities turned off while one runs | Ours are ended. Rest-over notifications continue. |
| Master switch turned off during a workout | The live activity ends and rest-over is removed. The in-app rest bar is not affected. |
| App killed mid-workout | The session is saved. The activity stays (up to 8 h), and its buttons launch the app through intents. Rest-over still fires. On the next launch, `resume` and `reconcile()` adopt the activity. |
| Intent for a finished or discarded workout, or a double tap | Does nothing, then `reconcile()`. |
| Plan without `start_time` | No reminder and no GTG hold. Plan-ready still fires, untimed. |
| `remind_before_min` without `start_time` | Rejected by MCP, sync and the app editor (§6.3). |
| `start_time` inside a DST gap (Sydney 02:00–03:00 on the spring-forward day) | It moves one hour later, on both the server (`planStartEpoch`) and the device (`PlanTime`). A test checks they agree. |
| `start_time` repeated at fall-back | The first occurrence is used. |
| Reminder time already past when the plan arrives | No reminder. Plan-ready, if on, names the start time. |
| A reminder 24 hours before (`1440`) or one that crosses midnight | It is an absolute instant, so it works. The copy says "Tomorrow". |
| Plan moved to another date or time | The stable identifier replaces the old reminder and the hold is recomputed. |
| Variants with different times or reminders | One reminder at the earliest reminder time. A hold for each timed variant. |
| Plan started, done, skipped or deleted on another device | Its reminder and hold go away after this device's next sync and reschedule. Until then, at worst a stale reminder fires (the reminder's Start action then refuses with `notStartable`). |
| User edits time or reminder in the app | Synced. Stored engine warnings keep their old projection until the next MCP update (§6.5). |
| Time zone changed in Settings | Rescheduled immediately; fixes the M8 deferred minor. A plan's "17:30" stays 17:30 local in the new zone. |
| Travelling (phone zone ≠ settings zone) | Schedules follow the settings zone. Settings offers to switch (§7.5). |
| GTG prompts in DST gaps or repeats | The grid as today (`wallClock`); prompts anchored on a set count real minutes (§9.8). |
| A set logged on another device that this one has not synced | Until it syncs, this device prompts on its older anchor. Answering both prompts keeps one set (§9.3); the sync's reschedule moves the prompts and clears the stale one. |
| fit_window can no longer fit the day's sets | Prompts at the minimum spacing; the Today card says how many won't fit. |
| Several devices | Prefs sync. Delivery is per device ("Deliver on this iPhone"). Duplicate GTG answers are removed through `prompt_at`. Live workouts stay on one device. |
| Apple Watch | Notifications and actions mirror, including dictated "Other reps…". Live Activities appear in the Smart Stack. |
| Duplicate notifications on one device | Each scheduler replaces its own prefix. Only one snooze is pending. Plan identifiers are stable. |
| Over the 64-notification limit | `NotificationBudget` trims GTG first, keeping the soonest. |
| Background refresh never runs | The 72-hour horizon covers it, and every app open refills. Plan-ready may only arrive when the app is next opened. |
| Sign-out or account switch | `notifications.removeAll()`, all activities ended, and the stored plan-ready snapshot and skipped-set keys cleared. |
| An old build syncing `user_settings` or `planned_workouts` | It leaves out the new columns, and the server keeps the stored values. |
| Upgrading from an old build | Rows the old build pulled lack the new columns locally. `SyncEngine` keeps `eddy.sync.contractVersion` (now 3: 2 for these columns, 3 for §9.8's `schedule_mode` and `min_spacing_min`); when it changes, one full re-pull from cursor 0 runs before anything is pushed, so the next local edit does not write nulls over `start_time`, `remind_before_min`, `notifications` or `paused_until`. Remaining gap: a row edited offline in the old build and first pushed by the new one (its local edit is newer, so the re-pull keeps it) still pushes nulls for the new columns. |
| Unknown prefs keys from a newer client | Kept (raw-JSON merge on iOS, `.loose()` on the server). |
| UI-test mode | Every system call goes through fakes, and nothing is scheduled. |

## 13. Contract changes (update `00-contracts.md` in the PR that makes each)

1. `user_settings.notifications` (JSON, nullable). The zod source of truth is `NotificationPrefs` in
   `backend/src/settings/notifications.ts`.
2. `gtg_programs.paused_until` (ISO, nullable). `gtg_sets.prompt_at` (ISO, nullable), with natural key
   `(program_id, prompt_at)`.
3. `planned_workouts.start_time` ('HH:MM' local, nullable) and `remind_before_min` (0–1440, nullable, requires
   `start_time`). `PlannedWorkoutDto` adds both, plus the derived `starts_at` and `remind_at`. `ValidatePlanRequest`
   adds `start_time`.
4. Engine session time: a plan's `start_time` when set, otherwise `preferred_training_time`. The fallback is used
   for validation only.
5. `EngineGtgProgram.pausedUntil`. The engine's prompt projection skips prompts before it.
5a. §9.8: `gtg_programs.schedule_mode` (`'rest'` | `'fit_window'`, default `'rest'`) and `min_spacing_min`
   (10–240, default 30). `EngineGtgProgram.scheduleMode` / `minSpacingMin`; `gtgPromptTimes` takes the sets and
   follows `engine/gtg-schedule.ts`. `gtg_sets` gains the answered-prompt rejection (§9.3). iOS
   `GTGProgram.scheduleMode` / `minSpacingMin`, `SyncEngine.contractVersion` 3.
6. iOS:
   - `GTGNotificationDelegate` is renamed `EddyNotificationDelegate`;
   - `RestTimerAttributes` is replaced by `WorkoutActivityAttributes`;
   - `AppModel.shared` is added;
   - the GTG hold is computed on the device (`GTGHoldPlanner`).

## 14. Task list

Built in one branch (user decision). Every task comes with its tests, and the branch keeps `pnpm test`,
`pnpm typecheck` and the iOS `xcodebuild test` green.

### Foundation (iOS refactor, no visible change)

| # | Task | Files | Tests |
|---|---|---|---|
| 0.1 | `NotificationIdentifiers`, and `NotificationCenterClient` generalising `GTGNotificationCenter` (with a typealias). | `Core/Notifications/*`, `Core/GTG/GTGNotificationService.swift` | Existing GTG tests unchanged. |
| 0.2 | `NotificationPermissionService`; the four permission call sites go through it; `.providesAppNotificationSettings`. | `RestTimerController.swift`, `GuidedBackgroundCues.swift`, `GTGNotificationService.swift`, `GTGProgramEditorView.swift`, `AppModel.swift` | `NotificationPermissionServiceTests` |
| 0.3 | `EddyNotificationDelegate` (rename and routing) and `AppRoute`. | `Core/Notifications/EddyNotificationDelegate.swift`, `AppModel+GTG.swift`, `RootView.swift` | Existing delegate tests, plus routing tests |
| 0.4 | `NotificationBudget`; `NotificationCoordinator`; `NotificationLifecycleModifier`; `notifications.removeAll()` on sign-out. | `Core/Notifications/*`, `Features/GTG/GTGLifecycleModifier.swift`, `AppModel.swift` | `NotificationBudgetTests`, `AccountResetTests` |

### Settings

| # | Task | Files | Tests |
|---|---|---|---|
| 1.1 (backend) | Migration `0013_notifications.sql`. `NotificationPrefs` zod. `SYNC_TABLES`, `ROW_VALIDATORS`, `IOS_PENDING_COLUMNS`. | `backend/migrations/`, `src/settings/notifications.ts`, `src/db/sync-tables.ts`, `src/sync/service.ts` | `notification-prefs.test.ts`; schema and seq table lists; sync round trip; an old-client partial row keeps `notifications` |
| 1.2 (backend) | `get_settings` and `update_settings` for `notifications`; instructions. | `src/settings/service.ts`, `src/mcp/tools/settings.ts`, `src/mcp/instructions.ts` | `mcp-settings-tools.test.ts` |
| 1.3 (iOS) | `UserSettings.notifications`, `NotificationPrefs`, `SettingsStore.setNotificationPrefs`; sync export. | `Core/Models/UserSettings.swift`, `Core/Notifications/NotificationPrefs.swift`, `Features/Settings/SettingsStore.swift` | `SettingsModelTests`, `NotificationPrefsTests` |
| 1.4 (iOS) | `NotificationSettingsView` and the Settings row. | `Features/Settings/NotificationSettingsView.swift`, `SettingsView.swift` | UI test with a fake permission state; screenshots (light and dark) |
| 1.5 (iOS) | Apply the prefs: master and category switches gate GTG, rest-over and guided cues; "Deliver on this iPhone"; reschedule on settings changes, time-zone changes and significant time changes. | `NotificationScheduler.swift`, `RestTimerController.swift`, `GuidedBackgroundCues.swift`, `NotificationLifecycleModifier` | `NotificationSchedulerTests`, `GTGScheduleInputTests` |

### Plan start time and reminders

| # | Task | Files | Tests |
|---|---|---|---|
| 2.1 (backend) | Migration `0014_plan_start_time.sql`. Schemas, DTO (with `starts_at` and `remind_at`), validation (§6.3), sync validator and `IOS_PENDING_COLUMNS`, `ValidatePlanRequest`. | `src/plans/service.ts`, `src/shared/plans.ts`, `src/db/sync-tables.ts`, `src/sync/service.ts` | `mcp-plan-tools.test.ts` (create and update, clearing, combination error, locked plans, user scoping); `planned-sync.test.ts`, `planned-service.test.ts` |
| 2.2 (backend) | Session time uses `start_time` in validation, other-planned and GTG upcoming sessions. | `src/plans/validation-service.ts`, `src/plans/other-planned.ts`, `src/gtg/repo.ts` | `plan-validate.test.ts` with a timed plan; `engine-gtg-rule.test.ts`; a DST-gap case |
| 2.3 (backend + skill) | Claude guidance (§6.6). | `src/mcp/instructions.ts`, `src/mcp/tools/plans.ts`, `src/mcp/morning-plan.ts`, `skills/eddy-coach/SKILL.md` | `mcp-core.test.ts`, instruction snapshot |
| 2.4 (iOS) | `PlannedWorkout.startTime` and `remindBeforeMin`; `PlanTime`; sync export. | `Core/Models/PlannedWorkout.swift`, `Core/Notifications/PlanTime.swift` | `PlannedWorkoutSyncTests`, `PlanTimeTests` (DST gap and repeat, parity with server fixtures) |
| 2.5 (iOS) | `WorkoutReminderScheduler`, the `PLAN_REMINDER` category and its actions; the Today plan card "Time and reminder…" sheet. | `Core/Notifications/WorkoutReminderScheduler.swift`, the delegate, `TodayActions.swift`, `Features/Today/PlanCardView.swift` | `WorkoutReminderSchedulerTests` (untimed, variants, statuses, past fire time, 1440), `TodayActionsTests` |
| 2.6 (iOS) | `PlanReadyDetector` after sync and background refresh; the `RootView` background-refresh condition. | `Core/Notifications/PlanReadyDetector.swift`, `AppModel+GTG.swift`, `RootView.swift` | `PlanReadyDetectorTests` |

### Live workout

| # | Task | Files | Tests |
|---|---|---|---|
| 3.1 | `RestTimerState.pause` and `resume`; Pause and Resume in the rest bar. | `RestTimer.swift`, `RestTimerController.swift`, `LiveWorkoutView.swift` | `RestTimerTests` |
| 3.2 | `LiveWorkoutCursor`. | `Core/LiveWorkout/LiveWorkoutCursor.swift`, `WorkoutSession.swift` | `LiveWorkoutCursorTests` |
| 3.3 | `WorkoutActivityAttributes`, its state builder, the widget and `WorkoutActivityController` (including reconcile and the old-activity cleanup). | `Shared/`, `EddyWidgets/`, `Core/LiveWorkout/`, `AppModel.swift` | `WorkoutActivityStateTests`, `ActivityReconcilerTests` |
| 3.4 | Intents, `LiveWorkoutCommandHandler`, `AppModel.shared`. | `Shared/LiveWorkoutIntents.swift`, `App/EddyApp.swift`, `App/AppModel.swift` | `LiveWorkoutIntentTests` |
| 3.5 | Rest-over upgrades; the time-sensitive entitlement; `check-signing.sh`. | `RestTimerController.swift`, `Eddy.entitlements`, `scripts/check-signing.sh` | `RestTimerTests`; device checklist |

### GTG

| # | Task | Files | Tests |
|---|---|---|---|
| 4.1 | Dynamic categories, Snooze, the progress body, `prompt_at` in `userInfo`. | `GTGNotificationContent.swift`, the delegate, `GTGNotificationService.swift` | `GTGNotificationContentTests`, `GTGSnoozeTests` |
| 4.2 | `prompt_at` de-duplication: `GTGSet.promptAt`, the local `GTGLogStore` check, and `SyncEngine` dropping duplicates. | `Core/Models/GTGSet.swift`, `GTGLogStore.swift`, `Core/Sync/SyncEngine.swift` | `gtg-prompt-dedupe.test.ts` (backend), `GTGLogStoreTests`, `SyncEngineTests` |
| 4.3 | `paused_until`: model, the iOS scheduler, the engine projection, `update_gtg_program`, and Pause/Resume on the detail screen. | `GTGProgram.swift`, `NotificationScheduler.swift`, `engine/gtg.ts`, `gtg/repo.ts`, `mcp/tools/gtg.ts`, `Features/GTG/GTGProgramDetailView.swift` | `engine-gtg-events.test.ts`, `mcp-gtg.test.ts`, `NotificationSchedulerTests` |
| 4.4 (iOS) | `GTGHoldPlanner`, wired into the scheduler; Today card copy; the optional hold note. Needs 2.4 (plan start times). | `Core/GTG/GTGHoldPlanner.swift`, `NotificationScheduler.swift`, `GTGTodayCard.swift` | `GTGHoldPlannerTests` (overlap and none, the `gtg_fatigue` all-day rule, untimed plans, variants, late start, a DST day, merged prompts) |
| 4.5 (iOS) | GTG day Live Activity and `LogGTGSetIntent`. | `Shared/GTGDayAttributes.swift`, `EddyWidgets/GTGDayLiveActivity.swift`, `Core/LiveWorkout/GTGDayActivityController.swift` | `GTGDayActivityTests` |
| 4.6 | Adaptive schedule (§9.8): `schedule_mode` and `min_spacing_min` (migration 0015, sync, MCP, iOS model and editor), one algorithm on both sides, the answered-prompt rejection and stale-prompt cleanup (§9.3). | `engine/gtg-schedule.ts`, `engine/gtg.ts`, `sync/gtg-prompts.ts`, `mcp/tools/gtg.ts`, `gtg/summary.ts`, `Core/GTG/GTGSchedule.swift`, `NotificationScheduler.swift`, `GTGNotificationService.swift`, `GTGLogStore.swift`, `Features/GTG/*` | `gtg-schedule.test.ts` and `GTGScheduleTests` (shared `gtg-schedule-cases.json`), `GTGAdaptiveRescheduleTests` |

## 15. Testing plan

**Backend (Vitest with `@cloudflare/vitest-pool-workers`).**

- New test files:
  - `notification-prefs.test.ts`;
  - `gtg-prompt-dedupe.test.ts`;
  - `plan-start-time.test.ts`: validation, clearing, the combination rule, locked plans, the sync validator,
    `starts_at` in DST cases, and an old client keeping the columns.
  - `gtg-schedule.test.ts` (§9.8): the shared `gtg-schedule-cases.json` (both modes; early, late and pre-window sets;
    skips; the window end; the minimum spacing and a minimum above the interval; a pause; both DST changes), the
    projection, the answered-prompt rule in both arrival orders, sync validation and an older client keeping the
    columns, and the MCP fields.
- Extended test files:
  - `mcp-settings-tools.test.ts`;
  - `mcp-plan-tools.test.ts`;
  - `mcp-gtg.test.ts`;
  - `engine-gtg-rule.test.ts` (projection to `start_time`);
  - the schema and seq table lists.
- DST fixtures use `Australia/Sydney` on 2026-10-04 and 2027-04-04, as M8 did. The same fixtures are exported for
  the iOS `PlanTime` check against the server.

**iOS (Swift Testing; iPhone 17 Pro, iOS 26.2).**

- New pure tests:
  - `NotificationPrefsTests`, `NotificationBudgetTests`, `PlanTimeTests`;
  - `WorkoutReminderSchedulerTests`, `PlanReadyDetectorTests`, `GTGHoldPlannerTests`, `GTGSnoozeTests`;
  - `LiveWorkoutCursorTests`, `WorkoutActivityStateTests`;
  - `GTGScheduleTests` (§9.8): the same `gtg-schedule-cases.json` as the backend, holds and workouts on top of the
    adaptive schedule, the answered-prompt rule and stale-prompt detection.
- Service tests with fakes: `NotificationPermissionServiceTests`, `ActivityReconcilerTests`,
  `LiveWorkoutIntentTests`, `GTGDayActivityTests`, `GTGAdaptiveRescheduleTests` (a logged or synced set moves the
  pending prompts and their `prompt_at`; the Today card, the Live Activity and the pending prompts agree; stale
  delivered prompts and snoozes are cleared; the log store refuses a superseded answer; the columns sync).
- Extended: `NotificationSchedulerTests`, `GTGNotificationContentTests`, `GTGLogStoreTests`, `SyncEngineTests`,
  `RestTimerTests`, `SettingsModelTests`, `PlannedWorkoutSyncTests`, `TodayActionsTests`, `AccountResetTests`.
- UI tests:
  - the Notifications screen in each permission state;
  - the Today "Time and reminder…" sheet, with the reminder disabled when there is no time.

**Device checklist** (record the results in `docs/superpowers/logs/notifications.md`):

1. **Workout Live Activity.** Use Done set, Skip, Pause, +15 s and Skip rest from the lock screen and the Dynamic
   Island, then again with the app swiped away.
2. **Rest over.** The "Go" state appears and the sound plays on a locked phone, and Time Sensitive gets through a
   Focus.
3. **Kill and relaunch mid-workout.** There is still one activity, and the session resumes.
4. **GTG actions.** With the app killed, use Done · N, Other reps (by Watch dictation), Snooze and Skip. When two
   iPhones answer the same prompt, one set remains after sync.
   With a rest-based hourly program, log a set at 09:30: the pending prompt moves to 10:30, the Today countdown and
   the Live Activity agree. Log on a second iPhone before the first syncs, answer both prompts: one set remains, and
   the stale prompt leaves the first iPhone's lock screen after its sync.
5. **Reminder.** Claude creates a plan for 17:30 with `remind_before_min: 30`:
   - the reminder fires at 17:00;
   - Start, In 15 min and Skip today work;
   - an untimed plan sends nothing.
6. **GTG hold.** A 17:30 pull plan, with a pull-up GTG program active:
   - prompts stop at 13:30, or all day if the plan carries `gtg_fatigue`;
   - the Today card explains why;
   - prompts resume after the workout's day or after 19:30.
7. **Plan ready after background refresh.** Trigger the refresh from the Xcode debugger with
   `_simulateLaunchForTaskWithIdentifier`.
8. **Permission states.** Denied, provisional and lock-screen-off each show their banner.

## 16. Open questions

**Resolved for the build (2026-10-06):** 1 yes (reminders and plan-ready on by default); 2 keep the settings time
zone and offer to switch; 3 Pause pauses only the rest timer; 4 a Time Sensitive notification, no AlarmKit; 5 hold 4 h
before to 2 h after the start, the whole day with `gtg_fatigue`, no hold after heavy sessions, and all of these are
user settings; 6 muscle-ready alerts dropped; 7 the entitlement is in the paid-team entitlements only, so free builds
use `.active`; 8 both the GTG day Live Activity and the "Time and reminder…" editor are built.

The questions as they were asked:

Resolved by the review, so removed:

- the start-time source;
- server push;
- quiet hours;
- a server-computed pause.

Still open:

1. **Defaults for existing users.** Should workout reminders and plan-ready be on by default? Proposed: yes. A
   reminder only fires for plans that carry `remind_before_min`, so the risk is low.
2. **Travelling.** Should notifications and plan times follow the phone's time zone automatically, or keep using
   `user_settings.timezone` and offer to switch? Proposed: keep it and offer to switch.
3. **"Pause" during a live workout.** Should it pause only the rest timer (proposed), or also the workout's duration
   clock? The clock would need `paused_s` on `workouts`.
4. **Rest-over loudness.** Is a Time Sensitive notification enough, or should rest-over use AlarmKit to sound through
   silent mode (spike S2)?
5. **GTG hold tuning.** Is the default `pause_lead_h = 4`, resuming 2 h after the start, right? Should a
   `gtg_fatigue` warning widen the hold to the whole day (proposed), and should prompts also be held after a heavy
   session on the same muscles?
6. **Muscle-ready alerts.** Are they wanted at all? (Resolved: dropped.)
7. **Free signing.** Can a Personal Team sign the Time Sensitive entitlement? If not, free builds use `.active`.
8. **Scope.** Is the GTG day Live Activity wanted, given it starts only when the app is opened inside the window?
   Is the in-app "Time and reminder…" editor on the Today plan card wanted (proposed: yes, so the user can fix a
   time Claude got wrong)?

## 17. Alternatives considered

- **Server push, crons, server-scheduled reminders, and engine-computed GTG pause windows.** Rejected by the user:
  the backend is for persistence only.
- **Quiet hours.** Rejected by the user: iOS Focus and Scheduled Summary handle silencing.
- **`start_time` as an ISO datetime with an offset.** Rejected (§6.1): it repeats `date`, can disagree with it, and
  invites DST and offset errors.
- **An absolute `notify_at`.** Rejected (§6.1): it goes stale when the plan moves and needs cross-field checks.
  `remind_before_min` follows the session.
- **Falling back to `preferred_training_time` for reminders or GTG holds.** Rejected by the user: no time means no
  reminder and no hold.
- **A separate `notification_settings` table.** It would keep notification toggles out of other settings' row-level
  conflicts, but needs a new model, registry entry, wipe entry and MCP join. Kept as a fallback (§5.1).
- **Deterministic GTG set ids instead of a `prompt_at` natural key.** Rejected: ids are UUIDv7 by contract, and the
  natural-key mechanism already exists.
