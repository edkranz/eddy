# Eddy notifications: settings, live workout, grease the groove

- **Date:** 2026-10-06
- **Status:** Draft for review. Nothing is built yet.
- **Extends:** [2026-09-30-aio-fit-design.md](2026-09-30-aio-fit-design.md) (§10 iOS, §10 GTG, §14 rows 1 and 8) and
  [2026-10-05-eddy-v1.1-design.md](2026-10-05-eddy-v1.1-design.md) (§3 MCP parity).
- **Binding contracts:** [00-contracts.md](../plans/00-contracts.md). Where this spec changes a contract, §12 lists the change.

## 1. Summary

Eddy is a native SwiftUI iPhone app (iOS 26, Swift 6, SwiftData) with a Cloudflare Worker backend (Hono and D1) and
an MCP server for Claude. There is no Android or web client. Every notification today is **local**: there is no
APNs push. Three notification features already exist, each built separately:

- a rest-timer Live Activity and a "Rest over" local notification (M1);
- lock-screen cues for the guided mobility player (M7);
- grease-the-groove (GTG) prompts with Done, Skip and "Other reps…" actions, on a rolling 72 h schedule (M8).

None of them has a user setting, each asks for permission on its own, and they share the 64-request iOS cap without
coordinating. This spec adds three things:

1. **Notification settings.** One settings screen with a master switch, a switch per category, quiet hours, GTG
   options and clear permission states. The settings sync, and Claude can read and change them.
2. **A live workout Live Activity.** It replaces the rest-only Live Activity and runs for the whole workout. It shows
   the current exercise, set, target and rest countdown, and has buttons for Done set, Skip and Pause.
3. **Live GTG.** Snooze, rep-specific action titles, today's progress in each prompt, protection against logging the
   same prompt twice, manual pause, **automatic pausing before planned sessions** (the engine already computes
   `gtg_fatigue`), and an optional GTG Live Activity for the day.

The architecture stays **local-first**: iOS schedules every notification from synced data. Server push (APNs) is an
optional last phase, only if a spike shows it works from Workers (§9.4).

## 2. Goals and non-goals

**Goals**

- G1. The user controls every notification Eddy sends from one place. The choices sync across devices and reach
  Claude through `get_settings` and `update_settings`.
- G2. During a workout, the lock screen and Dynamic Island show what to do next. The user can log the set, skip, or
  pause the rest without unlocking.
- G3. GTG prompts are easier to act on (Snooze, "Done · 5 reps"), show progress, never log twice, and pause
  themselves when they would leave a planned session's muscle under 85% recovered.
- G4. One permission flow, one notification delegate and one request budget, so the features stop competing.
- G5. Behaviour stays correct across DST, time-zone changes, quiet hours that cross midnight, a killed app, sign-out,
  and more than one device.

**Non-goals**

- Android, web push or the Notification API. Eddy has no such client (`ios/project.yml`, `TARGETED_DEVICE_FAMILY: "1"`).
- A watchOS app. iPhone notifications and their actions already mirror to Apple Watch, and Live Activities appear
  in the watchOS Smart Stack automatically.
- Social, marketing or streak notifications.
- Focus-filter integration (`SetFocusFilterIntent`). It may come later (§14).
- Replacing GTG's per-program schedule (`window_start`, `window_end`, `interval_min`, `weekdays` stay on
  `gtg_programs`).
- Server push in phases 0–4. Phase 5 adds it only if the spike passes.

## 3. Current state

### 3.1 Platform

| Area | Where | Notes |
|---|---|---|
| iOS app | `ios/Eddy/**`, `ios/project.yml` | SwiftUI on iOS 26.0, Swift 6 with strict concurrency, SwiftData. `UIBackgroundModes: [fetch]`; `NSSupportsLiveActivities: true`. |
| Widget extension | `ios/EddyWidgets/EddyWidgetsBundle.swift`, `RestTimerLiveActivity.swift` | Holds only `RestTimerLiveActivity`. |
| Shared code | `ios/Shared/RestTimerAttributes.swift` | Compiled into the app and the extension. `ContentState { endsAt, detail }`. |
| Entitlements | `ios/Eddy/Eddy.entitlements`, `ios/EddyWidgets/EddyWidgets.entitlements` and the `*.free.entitlements` files | App Group `group.au.eddy.app` (paid team only; free signing has none, and "Nothing reads the group container"). No `aps-environment` and no time-sensitive entitlement. `ios/scripts/check-signing.sh` checks both signing modes. |
| Backend | `backend/src/**`, `backend/wrangler.jsonc` | A Worker with D1. One cron, `0 17 * * *`, runs the nightly recovery snapshot (`src/cron.ts`, `src/cron/snapshots.ts`). No APNs code. |
| Spec history | `docs/superpowers/specs/2026-09-30-aio-fit-design.md` §15 | Defers "APNs push when Claude writes a plan". |

### 3.2 Existing notification code

**Rest timer (M1)**

- `ios/Eddy/Features/Workout/RestTimer.swift` holds the pure `RestTimerState` (start, adjust, skip; no pause).
- `ios/Eddy/Features/Workout/RestTimerController.swift`:
  - `RestTimerController` owns the timer.
  - `SystemRestAlertPresenter` starts or updates a `RestTimerAttributes` Live Activity and schedules the
    `eddy.rest-timer` `UNTimeIntervalNotificationTrigger` ("Rest over").
  - It keeps the activity id only in memory, so after the app is killed and relaunched it requests a second activity
    instead of adopting the first.
  - `prepareRestTimer()` in `ios/Eddy/App/AppModel.swift` asks for `[.alert, .sound]` on every workout start.
- `ios/Eddy/Features/Workout/LiveWorkoutView.swift` starts the timer when a set is ticked, with the detail
  "\<exercise\> · set N of M". `RestTimerBar` offers −15, +15 and Skip.

**Guided mobility (M7)**

- `ios/Eddy/Features/Mobility/Guided/GuidedBackgroundCues.swift` schedules up to 20 `eddy.guided.N` requests and asks
  for permission itself.

**GTG (M8)**

- `ios/Eddy/Core/GTG/NotificationScheduler.swift` is pure:
  - a 72 h horizon and a DST-safe `wallClock`;
  - `budget(otherPending:)` = `min(56, 60 − other pending)`;
  - `suppressUntil` the next local midnight while a workout under 4 h old is open.
- `ios/Eddy/Core/GTG/GTGNotificationService.swift`:
  - `reschedule()` runs one change at a time and asks for permission on foreground triggers;
  - `removeAll()` on sign-out;
  - `guidedSessionStartedAt`;
  - the `GTGNotificationCenter` protocol makes it testable.
- `ios/Eddy/Core/GTG/GTGNotificationContent.swift`:
  - category `GTG_PROMPT` with actions `GTG_DONE` ("Done"), `GTG_SKIP` and `GTG_OTHER` (text input);
  - identifiers `gtg.<epoch>`, `gtgretry.` and `gtgtest.`;
  - the program payload travels in `userInfo["gtg_programs"]`.
- `ios/Eddy/Core/GTG/GTGNotificationDelegate.swift` is the app's only `UNUserNotificationCenterDelegate`, installed in
  `ios/Eddy/App/AppModel+GTG.swift`. It hides the rest-over banner while the app is in the foreground.
- `GTGActionParser.swift` parses "Other reps…" replies (digits, number words, "5,8").
- `GTGLogStore.swift` (a `@ModelActor`) writes `GTGSet` rows in the background and skips deleted programs.
- `ios/Eddy/Features/GTG/GTGLifecycleModifier.swift` reschedules on:
  - sign-in;
  - the app becoming active;
  - any change to a program's `scheduleSignature`;
  - a workout opening or closing.
- `BackgroundRefresh` (`au.eddy.app.refresh`) calls `AppModel.handleAppRefresh()`, which tops up the GTG schedule.
- `ios/Eddy/Features/GTG/GTGTodayCard.swift` shows the next prompt, today's sets and reps, quick +N logging and the
  engine's warning.

**Backend GTG**

- `backend/migrations/0008_gtg.sql` creates `gtg_programs` and `gtg_sets`.
- `backend/src/engine/gtg.ts`:
  - `gtgPromptTimes` (projects prompts, same grid as iOS);
  - `gtgSessionWarnings` (logged plus projected prompts → a primary muscle under 85% at a planned session);
  - `gtgState` (`TrainingState.gtg[]` = `{program_id, exercise_id, sets_today, reps_today, warning}`).
- `backend/src/engine/gtg-rule.ts` holds the `gtg_fatigue` plan rule.
- `backend/src/gtg/repo.ts` `listUpcomingPlannedSessions`:
  - reads planned sessions for the next 2 local days;
  - a session's time is `user_settings.preferred_training_time`, because plans have only a `date`;
  - only `status = 'planned'` counts.
- `backend/src/mcp/tools/gtg.ts` has `create_gtg_program`, `update_gtg_program` and `get_gtg_summary`.
- `backend/src/mcp/instructions.ts` tells Claude to "suggest pausing the program (update_gtg_program active=false)
  or skipping prompts before that session". No tool can skip prompts today.

### 3.3 Settings storage and sync

- `user_settings` is one row per user with `id = user_id` (`backend/migrations/0001_core.sql`, plus `0010` and
  `0012`).
  - It is registered in `backend/src/db/sync-tables.ts` with the JSON columns `plates`, `bands`, `preferences` and
    `today_profile`.
  - On iOS it is the `UserSettings` `@Model` in `ios/Eddy/Core/Models/UserSettings.swift`, written through
    `ios/Eddy/Features/Settings/SettingsStore.swift`.
- Sync is last-writer-wins on `updated_at`, for the whole row:
  - iOS: `SyncRecord.shouldApply`.
  - Server: `backend/src/sync/service.ts` `applyChanges`.
  - The server **leaves alone columns a client omits** (`encode()` and `writeStatement`), so older app builds never
    clear a column they do not know.
  - Per-table validators live in `ROW_VALIDATORS`.
  - A `naturalKey` in `SYNC_TABLES` rejects a duplicate row that has a different id (`backend/src/sync/dedupe.ts`).
    It is used for `activities.hk_uuid`.
- MCP:
  - `backend/src/mcp/tools/settings.ts` has `get_settings` and `update_settings`.
  - `backend/src/settings/service.ts` holds `UpdateSettingsInput`, `SETTINGS_FIELDS` and `settingsView`.
  - `preferences` merges keys, and a null value removes a key.
- The iOS Settings screen (`ios/Eddy/Features/Settings/SettingsView.swift`) has these sections: Units and profile,
  Health, Workout, Protein, Data, Claude, About and Sign out.
  - It has no notification row.
  - It has **no `preferred_training_time` row**: today only MCP sets that field.
- In-progress workouts never sync (`LiveWorkoutHoldback` in `ios/Eddy/Core/Sync/SyncEngine.swift`). Live workout
  state therefore exists only on the device running the workout.

### 3.4 Gaps this spec closes

1. There are no user settings for notifications. GTG can only be stopped by pausing each program.
2. Four separate places call `requestAuthorization`:
   - `RestTimerController.swift` (`requestNotificationPermission`);
   - `GuidedBackgroundCues.swift` (`SystemNotificationScheduling`);
   - `GTGNotificationService.swift` (`requestAuthorization`, and `performReschedule`);
   - `GTGProgramEditorView.swift:88`.
3. A denied permission is never explained to the user.
4. The Live Activity covers only rest periods and has no buttons. It is not adopted again after a relaunch.
5. GTG has no Snooze. Prompts carry no progress. The same prompt can be logged twice from two devices. Prompts do
   not pause before a session. A time-zone change in Settings reschedules only on the next app open (deferred in
   `docs/superpowers/logs/m8.md`).
6. Nothing reminds the user of a planned workout, or says Claude has written today's plan.

## 4. Notification inventory

| Category | Trigger | Scheduled by | Identifier | Interruption | Quiet hours apply | Setting |
|---|---|---|---|---|---|---|
| Rest over | The rest timer ends | iOS, time interval | `eddy.rest-timer` (unchanged) | `.timeSensitive` (with the entitlement; otherwise `.active`) | No (the user started it) | `live_workout.rest_alert` |
| Live workout | Workout start to finish | ActivityKit, local updates | activity `WorkoutActivityAttributes` | n/a | No | `live_workout.live_activity` |
| Guided cue | Step boundaries | iOS, time interval | `eddy.guided.N` (unchanged) | `.active` | No | `live_workout.rest_alert` ≠ off |
| GTG prompt | Program grid | iOS, calendar trigger | `gtg.<epoch>` (unchanged) | `.active` | **Yes** | `gtg.enabled` |
| GTG snooze | Snooze action | iOS, time interval | `gtgsnooze.<epoch>` | `.active` | Yes | `gtg.enabled` |
| GTG retry | Bad "Other reps…" text | iOS, 1 s | `gtgretry.<uuid>` (unchanged) | `.active` | No (the user just replied) | `gtg.enabled` |
| GTG day | GTG window | ActivityKit | activity `GTGDayAttributes` | n/a | Hidden during quiet hours | `gtg.live_activity` |
| GTG paused | Auto-pause starts | iOS, calendar trigger | `gtgpause.<date>` | `.passive` | Yes | `gtg.pause_before_sessions` and `gtg.notify_pauses` |
| Workout reminder | `lead_min` before the planned session | iOS, calendar trigger | `plan.remind.<date>` | `.active` | Yes (§7.3 rule) | `workout_reminders.enabled` |
| Plan ready | Sync pulls a new or changed Claude plan for today or tomorrow | iOS, immediate | `plan.ready.<plan id>` | `.passive` | Yes (held until quiet hours end) | `plan_ready.enabled` |
| Muscle ready (opt-in) | A muscle the next plan targets reaches 90% | iOS, calendar trigger | `recovery.<date>` | `.passive` | Yes | `recovery.enabled` |

All identifiers move into one `NotificationIdentifiers` enum, so prefix checks such as `GTGNotificationService.isGTG`
and the sign-out sweep cover every category.

## 5. Settings

### 5.1 Data model

Add one **synced JSON column** to `user_settings`: `notifications`. This follows the precedent of `today_profile` and
`preferences`.

- Reasons:
  - The settings sync with no new table, SwiftData model, registry entry or sign-out wipe entry.
  - `get_settings` and `update_settings` pick them up naturally.
  - The server engine can read quiet hours and the GTG toggles when it projects prompts (§8.5).
- The server keeps a column a client omits, so older builds are safe.
- Trade-off: last-writer-wins is per row, so a notification toggle and a simultaneous Claude `update_settings` of
  another field can collide. All settings fields already share this risk. If it bites, move the column into its own
  one-row table `notification_settings` (id = user_id). The wire shape is unchanged.

**Wire shape.** `null` means all defaults. Missing keys take their defaults. Unknown keys are preserved, so a newer
client can add fields without an older one dropping them.

```jsonc
{
  "v": 1,
  "enabled": true,                                   // master switch (account level)
  "workout_reminders": { "enabled": true, "lead_min": 30 },          // 0..240, step 5
  "plan_ready":        { "enabled": true },
  "live_workout": {
    "live_activity": true,
    "rest_alert": "sound",                           // "sound" | "silent" | "off"
    "time_sensitive": true                           // rest-over and the live workout break through Focus
  },
  "gtg": {
    "enabled": true,
    "live_activity": true,
    "show_progress": true,                           // "4 sets (20 reps) today" in the prompt body
    "pause_before_sessions": true,                   // engine-computed pause windows (§8.5)
    "notify_pauses": false,                          // one passive "GTG paused …" note per pause
    "snooze_min": 15,                                // 10 | 15 | 20 | 30
    "default_window": { "start": "09:00", "end": "17:00", "interval_min": 60 }  // prefills new programs
  },
  "recovery":    { "enabled": false },
  "quiet_hours": { "enabled": false, "start": "22:00", "end": "07:00" }        // may cross midnight
}
```

**Server (zod).** `backend/src/settings/notifications.ts` (new) exports:

- `NotificationPrefs`: every field `.default(...)`, `.passthrough()` for unknown keys, and HH:MM checks through
  `isHhMm` from `backend/src/lib/zoned.ts`;
- `resolveNotificationPrefs(raw): NotificationPrefsResolved` (defaults applied);
- `NotificationPrefsPatch`: a deep-partial, `.strict()` version for MCP input.

**iOS.**

- `UserSettings` gains `var notifications: Data` (raw JSON, like `preferences`). It is read and written in
  `toRow`/`apply`.
- The view model is `struct NotificationPrefs: Codable, Equatable, Sendable`
  (`ios/Eddy/Core/Notifications/NotificationPrefs.swift`). It decodes with defaults, and on write it merges into the
  raw JSON object so unknown keys survive.
- `SettingsStore.setNotificationPrefs(_ edit: (inout NotificationPrefs) -> Void)` touches the row, saves it, and the
  caller then calls `app.requestSync()`.

**Device-local overrides** (UserDefaults, never synced): `notifications.deliverOnThisDevice` (default true), and the
last known permission snapshot used for diffing.

**GTG table changes**, in the same migration:

- `gtg_programs.paused_until TEXT NULL`: an ISO instant set for a manual pause ("Pause until tomorrow", or by Claude).
  Synced. The engine and iOS both skip prompts before it.
- `gtg_sets.prompt_at TEXT NULL`: the scheduled prompt instant a set answers. It is null for sets logged from Today
  or by MCP. `SYNC_TABLES.gtg_sets.naturalKey = ['program_id', 'prompt_at']`; rows with a null key are never compared
  (`naturalKeyOf` returns null).

**Migration `backend/migrations/0013_notifications.sql`.** It contains no backfill: null means defaults, and the new
GTG columns stay null.

```sql
-- Notification settings (docs/superpowers/specs/2026-10-06-notifications-design.md §5).
ALTER TABLE user_settings ADD COLUMN notifications TEXT;          -- JSON NotificationPrefs, NULL = defaults
ALTER TABLE gtg_programs ADD COLUMN paused_until TEXT;            -- ISO instant; prompts before it are skipped
ALTER TABLE gtg_sets ADD COLUMN prompt_at TEXT;                   -- ISO instant of the answered prompt
CREATE INDEX idx_gtg_sets_prompt ON gtg_sets(user_id, program_id, prompt_at) WHERE prompt_at IS NOT NULL;
```

### 5.2 Settings screen

Add a row in `SettingsView`, as a new **"Notifications"** section placed directly after "Workout":
`NavigationLink("Notifications") { NotificationSettingsView() }`. The row's trailing value shows the state:
"On", "Off", "Off in iOS Settings" or "Quiet". The new screen lives in
`ios/Eddy/Features/Settings/NotificationSettingsView.swift`. Top to bottom:

```
┌ Notifications ──────────────────────────────────────────┐
│ [Permission banner — varies by state, §5.3]             │
│                                                         │
│ Allow notifications                          [●]        │  master (synced)
│                                                         │
│ WORKOUTS                                                │
│ Workout reminders                            [●]        │
│   Remind me                       30 min before ›       │  0/15/30/45/60/90/120
│   Training time                          07:00 ›        │  edits preferred_training_time (new UI row)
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
│ Pause before planned sessions                [●]        │
│   footer: "When prompts would leave a muscle under 85%  │
│   recovered for a planned session, Eddy holds them      │
│   until after it."                                      │
│ Tell me when prompts pause                   [○]        │
│ Snooze for                              15 min ›        │
│ New program defaults          09:00–17:00, 60 min ›     │
│                                                         │
│ RECOVERY                                                │
│ Muscle-ready alerts                          [○]        │
│                                                         │
│ QUIET HOURS                                             │
│ Quiet hours                                  [●]        │
│   From 22:00 › To 07:00 ›                               │
│   footer: "GTG prompts, reminders and plan alerts wait  │
│   until quiet hours end. Rest timers still alert."      │
│   ⚠ "2 Pull-ups prompts fall in quiet hours." (if any)  │
│                                                         │
│ THIS IPHONE                                             │
│ Deliver on this iPhone                       [●]        │  device-local
│ Send a test notification                                │
│ iOS notification settings ↗                             │
└─────────────────────────────────────────────────────────┘
```

- With the master switch off, every section below it is disabled but keeps its values.
- With a category off, its sub-rows are hidden.
- All bindings go through `SettingsStore`. Each change calls `app.requestSync()` and `app.notifications.rescheduleAll()`.
- The "Training time" row also fixes a gap: `preferred_training_time` already drives plan validation, the GTG
  session warning and now reminders, but the app had no UI for it.
- GTG cadence and window stay per program. This screen lists the programs and links to the existing editor (one
  source of truth). `default_window` only prefills `GTGProgramDraft` (`ios/Eddy/Features/GTG/GTGProgramDraft.swift`),
  and `create_gtg_program` uses it when Claude omits the window (§10).
- The GTG editor footer, "Prompts pause during a workout.", gains: "…and before planned sessions that would be
  affected" when `pause_before_sessions` is on.

### 5.3 Permission states

A new `NotificationPermissionService` (`ios/Eddy/Core/Notifications/NotificationPermissionService.swift`,
`@MainActor @Observable`):

- It wraps a `NotificationCenterClient` protocol. This generalises `GTGNotificationCenter`, which becomes a typealias
  during the move.
- It publishes `PermissionSnapshot { status, alert, sound, lockScreen, timeSensitive, liveActivities }` from
  `notificationSettings()` and `ActivityAuthorizationInfo`. It refreshes on scene activation and on
  `ActivityAuthorizationInfo().activityEnablementUpdates`.
- `request()` asks for `[.alert, .sound, .providesAppNotificationSettings]`. That makes iOS Settings show an
  "Eddy Notification Settings" link. The delegate's `openSettingsFor` opens `NotificationSettingsView` through an app
  route.
- It is the **only** caller of `requestAuthorization`. The four call sites in §3.4 now call
  `permissions.requestIfUndetermined(reason:)`.

| State | When we ask | Banner on the screen | Effect on scheduling |
|---|---|---|---|
| `.notDetermined` | Never at launch. Ask at the first meaningful moment: starting a workout (the current behaviour), saving a GTG program, turning on a category, or the first foreground after a program arrives by sync (the current M8 behaviour). Show a one-screen pre-prompt first ("Eddy uses notifications for rest timers and GTG prompts…" with **Turn on** and **Not now**). "Not now" waits 7 days before asking again. | "Turn on notifications" button | Nothing is scheduled. Settings are still editable and saved. |
| `.denied` | Never; iOS will not show the prompt again. | "Notifications are off for Eddy in iOS Settings." with an **Open Settings** button (`UIApplication.openNotificationSettingsURLString`). Category rows show "Not delivered". | Nothing is scheduled. Live Activities still work if they are enabled (they are authorised separately). |
| `.provisional` | Not requested by Eddy. Handled if granted, for example after a reinstall or an MDM profile. | "Notifications arrive quietly in Notification Centre." with a **Show on lock screen** button, which calls `request()` to upgrade. | Scheduled as normal. Actions work from Notification Centre. |
| `.authorized`, with lock screen disabled | — | "Lock-screen display is off, so GTG prompts can't be logged from the lock screen." with **Open Settings** | Scheduled. |
| `.authorized`, Time Sensitive off | — | Row footer: "Time Sensitive is off in iOS Settings." | Falls back to `.active`. |
| Live Activities disabled | — | The Live Activity rows are greyed out: "Turned off in iOS Settings." | No activities are requested. |

Status changes (for example the user turning notifications on in iOS Settings, then returning) trigger
`rescheduleAll()`.

## 6. Scheduling architecture

### 6.1 Local-first

Every notification is computed on the device from synced data, as GTG already is:

- programs, sets, plans and settings come from SwiftData;
- recovery and pause windows come from the cached `TrainingState` (`ios/Eddy/Core/Training/TrainingStateStore.swift`).

Reasons:

- it works offline, in free-signing builds and with no server work;
- GTG's 72 h schedule is already proven;
- local triggers fire on time to the second, and push does not.

The server's role is to compute the inputs that need the engine (GTG pause windows, recovery projections) and expose
them in `TrainingState`.

### 6.2 Components (iOS)

```
ios/Eddy/Core/Notifications/
  NotificationPrefs.swift              Codable prefs + defaults + JSON merge
  NotificationIdentifiers.swift        every prefix/id/category in one place
  NotificationPermissionService.swift  §5.3
  NotificationCenterClient.swift       protocol + System impl + (tests) fake; replaces GTGNotificationCenter
  QuietHours.swift                     pure: contains(date, tz), nextEnd(after:), cross-midnight + DST safe
  NotificationBudget.swift             pure: splits the 64-request cap across categories (§6.4)
  NotificationCoordinator.swift        @MainActor; serialised rescheduleAll() → each scheduler; one tail Task
  EddyNotificationDelegate.swift       replaces GTGNotificationDelegate; routes by category
  WorkoutReminderScheduler.swift       pure: plans + prefs + tz → [ReminderRequest]
  PlanReadyDetector.swift              pure: (before, after) plan snapshots → plan-ready events
ios/Eddy/Core/GTG/                     (existing; extended)
  NotificationScheduler.swift          + quiet hours, paused_until, engine pause windows, snooze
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
`gtg: GTGNotificationService` stays and becomes one of the coordinator's schedulers.

### 6.3 When schedules are recomputed

`NotificationCoordinator.rescheduleAll(reason:)` runs one recompute at a time. It extends today's
`GTGNotificationService.serialized` tail-task pattern to the whole coordinator. Each scheduler replaces only its own
identifier prefix.

| Trigger | Today | New |
|---|---|---|
| Sign-in, launch, scene `.active` | GTG only (`GTGLifecycleModifier`) | All categories |
| BGAppRefresh (`AppModel.handleAppRefresh`) | GTG top-up | All categories, then `PlanReadyDetector` |
| `gtg_programs` signature change | GTG | GTG and the GTG day activity |
| `gtg_sets` change today (any source: lock screen, Today card, sync) | — | GTG (progress body) and the GTG day activity |
| `planned_workouts` change (local edit or pulled by sync) | — | Reminders, plan-ready detection, GTG (session times) |
| `TrainingState` refresh (after every sync) | — | GTG (pause windows), recovery alerts |
| `user_settings` signature (`notifications`, `timezone`, `preferred_training_time`) | — (timezone waits for the next open: the M8 deferred minor) | All categories |
| `NSSystemTimeZoneDidChange`, `UIApplication.significantTimeChangeNotification` | — | All categories |
| Workout or guided session start and finish | GTG suppress and restore | Plus the workout Live Activity start and end; the GTG day activity hides and shows |
| Permission snapshot change | — | All categories |
| Sign-out or account switch (`AppModel.resetAccountState`) | `gtg.removeAll()` | `notifications.removeAll()`: every Eddy pending and delivered request, plus every Live Activity ended at once |

Implementation:

- Extend `GTGLifecycleModifier` into `NotificationLifecycleModifier` with extra `@Query`s: today's `GTGSet` rows,
  `PlannedWorkout` from today to +3 days, and `UserSettings`.
- Observe `app.trainingState.state` for `TrainingState` changes.

### 6.4 The 64-request budget

`NotificationBudget.allocate(pendingOutsideScheduler:)` is pure and tested. It keeps the total at 60 or fewer (4 spare,
as in M8). Categories are filled in priority order:

1. Rest over (1) and guided cues (up to 20, only during a guided session; GTG is suppressed then anyway).
2. GTG snooze (1).
3. Workout reminders (up to 4: 72 h of plans, one per date).
4. GTG paused notes (up to 3).
5. Recovery alerts (up to 3).
6. GTG prompts: `min(56, remaining)`. This replaces `NotificationScheduler.budget(otherPending:)`.

### 6.5 Quiet hours

`QuietHours` is a pure value: `enabled`, `start` and `end` in minutes since local midnight.

- `contains(instant, tz)`:
  - converts to local minute-of-day with the `NotificationScheduler.wallClock` calendar approach;
  - when `start < end` it tests `start ≤ m < end`;
  - when `start > end` (crosses midnight) it tests `m ≥ start || m < end`;
  - `start == end` means off.
- Because DST only moves the instant at which a wall time occurs, comparing wall-clock minutes is correct. A prompt
  in a nonexistent wall time is already dropped by `wallClock`.
- Rules:
  - **GTG prompts and snoozes**: dropped (not deferred, since a GTG set is optional).
  - **Workout reminder**: moved to the end of quiet hours if that is still at least 10 min before the session.
    Otherwise it is sent at the end of quiet hours with the copy "Starting soon", or dropped if the session has
    already begun.
  - **Plan ready**: held and delivered at the end of quiet hours, merged into the reminder if both would fire within
    15 min of each other.
  - Rest, the live workout, guided cues and the GTG retry are never affected.
- Server mirror: `isInQuietHours(prefs, epoch, tz)` in `backend/src/settings/notifications.ts`, for engine projection
  (§8.5).

### 6.6 Time zone

Every schedule uses `user_settings.timezone`, as GTG and the engine already do, not the device zone. When
`TimeZone.current.identifier` differs from the setting, `NotificationSettingsView` shows:

> Your iPhone is in Europe/London but Eddy uses Australia/Sydney. Prompts follow Australia/Sydney.
> **[Switch to Europe/London]**

The button writes `timezone` through `SettingsStore`, syncs, and reschedules. The automatic alternative is an open
question (§15 Q2).

## 7. Live workout notifications

### 7.1 Live Activity (iOS)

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

The state is built by a pure `WorkoutActivityState.make(session:cursor:timer:formatter:)`. It stays well under
ActivityKit's 4 KB state limit, and a unit test enforces under 2 KB.

**Lifecycle (`WorkoutActivityController`):**

- **Start**: in `AppModel.startEmptyWorkout`, `startWorkout(routine:)` and `TodayActions.start` (through
  `startPlannedWorkout`), when `prefs.enabled && live_workout.live_activity && areActivitiesEnabled`.
  `pushType: nil` (local updates only; §9.4 for push).
- **Update**:
  - on every `WorkoutSession` mutation that changes the cursor (complete, uncomplete, add or remove a set or
    exercise, swap, reorder);
  - on rest start, adjust, pause, resume and skip (`RestTimerController` calls the controller instead of
    `RestAlertPresenting.show`);
  - updates are debounced to at most one per 0.5 s.
- **Stale and rest over**: in `.resting`, `staleDate = restEndsAt`. When the system marks the content stale, the
  widget renders the "Go" state (below). The "Rest over" local notification still supplies the sound.
- **End**:
  - `finishActiveWorkout()` → `.finished` state ("Workout done · 52 min · 18 sets") with `dismissalPolicy: .after(+15 min)`;
  - `discardActiveWorkout()` → `.immediate`;
  - sign-out → `.immediate`.
- **Reconcile** (`reconcile()` at launch, scene `.active`, and in every intent's `perform`):
  - with no active workout, end every `WorkoutActivityAttributes` activity;
  - otherwise adopt the activity whose `workoutId` matches and end the others;
  - also end any leftover `RestTimerAttributes` activities, once, after the update ships.
  - This fixes the duplicate-activity bug in `SystemRestAlertPresenter`.
- **8 h cap**: ActivityKit ends an activity after 8 h. `NotificationScheduler.staleWorkoutAfter` (4 h) already treats
  such a workout as abandoned, and nothing restarts the activity.

**Cursor (`LiveWorkoutCursor`, pure).** The next set is the first incomplete set that has not been skipped:

- in exercise `sort` order;
- inside a superset, sets alternate round-robin (A1, B1, A2, B2), matching how `restSeconds(after:)` only rests after
  the group's last exercise;
- per-side rows (`SetSide.left/.right`) are consecutive.

"Skip set" adds the set id to `WorkoutSession.skippedSetIds`. This is a local, in-memory set that is also persisted
in UserDefaults under `eddy.liveWorkout.skipped.<workoutId>`, so it survives a kill. It is never synced; an
unfinished set is dropped on finish anyway.

**Presentation** (`ios/EddyWidgets/WorkoutLiveActivity.swift`), with copy examples:

| Phase | Lock screen | Dynamic Island compact / expanded | Buttons (`Button(intent:)`) |
|---|---|---|---|
| `ready` | **Bench Press** · Set 3 of 4<br>80 kg × 6–8 · Last: 80 × 8<br>`11 of 18 sets · 0:34:12` (`Text(startedAt, style: .timer)`) | `🏋 3/4` · `80×6–8` / name, target, previous | **Done set** · **Skip** |
| `resting` | **Rest** `1:42` (`Text(timerInterval:)`, with a ring from `ProgressView(timerInterval:)`)<br>Next: Bench Press · Set 3 of 4 · 80 kg × 6–8 | `⏱ 1:42` / countdown, next set | **Pause** · **+15 s** · **Skip rest** |
| `restPaused` | **Rest paused** `1:42`<br>Next: … | `⏸ 1:42` | **Resume** · **Skip rest** |
| stale (rest ended) | **Go** · Bench Press · Set 3 of 4<br>80 kg × 6–8 | `▶ 3/4` | **Done set** · **Skip** |
| `finished` | **Workout done** · 52 min · 18 sets · 6,420 kg | `✓` | none |

### 7.2 Interactive intents

`ios/Shared/LiveWorkoutIntents.swift` holds four `LiveActivityIntent`s. A `LiveActivityIntent` runs **in the app
process**, and iOS launches the app in the background if needed, so no App Group store is required. This matters
because free signing has no App Group.

| Intent | Parameters | Effect |
|---|---|---|
| `CompleteSetIntent` | `workoutId`, `setId` | `session.complete(set, fallback: previous)` (same as tapping the tick, including the target-reps fill), then starts the rest exactly as `LiveWorkoutView`'s `onCompleted` closure does. |
| `SkipIntent` | `workoutId`, `setId?` | In `ready`, skips the set (cursor). In `resting`, `restTimer.skip()`. |
| `AdjustRestIntent` | `workoutId`, `seconds` | `restTimer.adjust(by:)`. |
| `ToggleRestPauseIntent` | `workoutId` | Calls the new `RestTimerState.pause(now:)` or `resume(now:)`. |

How the intents run:

- Each `perform()` hops to `@MainActor` and resolves the live session through a `LiveWorkoutCommandHandler` that is
  registered with `AppDependencyManager.shared` in `EddyApp.init`.
  - To make that reliable on a cold background launch, `AppModel` moves from `@State private var app = AppModel()`
    to a process-wide `AppModel.shared`, created in `EddyApp.init` and still injected with `.environment`.
  - If `activeSession` is nil, the handler calls `WorkoutSession.resume(in:)`.
- A stale or mismatched `workoutId`/`setId` (the user finished the workout in the app, or the set was deleted)
  performs nothing and calls `reconcile()`. This protects against double taps.
- After the mutation, the handler updates the activity and reschedules `eddy.rest-timer`.
  - The workout is saved to SwiftData on every change (`WorkoutSession.commit`), so a kill loses nothing.
  - Rows of the open workout never sync until it is finished (`LiveWorkoutHoldback`).
- `CompleteSetIntent` also gets `NotificationCenter.post(.eddyLiveWorkoutChanged)`, so an open `LiveWorkoutView`
  refreshes its `revision`.

### 7.3 Rest-over alert

- The `eddy.rest-timer` request is unchanged, except:
  - body: "Next: Bench Press · set 3 of 4 · 80 kg × 6–8" (built from the cursor, not the just-finished set);
  - `interruptionLevel = .timeSensitive` when the entitlement is present, `time_sensitive` is on, and the
    `timeSensitiveSetting` is enabled; otherwise `.active`;
  - `rest_alert = "silent"` sets `sound = nil`; `"off"` schedules nothing (the Live Activity still counts down).
- While the app is in the foreground, `SystemRestEndAlert` still plays the in-app tri-tone and haptic, and the delegate
  keeps hiding the banner (current behaviour in `GTGNotificationDelegate.foregroundOptions`).
- Pausing the rest removes the pending request. Resuming schedules it again for the remaining time.
- Guided cues (`GuidedBackgroundCues`) respect `rest_alert` (off = no lock-screen cues) and the master switch. The
  guided player itself keeps speaking in the app.

### 7.4 Workout reminders and plan ready

**Workout reminder** (`WorkoutReminderScheduler`, pure):

- Input:
  - planned workouts with `status == planned` dated today to +2;
  - one per `date` (variant groups and several plans collapse into one);
  - `preferred_training_time`, `lead_min`, quiet hours and the time zone.
- Fire time: `wallTimeToEpoch(date, training_time − lead_min)`, using the same DST policy as the server's
  `listUpcomingPlannedSessions` (a gap time moves one hour later).
- The reminder is removed when the plan becomes `started`, `done` or `skipped`, or is deleted (the trigger in §6.3).
- Category `PLAN_REMINDER`, actions:
  - **Start** (`.foreground`): opens Today and starts the plan through `TodayActions.start`. A variant group opens
    Today with no auto-start, so the user picks the variant.
  - **In 30 min** (snooze: one `plan.remind.<date>.snooze` request).
  - **Skip today** (`.destructive`, background): `TodayActions.skip` for each plan of that date, then `requestSync()`.

| Case | Title | Body |
|---|---|---|
| One plan | Push A at 07:00 | Chest 94%, shoulders 91% recovered. 6 exercises, about 55 min. *(the plan's `rationale` if set, else "6 exercises · 18 sets")* |
| Variant group | Today's session at 07:00 | Pull (Gym) or Pull (Home): open Eddy to pick. |
| After quiet hours, late | Push A is starting soon | 6 exercises · 18 sets |

**Plan ready** (`PlanReadyDetector`, pure):

- After every sync pull (foreground or BGAppRefresh), compare the snapshot of `planned_workouts` for today and
  tomorrow (`id → updatedAt, createdBy, status`) with the last one stored in UserDefaults.
- A newly created or materially updated `created_by == "claude"` plan with `status == planned` produces one
  notification. Identifier `plan.ready.<plan id>`, so a repeat replaces it rather than duplicating it.
- It is not sent if the reminder fires within 15 min (it merges into the reminder), or if the app is in the
  foreground (Today already shows the plan).
- Copy: **Today's plan is ready** · "Pull + core: lats 92% recovered, 4 sets under this week's target." For a plan
  dated tomorrow: **Tomorrow's plan is ready**.
- Latency limit: background delivery depends on BGAppRefresh (opportunistic, about hourly; see
  `BackgroundRefresh.schedule`). Phase 5's push removes this limit.

**Muscle-ready alerts** (opt-in, phase 4, low priority):

- For the next planned session's primary muscles whose `ready_at` (from `TrainingState.muscles[]`) is in the future
  and before the session, send one passive note at the latest `ready_at`.
- Copy: **Ready for Legs** · "Quads and glutes reach 90% at 16:00."
- It is skipped when the reminder already covers that time.

## 8. Grease-the-groove notifications

### 8.1 Prompt content and actions

These extend `GTGNotificationContent`:

- **Dynamic categories.** `GTG_PROMPT` stays registered for prompts that are already pending.
  - New prompts use `GTG_PROMPT.r<reps>` for a single program, so the action reads **Done · 5 reps**.
  - Merged prompts (two programs at the same instant) use `GTG_PROMPT.multi`: **Done (both)**.
  - Categories are re-registered during `rescheduleAll` with the existing merge-without-dropping logic
    (`registerCategory`).
  - The delegate matches on the `GTG_PROMPT` prefix.
- **Actions**, in order:
  1. **Done · N reps**
  2. **Other reps…** (text input, unchanged parser)
  3. **Snooze 15 min** (the title follows `snooze_min`)
  4. **Skip**

  All four run in the background (no `.foreground`). The Watch shows all four.
- **Progress body** (`show_progress`):
  - same-day prompts carry "Pull-ups × 5 · 4 sets (20 reps) today";
  - prompts for later days carry "Pull-ups × 5";
  - counts come from `GTGStats.today` at scheduling time;
  - every change to today's sets reschedules (§6.3), so pending prompts stay current. Changes made on another device
    arrive by sync.
- **`userInfo`** gains `prompt_at` (ISO), which goes into the logged `GTGSet.promptAt` (§8.3). `GTGPromptProgram`
  gains no fields.
- `threadIdentifier = "gtg"` is unchanged. Add `summaryArgument = "Grease the groove"` for stack summaries.

| Case | Title | Body |
|---|---|---|
| Prompt | Grease the groove | Pull-ups × 5 · 4 sets (20 reps) today |
| Merged | Grease the groove | Pull-ups × 5 · Push-ups × 10 |
| Snoozed | Grease the groove (snoozed) | Pull-ups × 5 |
| Bad reply (existing) | Couldn't log that | “abc” isn't a rep count. Reply with a number like 6, or one per exercise like 5,8. Pull-ups × 5 |
| Pause note (opt-in, passive) | GTG paused until 19:00 | Pull day at 18:00: lats would be 81% recovered. Prompts resume after it. |

### 8.2 Snooze

`GTG_SNOOZE` removes nothing. It schedules `gtgsnooze.<epoch>` at `now + snooze_min` with the same programs. It is
skipped when:

- a regular `gtg.` prompt for any of those programs is due within `snooze_min + 5 min` (that prompt already covers it);
- the snooze would land in quiet hours;
- the snooze would land after the window end (`window_end + interval_min / 2`), so a 16:55 snooze never fires at
  17:10 after a 17:00 end.

Only one snooze is pending at a time, and a new snooze replaces the old one. The snooze logs nothing (unlike Skip),
so the engine sees no set.

### 8.3 Logging twice from two devices

The same prompt is scheduled on every device where "Deliver on this iPhone" is on. Today, answering it on two
devices writes two `GTGSet` rows. After this change:

- `GTGLogStore.log` writes `promptAt` from the payload.
- The server's `naturalKey ['program_id', 'prompt_at']` rejects the second row with
  `duplicate: program_id,prompt_at already used by <id>`.
- iOS `SyncEngine` handles a `duplicate:` rejection for `gtg_sets` by **deleting the local row** instead of storing a
  `RejectedChange`, so "Rejected by server" never shows for it. The winner arrives on the next pull.
- On one device, `GTGLogStore` also refuses a second entry for the same `(programId, promptAt)` already in the store.
  This covers the Watch and the phone both delivering an action.
- Sets logged from the Today card, from MCP, or as "Other reps…" retries keep `prompt_at = null` and are never
  deduplicated.

### 8.4 Manual pause

`gtg_programs.paused_until`:

- **The GTG detail screen and the GTG Live Activity** offer **Pause until tomorrow** (next local midnight) and
  **Resume**. There is no notification action for it, because the action list stays at four.
- **MCP**: `update_gtg_program` accepts `paused_until: ISO | "tomorrow" | null` (§10). This gives Claude the
  "skip prompts before that session" tool its instructions already promise.
- **iOS `NotificationScheduler.prompts`** drops fire dates before `paused_until`. The server's `gtgPromptTimes` does
  the same, so the projected fatigue matches.
- A past `paused_until` behaves like null. Nothing clears it automatically; it simply stops mattering.

### 8.5 Automatic pause before planned sessions

**Server.** In `backend/src/engine/gtg.ts`, add `gtgPauseWindows(input, events)`. It runs only when
`prefs.gtg.pause_before_sessions` (read by `loadEngineInput` alongside `timezone` and `preferred_training_time`).

1. For each planned session in the next 48 h, from `input.plannedSessions` (today's loader is unchanged):
   1. Take each active program whose primary muscles overlap the session's main-block primary muscles.
   2. List its remaining prompts before `session.at`: `p1 < … < pn`, already filtered by quiet hours, `paused_until`
      and the prefs switches.
   3. Find the largest `k` such that logged events plus prompts `p1…pk` leave every overlapping muscle at 85% or
      more (`GTG_WARNING_THRESHOLD`) at `session.at`. Search downward from n; n is at most about 64.
   4. If `k < n`, emit `{ program_id, from: p(k+1), until: session.at + SESSION_GRACE, plan_id, muscle_id,
      recovery_pct_without_pause, recovery_pct_with_pause }`. `SESSION_GRACE` = 2 h; it is an open question (§15 Q7).
2. Windows of the same program are merged.

Related changes:

- `TrainingState.gtg[]` gains `pauses: GtgPause[]`, an additive change to `backend/src/shared/training-state.ts`
  `GtgStateEntry` and to the iOS `TrainingState.GtgState`.
- `gtgPromptTimes` callers that project fatigue (`gtgSessionWarnings`, the `gtg_fatigue` plan rule) **exclude prompts
  inside pause windows** when auto-pause is on. The plan warning then appears only when logged sets alone (k = 0)
  still leave the muscle under 85%. The warning text becomes:
  "lats 81% at the session even with GTG paused from now (4 sets in the last 48h)".
- `SERVER_INSTRUCTIONS` (`backend/src/mcp/instructions.ts`): when `gtg[].pauses` is non-empty, Eddy already holds
  those prompts. Claude no longer needs to suggest pausing unless a warning remains.

**iOS.**

- `GTGScheduleInput.load` reads `trainingState.state?.gtg[].pauses`.
- `NotificationScheduler.prompts` takes `pauses: [UUID: [DateInterval]]` and drops a program's prompts inside them.
  For merged prompts it drops only that program; the prompt survives if another program remains.
- Pause windows are absolute instants, so a cached `TrainingState` stays valid while the app is offline. A plan
  created while the phone is offline is simply not known until the next sync (§11).
- The GTG Today card and the GTG Live Activity show:
  "Paused 11:00–20:00 · Pull day at 18:00 (lats 81% → 87%)".
- Existing behaviour is kept: starting a workout or guided session still suppresses prompts until local midnight
  (`suppressUntil`), and finishing restores them.

### 8.6 GTG day Live Activity

`GTGDayAttributes`:

- attributes: `date`, `timezone`;
- `ContentState`:
  - `programs: [{ id, name, repsPerSet, setsToday, repsToday }]`, at most 3;
  - `nextPromptAt: Date?`;
  - `pausedUntil: Date?`;
  - `pauseReason: String?`.

**Start.** Starting an activity needs the app in the foreground. Start it when:

1. the app becomes active inside any active program's window today (`gtg.live_activity` on, notifications enabled,
   activities enabled, no live workout), or
2. the user taps **Done** on the first prompt of the day and iOS allows a start from that background action.
   Whether it does is spike S2 (§9.4). Until S2 passes, only path 1 is built.

Path 3 (later): push-to-start at window start through APNs (phase 5).

**Update.** After every GTG log (the delegate's `afterLog`, the Today card and the intents), on pause changes, and when
the next prompt changes.

**End.**

- At the end of the latest window: `dismissalPolicy: .after(windowEnd)`, with a final state of
  "Today: 9 sets · 45 reps".
- When a workout starts (hidden, ended `.immediate`). It restarts on the next foreground once the workout is finished.
- In quiet hours.
- On sign-out.
- At ActivityKit's 8 h cap. It is not restarted until the next foreground.

**Copy.**

- Lock screen: **Grease the groove** · "Pull-ups 4 sets · 20 reps" · "Next prompt 14:00" with
  `Text(timerInterval:)` "in 0:42".
- Button **+5 Pull-ups**: a `LogGTGSetIntent(programId, reps)`, a `LiveActivityIntent` that logs through
  `GTGLogStore`, with `prompt_at = nil` and no deduplication.
- Paused: "Paused until 20:00 · Pull day at 18:00".
- Dynamic Island compact: `🔁 4` (sets today), with the countdown to the next prompt.

## 9. Platform details (iOS)

### 9.1 Entitlements and Info.plist (`ios/project.yml`, `ios/Eddy/Eddy.entitlements`)

| Item | Change | Free signing |
|---|---|---|
| `NSSupportsLiveActivities` | Already `true` | Works (no entitlement needed) |
| `NSSupportsLiveActivitiesFrequentUpdates` | Not needed for local updates; add only in phase 5 | — |
| `com.apple.developer.usernotifications.time-sensitive` | **Add** to `Eddy.entitlements` | Check whether a Personal Team can sign it (§15 Q10). Leave it out of `Eddy.free.entitlements` until confirmed. The app checks `timeSensitiveSetting` and falls back to `.active`. |
| `aps-environment` | Phase 5 only | Not available to a Personal Team, so phase 5 is paid-team only |
| `UIBackgroundModes` | Unchanged (`fetch`). Phase 5 adds `remote-notification` only for silent pushes. | — |
| App Group | Unchanged. Not needed: intents run in the app process. | No group; widgets get everything through `ContentState`. |

Extend `ios/scripts/check-signing.sh` with an `expect_key`/`expect_no_key` for the time-sensitive key in each mode.

### 9.2 Delegate and routing

`EddyNotificationDelegate` replaces `GTGNotificationDelegate`. It is still installed in `AppModel.init` before launch
finishes, so cold-launch actions arrive.

- `didReceive` routes by category prefix:
  - `GTG_PROMPT*` → the existing GTG path plus snooze;
  - `PLAN_REMINDER` → start, snooze or skip;
  - a default tap on any Eddy notification → an `AppRoute`: `.today`, `.liveWorkout` or `.gtgProgram(id)`. The route
    is consumed by `RootView` through an `@Observable` router on `AppModel`.
- `willPresent` (foreground): GTG prompts show a banner with sound (unchanged); rest-over is hidden (unchanged);
  reminders and plan-ready are hidden (Today shows them); the pause note is hidden.
- `openSettingsFor` → `AppRoute.notificationSettings`.

### 9.3 Background behaviour

- Lock-screen GTG actions and the intents launch the app in the background (existing M8 behaviour for GTG).
- `BGAppRefresh` stays the only periodic wake. Its handler calls `rescheduleAll` and `PlanReadyDetector`.
- `RootView` already schedules the refresh on `.background` when Health is connected or a GTG program is active. Add
  "a planned workout exists in the next 3 days and reminders or plan-ready are on".

### 9.4 Spikes and server push (phase 5, optional)

- **S1. Workers → APNs.** APNs needs HTTP/2 and a token JWT (ES256, which `jose` can sign). Confirm that a Worker's
  `fetch` can deliver to `api.push.apple.com` from `wrangler dev` and from production. If it cannot, phase 5 needs a
  small relay, which is out of scope here.
- **S2. Starting a Live Activity from a background notification action.** Expected not to be allowed; confirm on a
  device. If it is allowed, add GTG day start path 2.
- **S3. Rest-over through silent mode.** Compare a time-sensitive notification with AlarmKit (iOS 26, which can sound
  through silent mode, and needs `NSAlarmKitUsageDescription` and its own authorisation) for the rest-over alert.
  Only adopt AlarmKit if the user wants it loud (§15 Q6).

If S1 passes, phase 5 adds:

- a non-synced `devices` table (`id`, `user_id`, `apns_token`, `environment`, `bundle_id`, `live_activity_push_to_start_token`,
  `deliver`, `last_seen_at`), and `POST /v1/devices` / `DELETE /v1/devices/:id`, registered after sign-in and on token
  change;
- plan-ready push sent from `create_planned_workout` and `update_planned_workout`, both MCP and REST. The device
  suppresses its local plan-ready notification for a plan whose push already arrived (same `plan.ready.<id>`
  identifier, via `apns-collapse-id`);
- a GTG day Live Activity push-to-start at window start from a new cron (`*/15 * * * *`), plus `update` pushes when
  sets sync from another device;
- quiet hours, the master switch and per-category prefs enforced server-side from `user_settings.notifications`.

## 10. API and MCP changes

**Sync**

- `SYNC_TABLES` (`backend/src/db/sync-tables.ts`):
  - `user_settings.columns += 'notifications'` and `json += 'notifications'`;
  - `gtg_programs.columns += 'paused_until'`;
  - `gtg_sets.columns += 'prompt_at'` and `naturalKey: ['program_id', 'prompt_at']`.
- `ROW_VALIDATORS` (`backend/src/sync/service.ts`):
  - `user_settings`: `notifications` must be null or parse with `NotificationPrefs` (lenient: unknown keys pass,
    invalid known keys reject with `invalid_notifications`);
  - `gtg_programs.paused_until` and `gtg_sets.prompt_at` must be null or ISO.
- Run `pnpm -C backend sync-tables:export` to refresh `ios/EddyTests/Fixtures/sync-tables.json`, which
  `SyncContractTests` reads; `test/sync-contract.test.ts` fails when that file is stale.
  - The backend task (1.1) lands first. List the three new columns in `IOS_PENDING_COLUMNS`
    (`backend/src/db/sync-tables.ts`) until iOS tasks 1.3 and 3.2/3.3 add them to the models.

**REST**

- No new endpoints in phases 0–4.
- `GET /v1/training-state` gains `gtg[].pauses` (additive).

**MCP**

- `get_settings` (`backend/src/mcp/tools/settings.ts`, `settingsView`):
  - adds `notifications`, fully resolved with defaults;
  - adds a read-only `notifications_note` explaining that delivery also depends on iOS permission, which the server
    cannot see.
- `update_settings`:
  - `UpdateSettingsInput.notifications = NotificationPrefsPatch.optional()`;
  - the patch deep-merges, and a null leaf resets that key to its default;
  - the description reads: "notifications: deep-merged; e.g. {"gtg":{"pause_before_sessions":false}} or
    {"quiet_hours":{"enabled":true,"start":"22:00","end":"07:00"}}. Confirm with the user first."
  - Validation messages are actionable, for example "quiet_hours.start must be HH:MM, e.g. 22:00" and
    "workout_reminders.lead_min must be 0-240".
- `update_gtg_program` (`backend/src/mcp/tools/gtg.ts`):
  - accepts `paused_until: string | "tomorrow" | null`. "tomorrow" means the next local midnight in the user's time
    zone (`loadPlanSettings`). A past instant is rejected with "paused_until is in the past; pass null to resume".
- `create_gtg_program`: when `window_start`, `window_end` or `interval_min` is omitted, it uses
  `notifications.gtg.default_window` instead of the hard-coded `09:00`/`17:00`/`60`. The zod defaults move into the
  handler.
- `get_gtg_summary` and `get_training_state` include `paused_until` and the auto-pause windows.
- `SERVER_INSTRUCTIONS`:
  - one bullet: the user's notification settings are in `get_settings.notifications`; change them only when asked;
  - the GTG bullet: auto-pause exists; use `update_gtg_program(paused_until)` to skip prompts manually.
- The rules from v1.1 §3 apply: writes go through `writeSyncedRow`, every query is scoped by user, and every tool has
  a test that includes user scoping.

## 11. Edge cases

| Case | Behaviour |
|---|---|
| Permission not determined, and Claude creates a GTG program | As in M8: the first foreground with an active program shows the pre-prompt (§5.3), then iOS's prompt. Background paths never prompt. |
| Permission denied | Nothing is scheduled. Settings explain why and link to iOS Settings. Live Activities still run if they are enabled. The GTG Today card shows "Notifications are off: log from here." |
| Provisional | Scheduled. Delivered quietly. The banner offers an upgrade. |
| Live Activities disabled while one is running | `activityEnablementUpdates` → end ours. Rest-over notifications continue. |
| Master switch off during a workout | The live activity ends, and rest-over is removed. The rest timer bar in the app is unaffected. |
| App killed mid-workout | The session is saved (`WorkoutSession.commit`). The activity persists (up to 8 h) and its buttons cold-launch the app through intents (§7.2). The rest-over notification fires anyway. On the next launch, `WorkoutSession.resume` reopens the session and `reconcile()` adopts the activity. |
| App killed by the user (swiped away) | Same as above. Activities and pending notifications survive. |
| Intent for a finished or discarded workout | No-op, then `reconcile()` ends the stale activity. |
| Double tap on Done set | The second intent sees `setId` already complete and does nothing. |
| Two workouts (live and guided) | `beginGuided` already refuses while a live workout runs (`AppModel+Guided.swift`). The guided player gets no Live Activity in this spec (§14). |
| Time-zone change in Settings | The settings signature triggers `rescheduleAll` immediately. This fixes the M8 deferred minor. |
| Travelling (device zone ≠ setting) | Schedules follow the setting. The settings screen offers to switch (§6.6). |
| DST spring forward (Sydney 02:00→03:00) | GTG and reminder times in the gap: GTG skips the prompt (existing `wallClock`); a reminder moves one hour later (server parity). Quiet-hours checks use wall-clock minutes. |
| DST fall back | A repeated wall time fires once, at its first occurrence (existing). |
| Quiet hours across midnight (22:00–07:00) | Handled by `QuietHours.contains`. |
| Quiet hours swallow a GTG window | Prompts are dropped. The settings footer warns "N prompts fall in quiet hours". The server engine excludes them from projected fatigue. |
| Quiet hours swallow the reminder | §6.5 rule: move it to the end if it is still at least 10 min before the session, otherwise "starting soon", otherwise drop it. |
| Start equals end | Quiet hours off (the UI blocks saving it). |
| Several devices | Notification prefs sync. Delivery is per device ("Deliver on this iPhone"). Duplicate GTG answers are removed by `prompt_at` (§8.3). Live workouts are local to one device by design (`LiveWorkoutHoldback`). A plan started on device A clears device B's reminder on B's next sync, because the status becomes `started`. |
| Apple Watch | Mirrors iPhone notifications and actions, including "Other reps…" dictation (M8 number-word parser). Live Activities appear in the Smart Stack. |
| Duplicate prompts on one device | Each scheduler removes its own prefix before adding. There is one snooze at a time. `plan.ready.<id>` and `plan.remind.<date>` are stable ids, so adding again replaces. |
| A program edited after prompts were delivered | `GTGLogStore` logs the program's current `exerciseId` (existing). A deleted program logs nothing (existing). A delivered prompt for a program that is now paused still logs if the user acts on it; that was their choice. |
| Over the 64 cap | `NotificationBudget` (§6.4). GTG is trimmed first, keeping the soonest. |
| BGAppRefresh never runs (Low Power Mode, or the user disabled it) | 72 h horizon. Each foreground refills. Plan-ready may only arrive on the next open; the settings footer says so. |
| Sign-out or account switch | `notifications.removeAll()`: every Eddy prefix pending and delivered, every Live Activity ended at once, and the device-local plan-ready snapshot and skipped-set keys cleared. Extends `AppModel.resetAccountState`. |
| Old app build syncing `user_settings` | It omits `notifications`, and the server keeps the stored value (`encode()` only writes the columns present). |
| A newer client's unknown prefs keys | Preserved through the raw-JSON merge on iOS and `.passthrough()` on the server. |
| UI-test mode | All system calls go through fakes (`NotificationCenterClient`, the activity controller protocol), and nothing schedules (the existing `isUITesting` guards). |

## 12. Contract changes (update `00-contracts.md` in the PR that makes each one)

1. `user_settings.notifications` (JSON, nullable). The `NotificationPrefs` shape in §5.1 is the zod source of truth,
   in `backend/src/settings/notifications.ts`.
2. `gtg_programs.paused_until` (ISO, nullable). `gtg_sets.prompt_at` (ISO, nullable). Natural key `(program_id, prompt_at)`.
3. `TrainingState.gtg[]` += `pauses: { from, until, plan_id, muscle_id, recovery_pct_without_pause, recovery_pct_with_pause }[]`.
4. `EngineInput` += optional `notificationPrefs` (resolved) and `gtgPrograms[].pausedUntil`.
5. iOS: `GTGNotificationDelegate` is renamed `EddyNotificationDelegate`. `RestTimerAttributes` is replaced by
   `WorkoutActivityAttributes`. `AppModel.shared` exists.

## 13. Phased rollout

Each task is one PR, with tests, and leaves `pnpm test`, `pnpm typecheck` and the iOS `xcodebuild test` green. Phases
ship in order. Within a phase, the backend and iOS tasks can run in parallel where noted.

### Phase 0: foundation (iOS refactor, no visible change)

| # | Task | Files | Tests |
|---|---|---|---|
| 0.1 | `NotificationIdentifiers` and `NotificationCenterClient` (generalise `GTGNotificationCenter`; keep a typealias). | `Core/Notifications/*`, `Core/GTG/GTGNotificationService.swift` | Existing GTG tests pass unchanged. |
| 0.2 | `NotificationPermissionService`, routing the four `requestAuthorization` call sites through it, with the `.providesAppNotificationSettings` option. | `RestTimerController.swift`, `GuidedBackgroundCues.swift`, `GTGNotificationService.swift`, `GTGProgramEditorView.swift`, `AppModel.swift` | `NotificationPermissionServiceTests` (fake states, no prompt from background, 7-day "Not now"). |
| 0.3 | `EddyNotificationDelegate` (rename and route by category) and `AppRoute` handling in `RootView`. | `Core/GTG/GTGNotificationDelegate.swift` → `Core/Notifications/EddyNotificationDelegate.swift`, `AppModel+GTG.swift`, `RootView.swift` | Existing delegate tests, plus routing tests. |
| 0.4 | `NotificationBudget`, and `NotificationCoordinator` wrapping `GTGNotificationService`. `GTGLifecycleModifier` becomes `NotificationLifecycleModifier`. Sign-out calls `notifications.removeAll()`. | `Core/Notifications/*`, `Features/GTG/GTGLifecycleModifier.swift`, `AppModel.swift` | `NotificationBudgetTests`, `AccountResetTests` extended. |

### Phase 1: settings

| # | Task | Files | Tests |
|---|---|---|---|
| 1.1 (backend) | Migration `0013_notifications.sql` (all three columns). `NotificationPrefs` zod. `SYNC_TABLES` and `ROW_VALIDATORS`. `sync-tables:export`. | `backend/migrations/`, `src/settings/notifications.ts`, `src/db/sync-tables.ts`, `src/sync/service.ts` | `notification-prefs.test.ts` (defaults, passthrough, validator); `schema.test.ts` and `seq.test.ts` table lists; sync round trip; an old-client partial row keeps `notifications`. |
| 1.2 (backend) | `get_settings` and `update_settings` `notifications` (deep merge, null resets). MCP instructions bullet. | `src/settings/service.ts`, `src/mcp/tools/settings.ts`, `src/mcp/instructions.ts` | `mcp-settings-tools.test.ts` (merge, reset, validation text, user scoping). |
| 1.3 (iOS) | `UserSettings.notifications`, `NotificationPrefs` Codable with merge, `SettingsStore.setNotificationPrefs`. | `Core/Models/UserSettings.swift`, `Core/Notifications/NotificationPrefs.swift`, `Features/Settings/SettingsStore.swift` | `SettingsModelTests` (round trip, unknown keys kept), `NotificationPrefsTests`. |
| 1.4 (iOS) | `NotificationSettingsView` and the Settings row: permission banners, categories, training-time row, quiet hours, the GTG programs list, This iPhone, test notification. | `Features/Settings/NotificationSettingsView.swift`, `SettingsView.swift` | UI test in UITest mode with a fake permission state. Screenshots (light and dark) in `docs/screenshots/`. |
| 1.5 (iOS) | Apply prefs: master and category switches gate GTG, rest-over and guided cues; `QuietHours` applied to GTG; "Deliver on this iPhone"; reschedule on settings signature, time-zone change and significant time change. | `Core/Notifications/QuietHours.swift`, `Core/GTG/NotificationScheduler.swift`, `RestTimerController.swift`, `GuidedBackgroundCues.swift`, `NotificationLifecycleModifier` | `QuietHoursTests` (cross-midnight, DST Sydney both ways, start = end), `NotificationSchedulerTests` extended, `GTGScheduleInputTests`. |

### Phase 2: live workout

| # | Task | Files | Tests |
|---|---|---|---|
| 2.1 | `RestTimerState.pause` and `resume`; `RestTimerController` pause API; the rest bar gets Pause and Resume. | `RestTimer.swift`, `RestTimerController.swift`, `LiveWorkoutView.swift` | `RestTimerTests` extended. |
| 2.2 | `LiveWorkoutCursor` (supersets, per-side, skipped ids persisted per workout). | `Core/LiveWorkout/LiveWorkoutCursor.swift`, `WorkoutSession.swift` | `LiveWorkoutCursorTests`. |
| 2.3 | `WorkoutActivityAttributes`, `WorkoutActivityState.make`, `WorkoutLiveActivity` widget (all phases), and `WorkoutActivityController` (start, update, end, reconcile, legacy cleanup). Replaces `SystemRestAlertPresenter`'s activity half. | `Shared/`, `EddyWidgets/`, `Core/LiveWorkout/`, `AppModel.swift` | `WorkoutActivityStateTests` (copy, under 2 KB), `ActivityReconcilerTests` (fake activity store). |
| 2.4 | `LiveWorkoutIntents` and `LiveWorkoutCommandHandler`; `AppModel.shared` with `AppDependencyManager`. | `Shared/LiveWorkoutIntents.swift`, `App/EddyApp.swift`, `App/AppModel.swift` | `LiveWorkoutIntentTests` (cold resume from an in-memory container, stale ids, double tap). |
| 2.5 | Rest-over upgrades: next-set body, time-sensitive entitlement and level, `rest_alert` modes. `check-signing.sh` updated. | `RestTimerController.swift`, `Eddy.entitlements`, `scripts/check-signing.sh` | `RestTimerTests` (content per mode). Device checklist. |

### Phase 3: GTG

| # | Task | Files | Tests |
|---|---|---|---|
| 3.1 | Dynamic categories, Snooze, progress body, `prompt_at` in `userInfo`, `summaryArgument`. | `GTGNotificationContent.swift`, `EddyNotificationDelegate.swift`, `GTGNotificationService.swift` | `GTGNotificationContentTests`, `GTGSnoozeTests` (overlap with the next prompt, window end, quiet hours). |
| 3.2 | `prompt_at` deduplication: iOS `GTGSet.promptAt`, `GTGLogStore` local check, and `SyncEngine` drops a `duplicate:` rejection for `gtg_sets`. Backend `naturalKey`. | `Core/Models/GTGSet.swift`, `GTGLogStore.swift`, `Core/Sync/SyncEngine.swift`, `backend/src/db/sync-tables.ts` | `gtg-prompt-dedupe.test.ts` (backend), `GTGLogStoreTests`, `SyncEngineTests`. |
| 3.3 | `paused_until`: model, the iOS scheduler, the engine's `gtgPromptTimes`, `update_gtg_program`, and Pause or Resume on the GTG detail screen. | `GTGProgram.swift`, `NotificationScheduler.swift`, `engine/gtg.ts`, `gtg/repo.ts`, `mcp/tools/gtg.ts`, `Features/GTG/GTGProgramDetailView.swift` | `engine-gtg-events.test.ts`, `mcp-gtg.test.ts` ("tomorrow", past, null, scoping), `NotificationSchedulerTests`. |
| 3.4 (backend) | `gtgPauseWindows`, prefs in `EngineInput` (quiet hours and switches in the projection), `TrainingState.gtg[].pauses`, the plan rule uses the paused projection, instructions. | `engine/gtg.ts`, `engine/gtg-rule.ts`, `engine/load.ts`, `shared/training-state.ts`, `mcp/instructions.ts` | `engine-gtg-pause.test.ts` (k search, several sessions, DST day, quiet hours, prefs off), `engine-gtg-rule.test.ts` and `gtg-training-state.test.ts` updated. |
| 3.5 (iOS) | Consume `pauses`: scheduler, Today card copy, the optional passive pause note. | `TrainingState.swift`, `GTGNotificationService.swift`, `GTGTodayCard.swift` | `TrainingStateTests` (decode), `GTGPauseWindowTests`. |
| 3.6 (iOS) | GTG day Live Activity (path 1), `LogGTGSetIntent`. | `Shared/GTGDayAttributes.swift`, `EddyWidgets/GTGDayLiveActivity.swift`, `Core/LiveWorkout/GTGDayActivityController.swift` | `GTGDayActivityTests` (start conditions, end at window, workout hides). |

### Phase 4: reminders and plan ready

| # | Task | Files | Tests |
|---|---|---|---|
| 4.1 | `WorkoutReminderScheduler`, the `PLAN_REMINDER` category and actions (Start, Snooze, Skip today). | `Core/Notifications/WorkoutReminderScheduler.swift`, the delegate, `TodayActions.swift` | `WorkoutReminderSchedulerTests` (variants, statuses, DST gap, the quiet-hours rule). |
| 4.2 | `PlanReadyDetector` wired after sync and BG refresh; `RootView` BG-refresh condition. | `Core/Notifications/PlanReadyDetector.swift`, `AppModel+GTG.swift` (`handleAppRefresh`), `RootView.swift` | `PlanReadyDetectorTests` (new, updated, foreground suppression, merge with the reminder). |
| 4.3 (optional) | Muscle-ready alerts. | `Core/Notifications/RecoveryAlertScheduler.swift` | Unit tests. |

### Phase 5: server push (only if spike S1 passes; paid team only)

| # | Task |
|---|---|
| 5.0 | Spikes S1 and S2 (and S3 if Q6 asks for it). Write up the results in `docs/superpowers/logs/`. |
| 5.1 | `devices` table and routes, iOS registration, `aps-environment`. |
| 5.2 | APNs client (`backend/src/push/apns.ts`: JWT via `jose`, collapse ids, 410 cleanup). |
| 5.3 | Plan-ready push from plan writes, with local suppression. |
| 5.4 | GTG day push-to-start and update pushes (cron `*/15`). |

## 14. Testing plan

**Backend (Vitest with `@cloudflare/vitest-pool-workers`).**

- New files: `notification-prefs.test.ts`, `engine-gtg-pause.test.ts`, `gtg-prompt-dedupe.test.ts`.
- Extended: `mcp-settings-tools.test.ts`, `mcp-gtg.test.ts`, `engine-gtg-rule.test.ts`, `gtg-training-state.test.ts`,
  and the schema and seq table lists.
- Fixtures: build on `test/engine-gtg-fixtures.ts`.
- DST cases use `Australia/Sydney` 2026-10-04 (spring forward) and 2027-04-04 (fall back), as in M8.

**iOS (Swift Testing; `iPhone 17 Pro`, iOS 26.2).**

- New pure tests:
  - `QuietHoursTests`, `NotificationPrefsTests`, `NotificationBudgetTests`;
  - `LiveWorkoutCursorTests`, `WorkoutActivityStateTests`;
  - `WorkoutReminderSchedulerTests`, `PlanReadyDetectorTests`;
  - `GTGSnoozeTests`, `GTGPauseWindowTests`.
- Service tests with fakes (`NotificationCenterClient`, the activity store): `NotificationPermissionServiceTests`,
  `ActivityReconcilerTests`, `LiveWorkoutIntentTests`, `GTGDayActivityTests`.
- Extended: `NotificationSchedulerTests`, `GTGNotificationContentTests`, `GTGLogStoreTests`, `SyncEngineTests`,
  `RestTimerTests`, `SettingsModelTests`, `AccountResetTests`, `TrainingStateTests`.
- UI tests (XCUITest, UITest mode): the Notifications screen in each permission state (fake), category toggles hiding
  their sub-rows, and quiet-hours validation.

**Device checklist** (record the results in `docs/superpowers/logs/notifications.md`):

1. A workout Live Activity on the lock screen and in the Dynamic Island: Done set, Skip, Pause, +15 s and Skip rest
   with the phone locked; the same with the app swiped away.
2. Rest over: the stale "Go" state and the sound with the phone locked; Time Sensitive breaking through a Focus.
3. A kill mid-workout, then relaunch: one activity (no duplicate), the session resumed.
4. GTG: Done · N, Other reps (Watch dictation), Snooze, Skip with the app killed; a second iPhone answering the same
   prompt leaves one set after sync.
5. Quiet hours over midnight; a time-zone change in Settings reschedules at once (inspect the pending list with a
   debug row on "This iPhone").
6. Auto-pause: Claude creates a pull session for 18:00 with a pull-up GTG program active. Prompts stop at the
   computed time, the Today card explains why, and prompts resume after the session.
7. Reminder Start, Snooze and Skip today; plan-ready after BGAppRefresh (trigger it with the Xcode debugger's
   `_simulateLaunchForTaskWithIdentifier`).
8. Permission denied, provisional, and lock screen off: the banners and the Open Settings link.

## 15. Open questions

1. **Defaults.** Should workout reminders and plan-ready be **on** by default for existing users? (Proposed: yes,
   30 min before.) Should quiet hours be **off** by default? (Proposed: off, because 22:00–07:00 would swallow a
   06:30 reminder for the 07:00 default training time.)
2. **Travelling.** Should notifications follow the device time zone automatically, or keep using
   `user_settings.timezone` and offer to switch (proposed)?
3. **Session time.** Planned workouts have only a `date`, and their time is `preferred_training_time`. Should
   `planned_workouts` get an optional `start_time` (HH:MM)? It would make reminders and GTG auto-pause accurate on
   days the user trains at a different time, and Claude could set it.
4. **Server push.** Is phase 5 (APNs: reliable plan-ready, GTG Live Activity push-to-start) worth a paid-team-only
   feature and the Workers HTTP/2 spike? Or is local-only enough?
5. **"Pause" in a live workout.** Pause the rest timer only (proposed), or also the workout's duration clock? The
   clock would need a `paused_s` on `workouts` and changes to the engine and history duration.
6. **Rest-over loudness.** Is a Time Sensitive notification enough, or should rest-over use AlarmKit to sound through
   silent mode?
7. **Auto-pause scope.** Should prompts resume 2 h after the session's planned start (proposed), at the end of the
   workout, or the next day? Should GTG also pause *after* a heavy session on the same muscles?
8. **Muscle-ready alerts.** Wanted at all, or drop phase 4.3?
9. **Claude and notification settings.** Should `update_settings.notifications` be writable by Claude (proposed:
   yes, with the existing "confirm settings changes with the user first" rule), or read-only?
10. **Free signing.** Can a Personal Team sign the Time Sensitive entitlement? If not, free builds use `.active` for
    rest-over (no change from today).
11. **GTG Live Activity.** Is a lock-screen summary wanted on top of progress in each prompt? It only starts when the
    app is opened in the window until push or S2 allows otherwise.

## 16. Alternatives considered

- **A separate `notification_settings` table**, rather than a column on `user_settings`. It isolates last-writer-wins
  conflicts, but needs a new SwiftData model, registry entry, wipe entry and MCP join. It is kept as a fallback
  (§5.1).
- **Prefs inside `user_settings.preferences`.** Rejected: `preferences` is free-form planning context for Claude, and
  the app writes the whole row anyway.
- **Server-scheduled push for everything.** Rejected for now: no APNs exists, free signing cannot use it, the Workers
  HTTP/2 question is open, and local triggers are already proven for GTG.
- **Per-program notification settings** (sound, quiet hours per program). Rejected: the per-program window is enough,
  and global quiet hours cover the rest.
- **Deterministic GTG set ids**, instead of a `prompt_at` natural key. Rejected: ids are UUIDv7 by contract, and the
  natural-key mechanism already exists (`backend/src/sync/dedupe.ts`).
