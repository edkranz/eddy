# Milestone 1b: iOS app foundation + core logging Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Eddy iOS app (SwiftUI + SwiftData, offline-first) up to the M1 "done when": the user can sign in, log a full gym session offline (every tracking type, set type, supersets, rest timer with Live Activity, plate calculator, warm-up generator), manage the exercise library, routines, folders, equipment profiles and units, import Hevy history, and see everything synced to the backend.

**Architecture:** An XcodeGen project (`ios/project.yml`) with four targets: the `Eddy` app, the `EddyWidgets` Live Activity extension, `EddyTests` (Swift Testing) and `EddyUITests` (XCUITest). `Core/` holds the SwiftData models (one per synced D1 table, foreign keys as plain fields), a table-agnostic `SyncEngine` built on the `SyncRecord` protocol and `[String: JSONValue]` rows, an actor `APIClient` with single-flight token refresh, auth, and the reference-data loader. `Features/` holds one folder per tab; every rule that can be pure (plate maths, warm-ups, previous-set matching, substitutes, rest timer, summaries, drafts, stores) lives in a small testable type, and SwiftUI views only wire those types to the screen. `AppModel` (`@Observable`, `@MainActor`) owns the services and the live `WorkoutSession`.

**Tech Stack:** Xcode 26.2, Swift 6.2 (language mode 6, `SWIFT_STRICT_CONCURRENCY=complete`), iOS 26.0 deployment target, XcodeGen 2.45, SwiftUI, SwiftData, ActivityKit + WidgetKit, UserNotifications, AuthenticationServices, Security (Keychain), Synchronization (`Mutex`), Swift Testing, XCTest (UI tests only).

**Spec:** `docs/superpowers/specs/2026-09-30-aio-fit-design.md` (the iOS half of §14 milestone 1; §6 sync, §10 iOS app).
**Binding contracts:** `docs/superpowers/plans/00-contracts.md` (§3 wire, §5 sync, §6 REST, §8 TemplateDoc, §10 iOS). Also read the header of `docs/superpowers/plans/2026-09-30-m1a-backend-foundation.md` ("Contract deviations and additions"): this plan follows its additions (equipment vocabulary, reference rows, first sign-in creates `user_settings`, Hevy import details).

**How this plan was checked:** every Swift, YAML, JSON and shell block below was compiled and run on Xcode 26.2 / iPhone 17 Pro (iOS 26.2) with strict concurrency, task by task in order: after each task the whole project builds and every unit test written so far passes. The final state is 134 unit tests in 34 suites plus one XCUITest, with zero compiler warnings.

### Contract deviations and clarifications (explicit, per the contracts preamble)

Task 5 writes deviation 1 into `00-contracts.md` §10 in the same commit as the protocol. The others are clarifications of behaviour the contracts do not pin down; they need no contract change.

1. **`SyncRecord` identity is `syncId: String`, not `id: UUID`.** Contracts §10 gives synced rows `id: UUID` and reference rows `id: String`, but `Exercise` is both: reference slugs and custom UUIDv7 rows share one table and one model, so `Exercise.id` must be `String`. The protocol therefore requires `var syncId: String { get }` (the lowercase wire id). UUID-keyed models implement it as `id.wireString`. The protocol also gains `var createdAt: Date { get set }` and `static func fetchDirty(in:) throws -> [Self]` (SwiftData cannot run a `#Predicate` through a protocol requirement, so each model supplies its own concrete query).
2. **Storage shapes inside SwiftData.** Property names stay the camelCase of the columns, but a few are stored differently: `Routine.doc` is a computed `TemplateDoc` over `docData: Data` (exact JSON round trip); `UserSettings.preferences` is JSON `Data`; enum-like columns (`sets.type`, `exercises.tracking_type`, `exercises.category`) are stored as raw `String` so `#Predicate` can use them, with typed accessors (`setType`, `tracking`, `categoryKind`). `WorkoutExercise.restS` and `WorkoutSet.targetRepsMin/targetRepsMax/targetRir` are **local-only** fields (not columns, never in `toRow()`).
3. **In-progress workouts are never pushed** (spec §6 "kept locally only and synced when finished"). `SyncEngine` holds back the active workout, its exercises and their sets. Because those rows have never reached the server, removing a set or exercise during a live workout, dropping unticked sets on Finish, and discarding a workout **delete the SwiftData rows** instead of writing tombstones. Every row that has ever been synced is still only tombstoned.
4. **Sign-out is a local reset.** `AppModel.signOut()` syncs once, then deletes all user-owned SwiftData rows (reference data stays) and the cursor, so another account never sees the previous user's data. This is not a sync delete; nothing is sent to the server.
5. **Store recovery.** If the on-disk SwiftData store cannot be opened (a development build changed a property type), `EddySchema.makeContainer` deletes the store files and creates a new one; the next sync re-downloads everything. `VersionedSchema` migrations replace this before the first TestFlight build.
6. **Equipment** follows the M1a addition 3: `exercises.equipment` and `equipment_profiles.equipment` are JSON arrays over `barbell, ez_bar, dumbbell, kettlebell, cable, machine, bands, medicine_ball, exercise_ball, foam_roller, bench, pull_up_bar, dip_bars, rings, other`, and `[]` means bodyweight. The iOS decoder also accepts a legacy scalar string (`"body only"` → `[]`).
7. **Layout additions** (not in contracts §10, no conflict): `Eddy/App/{AppConfig,SignInView,UITestSeeder}.swift`, `Core/Models/{ModelTypes,EddySchema,LocalStore}.swift`, `Core/API/DTOs.swift`, `Features/Shared/NumericField.swift`, `ios/scripts/test.sh`. `Config/Base.xcconfig` holds both API URLs with `[config=Debug]`/`[config=Release]` conditionals, so no per-configuration xcconfig files are needed. Settings opens as a sheet from a gear button on Today and Train (a sixth tab would fall into iOS's "More" overflow).

## Global Constraints

- iOS deployment target **26.0**; Xcode **26.2**; Swift 6 language mode with `SWIFT_STRICT_CONCURRENCY=complete`; XcodeGen **2.45**; test simulator `iPhone 17 Pro` (iOS **26.2**).
- Targets `Eddy` (app), `EddyWidgets` (widget extension: Live Activity), `EddyTests`, `EddyUITests`. Bundle IDs `au.eddy.app` and `au.eddy.app.widgets`; app group `group.au.eddy.app`; capability Sign in with Apple. `Eddy.xcodeproj` is generated and gitignored; `Config/Local.xcconfig` (gitignored) holds `DEVELOPMENT_TEAM`.
- API base URL is read from Info.plist key `EddyAPIBaseURL` (from the xcconfig): Debug `http://localhost:8787`, Release `https://api.eddy.au`.
- Wire (contracts §3): snake_case JSON keys; timestamps ISO-8601 UTC with milliseconds `2026-09-30T21:04:05.123Z`; IDs lowercase UUIDv7; booleans `true`/`false`; JSON columns are real JSON values; **metric only** (kg, m, s). `UnitFormatter` converts kg ↔ lb for display and input only.
- SwiftData (contracts §10): foreign keys are `UUID`/`String` fields, never `@Relationship`; every synced model has `updatedAt`, `createdAt`, `deletedAt`, `serverSeq`, `needsSync`; every local mutation calls `touch()`; deleting sets `deletedAt` and calls `touch()` (except never-synced live-workout rows, deviation 3).
- Sync (contracts §5): push dirty rows in batches of **≤ 500**; pull while `has_more`; save `cursor` to `UserDefaults` key **`eddy.sync.cursor`**. Rejected rows stay in the outbox.
- Spec §1/§6: "It works offline at the gym." "Workout in progress: kept locally only and synced when finished. It survives a crash because it is in SwiftData." Sync runs on app open and foreground and on workout finish.
- Spec §10 live workout: previous performance inline; inputs by tracking type; RIR quick picker 0–5+ (5 means "5+"); set types `warmup|normal|drop|failure|negative`; per-side toggle; supersets; notes; swap via `/v1/exercises/:id/substitutes` with local muscle matching offline; rest timer auto-starts with a per-exercise default, shows as a Live Activity and fires a local notification; plate calculator from settings bar + plates; warm-up generator.
- Dev auth: the Debug build shows a "Dev sign-in" button that calls `POST /v1/auth/dev { apple_sub }` (404 unless the backend runs with `DEV_AUTH=1`).
- Tests use Swift Testing (`import Testing`) for unit tests and XCUITest for the one UI test. **No test needs the backend**: HTTP goes through `MockURLProtocol`, and sync/reference/substitutes/import use protocol fakes.
- Run tests with `ios/scripts/test.sh [TestIdentifier …]` (Task 1). It runs `xcodegen generate --spec ios/project.yml` and then `xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2'` (the contracts §10 commands), printing only the summary. The full log is at `$TMPDIR/eddy-test.log`.
- Commit after every task. Commands run from the repo root.

## Review Focus

The spec implies these inputs and failure modes, but no single requirement names them. Each one is pinned by a test in the owning task.

1. **Timestamps that do not survive a round trip.** `Date.ISO8601FormatStyle` truncates fractional seconds, so a parsed `.123Z` can print as `.122Z`. Last-writer-wins would then treat an unchanged row as older. Expected: format → parse → format is the identity for every millisecond. Test: Task 2, `ISO8601Tests.roundTripsEveryMillisecond`.
2. **The app is killed mid-workout** (crash, OS memory pressure, dead battery). Expected: every set edit is already saved; on relaunch the live workout reopens with nothing lost, and it is never pushed half-finished. Tests: Task 16, `WorkoutSessionTests.mutationsAreSavedImmediately`; Task 10, `SyncEngineTests.holdsBackInProgressWorkout`.
3. **Offline at the gym with an expired access token.** The refresh call fails with no network. Expected: the user stays signed in, the outbox and cursor are untouched, and Swap still offers local substitutes. Tests: Task 9, `APIClientTests.offlineRefreshKeepsSession`; Task 10, `SyncEngineTests.offlineLeavesEverythingDirtyAndCursorUnchanged`; Task 18, `SubstituteTests.serviceFallsBackToLocalWhenOffline`.
4. **A row edited while its push is in flight** (the user ticks a set as a sync starts). Expected: the newer local edit stays dirty and is pushed next time; a stale pulled copy never overwrites it. Tests: Task 10, `SyncEngineTests.editDuringFlightStaysDirty`; Task 7, `SyncRecordTests.lastWriterWinsKeepsNewerLocalEdit`.
5. **A new build whose SwiftData schema changed** (a property type changed between development builds). Expected: no crash loop at launch; the store is recreated and re-synced. Test: Task 5, `EddySchemaTests.unreadableStoreIsReplacedInsteadOfCrashing`.

---

## File structure

```
ios/
  project.yml                          XcodeGen spec (4 targets, scheme Eddy runs unit + UI tests)
  .gitignore                           generated project, Info.plists, entitlements, Local.xcconfig
  Config/Base.xcconfig                 bundle IDs, API_BASE_URL per configuration, simulator signing
  scripts/test.sh                      xcodegen + xcodebuild test with a filtered summary
  Shared/RestTimerAttributes.swift     ActivityAttributes shared by app + widget
  EddyWidgets/EddyWidgetsBundle.swift  widget bundle entry point
  EddyWidgets/RestTimerLiveActivity.swift  lock screen + Dynamic Island UI
  Eddy/
    App/EddyApp.swift                  @main; injects AppModel + model container
    App/AppConfig.swift                Info.plist base URL, UI-testing launch flag
    App/AppModel.swift                 @Observable service owner, live session, sign-out
    App/RootView.swift                 sign-in gate, tab shell, live workout cover, sync triggers
    App/SignInView.swift               Sign in with Apple + Debug "Dev sign-in"
    App/UITestSeeder.swift             fixtures for -eddy-ui-testing
    Core/Util/UUIDv7.swift  Core/Util/ISO8601.swift
    Core/Units/UnitFormatter.swift
    Core/Template/TemplateDoc.swift
    Core/Sync/JSONValue.swift          JSONValue, Row, typed row accessors
    Core/Sync/SyncRecord.swift         protocol + touch/markDeleted/LWW helpers
    Core/Sync/SyncRegistry.swift       synced types in push order
    Core/Sync/SyncEngine.swift         push → pull → cursor; live-workout holdback
    Core/API/APIError.swift  Core/API/DTOs.swift  Core/API/Endpoints.swift  Core/API/APIClient.swift
    Core/Auth/Keychain.swift           TokenStore, KeychainTokenStore, InMemoryTokenStore
    Core/Auth/AuthManager.swift
    Core/Reference/ReferenceLoader.swift
    Core/Models/ModelTypes.swift       SetType, TrackingType, ExerciseMuscle, PlateSpec, BandSpec, EquipmentCatalog…
    Core/Models/{Muscle,Exercise,UserSettings,EquipmentProfile,RoutineFolder,Routine,Workout,WorkoutExercise,WorkoutSet}.swift
    Core/Models/EddySchema.swift       model list + container factory with store recovery
    Core/Models/LocalStore.swift       wipe on sign-out, pending-change count
    Features/Shared/NumericField.swift text fields bound to optional numbers (kg/lb aware)
    Features/Library/{ExerciseFilter,ExerciseDraft,ExerciseLibraryView,ExerciseDetailView,ExerciseEditorView}.swift
    Features/Train/{RoutineStore,RoutineDraft,TrainView,RoutineEditorView}.swift
    Features/Workout/{WorkoutSession,PreviousPerformance,WorkoutSummary,PlateCalculator,WarmupGenerator,
                      RestTimer,RestTimerController,Substitutes,LiveWorkoutView,SetRowView,WorkoutToolsViews}.swift
    Features/Settings/{SettingsStore,SettingsView}.swift
    Features/Import/{HevyImportModel,HevyImportView}.swift
    Features/Today/TodayView.swift  Features/History/HistoryView.swift
    Features/Body/BodyView.swift  Features/Fuel/FuelView.swift
    Resources/reference.json (generated by M1a data/; a stub only if absent)  Resources/Assets.xcassets
  EddyTests/                           Swift Testing suites + TestSupport + MockURLProtocol
  EddyUITests/LiveWorkoutUITests.swift
```

**Task order.** Tasks 1–18 build Core and every pure feature rule bottom-up (each task compiles on its own and adds tests). Task 19 adds `AppModel`. Tasks 20–26 add the SwiftUI screens in dependency order, each with the logic it wires. Task 27 is the end-to-end XCUITest.

---

### Task 1: XcodeGen project, targets, config, test runner

**Files:**
- Create: `ios/project.yml`, `ios/.gitignore`, `ios/Config/Base.xcconfig`, `ios/scripts/test.sh`
- Create: `ios/Eddy/App/EddyApp.swift` (placeholder), `ios/Eddy/App/AppConfig.swift`
- Create: `ios/Shared/RestTimerAttributes.swift`, `ios/EddyWidgets/EddyWidgetsBundle.swift`, `ios/EddyWidgets/RestTimerLiveActivity.swift`
- Create: `ios/Eddy/Resources/Assets.xcassets/{Contents.json,AppIcon.appiconset/Contents.json,AccentColor.colorset/Contents.json}`
- Create (only if absent): `ios/Eddy/Resources/reference.json`
- Test: `ios/EddyTests/AppConfigTests.swift`, `ios/EddyUITests/LiveWorkoutUITests.swift` (launch smoke test)

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `enum AppConfig { static func apiBaseURL(bundle: Bundle = .main) -> URL; static let uiTestingArgument = "-eddy-ui-testing"; static var isUITesting: Bool }`
  - `struct RestTimerAttributes: ActivityAttributes { struct ContentState: Codable, Hashable { var endsAt: Date; var detail: String }; var workoutName: String }` (compiled into app and widget)
  - `ios/scripts/test.sh [TestIdentifier …]` used by every later task.
  - Info.plist keys: `EddyAPIBaseURL` (= `$(API_BASE_URL)`), `NSSupportsLiveActivities = YES`, `NSAppTransportSecurity.NSAllowsLocalNetworking = YES` (plain HTTP to `localhost:8787` in Debug).

**Notes for the implementer:**
- XcodeGen generates `Eddy/Info.plist`, `EddyWidgets/Info.plist` and both `.entitlements` files from the `info:` and `entitlements:` keys on every `generate`. They are gitignored and excluded from the source globs.
- In an xcconfig, `//` starts a comment, so URLs are written `http:/$()/localhost:8787`.
- `CODE_SIGN_IDENTITY[sdk=iphonesimulator*] = -` lets simulator builds and tests run with no team. Device builds need `DEVELOPMENT_TEAM` in `ios/Config/Local.xcconfig` (contracts §11), which `Base.xcconfig` includes optionally with `#include?`.
- Never run two `ios/scripts/test.sh` at once: they share the simulator and the log file. If a run was interrupted and the next one fails with `Application failed preflight checks` / `Busy`, run `xcrun simctl shutdown all` and try again.
- `ios/Eddy/Resources/reference.json` is generated by the M1a data pipeline (M1a Task 13). If that file already exists, **keep it**. Otherwise create the small stub below so the app bundles valid reference data until M1a lands. It uses M1a's equipment vocabulary and wire format.

- [ ] **Step 1: Check the toolchain**

Run: `xcodegen --version && xcodebuild -version && xcrun simctl list devices available | grep "iPhone 17 Pro ("`
Expected: `Version: 2.45.x`, `Xcode 26.2`, and one `iPhone 17 Pro (…)` line. If the simulator is missing, install the iOS 26.2 runtime in Xcode → Settings → Components.

- [ ] **Step 2: Create the project spec, config and ignore file**

Create `ios/project.yml`:

```yaml
name: Eddy
options:
  bundleIdPrefix: au.eddy
  deploymentTarget:
    iOS: "26.0"
  xcodeVersion: "26.2"
  createIntermediateGroups: true
  groupSortPosition: top
configs:
  Debug: debug
  Release: release
configFiles:
  Debug: Config/Base.xcconfig
  Release: Config/Base.xcconfig
settings:
  base:
    SWIFT_VERSION: "6.0"
    SWIFT_STRICT_CONCURRENCY: complete
    ENABLE_USER_SCRIPT_SANDBOXING: YES
    MARKETING_VERSION: "0.1.0"
    CURRENT_PROJECT_VERSION: "1"
    CODE_SIGN_STYLE: Automatic
targets:
  Eddy:
    type: application
    platform: iOS
    sources:
      - path: Eddy
        excludes:
          - "Info.plist"
          - "Eddy.entitlements"
      - path: Shared
    dependencies:
      - target: EddyWidgets
        embed: true
        codeSign: true
    info:
      path: Eddy/Info.plist
      properties:
        CFBundleDisplayName: Eddy
        CFBundleShortVersionString: $(MARKETING_VERSION)
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        EddyAPIBaseURL: $(API_BASE_URL)
        NSSupportsLiveActivities: true
        UILaunchScreen: {}
        UISupportedInterfaceOrientations: [UIInterfaceOrientationPortrait]
        UIApplicationSceneManifest:
          UIApplicationSupportsMultipleScenes: false
        NSAppTransportSecurity:
          NSAllowsLocalNetworking: true
    entitlements:
      path: Eddy/Eddy.entitlements
      properties:
        com.apple.developer.applesignin: [Default]
        com.apple.security.application-groups: [group.au.eddy.app]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EDDY_APP_BUNDLE_ID)
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        TARGETED_DEVICE_FAMILY: "1"
    scheme:
      testTargets:
        - EddyTests
        - EddyUITests
      gatherCoverageData: false
  EddyWidgets:
    type: app-extension
    platform: iOS
    sources:
      - path: EddyWidgets
        excludes:
          - "Info.plist"
          - "EddyWidgets.entitlements"
      - path: Shared
    info:
      path: EddyWidgets/Info.plist
      properties:
        CFBundleDisplayName: Eddy Widgets
        CFBundleShortVersionString: $(MARKETING_VERSION)
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        NSExtension:
          NSExtensionPointIdentifier: com.apple.widgetkit-extension
    entitlements:
      path: EddyWidgets/EddyWidgets.entitlements
      properties:
        com.apple.security.application-groups: [group.au.eddy.app]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(EDDY_WIDGETS_BUNDLE_ID)
        TARGETED_DEVICE_FAMILY: "1"
        SKIP_INSTALL: YES
  EddyTests:
    type: bundle.unit-test
    platform: iOS
    sources:
      - path: EddyTests
    dependencies:
      - target: Eddy
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: au.eddy.app.tests
        GENERATE_INFOPLIST_FILE: YES
  EddyUITests:
    type: bundle.ui-testing
    platform: iOS
    sources:
      - path: EddyUITests
    dependencies:
      - target: Eddy
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: au.eddy.app.uitests
        GENERATE_INFOPLIST_FILE: YES
        TEST_TARGET_NAME: Eddy
```

Create `ios/Config/Base.xcconfig`:

```text
// Shared build settings for every Eddy target.
// Local.xcconfig is gitignored and holds DEVELOPMENT_TEAM for device builds.
#include? "Local.xcconfig"

EDDY_APP_BUNDLE_ID = au.eddy.app
EDDY_WIDGETS_BUNDLE_ID = au.eddy.app.widgets

// "//" starts a comment in xcconfig files, so the scheme separator is split with $().
API_BASE_URL[config=Debug] = http:/$()/localhost:8787
API_BASE_URL[config=Release] = https:/$()/api.eddy.au

// Simulator builds sign locally, so no team is needed to run tests.
CODE_SIGN_IDENTITY[sdk=iphonesimulator*] = -
```

Create `ios/.gitignore`:

```text
# Generated by `xcodegen generate` from project.yml
Eddy.xcodeproj/
Eddy/Info.plist
Eddy/Eddy.entitlements
EddyWidgets/Info.plist
EddyWidgets/EddyWidgets.entitlements
# Per-developer signing team
Config/Local.xcconfig
build/
*.xcresult
```

- [ ] **Step 3: Create the test runner**

Create `ios/scripts/test.sh`:

```bash
#!/usr/bin/env bash
# Regenerates the Xcode project and runs tests on the iPhone 17 Pro simulator.
# Usage: ios/scripts/test.sh [TestIdentifier ...]
#   ios/scripts/test.sh                          all unit and UI tests
#   ios/scripts/test.sh EddyTests/UUIDv7Tests    one Swift Testing suite
#   ios/scripts/test.sh EddyTests                all unit tests
# The full log is written to $TMPDIR/eddy-test.log.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --spec project.yml --quiet || exit 1
args=()
for t in "$@"; do args+=("-only-testing:$t"); done
log="${TMPDIR:-/tmp}/eddy-test.log"
xcodebuild test -project Eddy.xcodeproj -scheme Eddy \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' \
  ${args[@]+"${args[@]}"} >"$log" 2>&1
status=$?
grep -E '✘|✔ Test run with|error:|Test Case .*(passed|failed)|\*\* TEST' "$log" | grep -v 'CoreData:' | sort -u
exit $status
```

Run: `chmod +x ios/scripts/test.sh`

- [ ] **Step 4: Create the placeholder app, the Live Activity widget and assets**

Create `ios/Eddy/App/EddyApp.swift`:

```swift
import SwiftUI

/// Placeholder entry point. Task 26 replaces this with the real app shell.
@main
struct EddyApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Eddy")
                .font(.largeTitle.bold())
        }
    }
}
```

Create `ios/Shared/RestTimerAttributes.swift`:

```swift
import ActivityKit
import Foundation

/// Live Activity for the rest timer. Compiled into both the app and the EddyWidgets extension.
struct RestTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When the rest ends. The widget renders a system countdown to this date.
        var endsAt: Date
        /// e.g. "Bench Press · set 2 of 4"
        var detail: String
    }

    var workoutName: String
}
```

Create `ios/EddyWidgets/EddyWidgetsBundle.swift`:

```swift
import SwiftUI
import WidgetKit

@main
struct EddyWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RestTimerLiveActivity()
    }
}
```

Create `ios/EddyWidgets/RestTimerLiveActivity.swift`:

```swift
import ActivityKit
import SwiftUI
import WidgetKit

/// Lock screen + Dynamic Island presentation of the rest timer.
struct RestTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestTimerAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "timer")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rest").font(.headline)
                    Text(context.state.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(timerInterval: Date.now...max(Date.now, context.state.endsAt), countsDown: true)
                    .monospacedDigit()
                    .font(.title.bold())
                    .frame(maxWidth: 110, alignment: .trailing)
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.6))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Rest", systemImage: "timer").font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: Date.now...max(Date.now, context.state.endsAt), countsDown: true)
                        .monospacedDigit()
                        .font(.title2.bold())
                        .frame(maxWidth: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.detail).font(.subheadline).lineLimit(1)
                }
            } compactLeading: {
                Image(systemName: "timer")
            } compactTrailing: {
                Text(timerInterval: Date.now...max(Date.now, context.state.endsAt), countsDown: true)
                    .monospacedDigit()
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "timer")
            }
        }
    }
}
```

Create `ios/Eddy/Resources/Assets.xcassets/Contents.json`:

```json
{ "info" : { "author" : "xcode", "version" : 1 } }
```

Create `ios/Eddy/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`:

```json
{
  "images" : [ { "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
```

Create `ios/Eddy/Resources/Assets.xcassets/AccentColor.colorset/Contents.json`:

```json
{
  "colors" : [ { "idiom" : "universal" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
```

Run: `test -f ios/Eddy/Resources/reference.json && echo "keep generated file" || echo "create stub"`

If it prints `create stub`, create `ios/Eddy/Resources/reference.json`:

```json
{
  "version": 0,
  "muscles": [
    {"id": "chest", "name": "Chest", "region": "upper", "musclemap_ids": [], "tau_h": 30, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0},
    {"id": "front_delts", "name": "Front delts", "region": "upper", "musclemap_ids": [], "tau_h": 24, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0},
    {"id": "triceps", "name": "Triceps", "region": "arms", "musclemap_ids": [], "tau_h": 24, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0},
    {"id": "lats", "name": "Lats", "region": "upper", "musclemap_ids": [], "tau_h": 30, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0},
    {"id": "biceps", "name": "Biceps", "region": "arms", "musclemap_ids": [], "tau_h": 24, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0},
    {"id": "quads", "name": "Quads", "region": "lower", "musclemap_ids": [], "tau_h": 36, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0},
    {"id": "glutes", "name": "Glutes", "region": "lower", "musclemap_ids": [], "tau_h": 36, "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 0}
  ],
  "exercises": [
    {"id": "barbell-bench-press-medium-grip", "user_id": null, "name": "Barbell Bench Press - Medium Grip", "source": "free-exercise-db", "category": "strength", "equipment": ["barbell"], "mechanic": "compound", "force": "push", "level": "beginner", "instructions": ["Lie back on a flat bench.", "Lower the bar to the mid chest.", "Press the bar back up."], "tracking_type": "weight_reps", "bw_factor": null, "eccentric_heavy": false, "straight_arm": false, "muscles": [{"muscle_id": "chest", "role": "primary"}, {"muscle_id": "front_delts", "role": "secondary"}, {"muscle_id": "triceps", "role": "secondary"}], "media": [], "aliases": ["bench press", "bench press (barbell)"], "ref_version": 0, "created_at": "2026-09-30T00:00:00.000Z", "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": null, "server_seq": 0},
    {"id": "pushups", "user_id": null, "name": "Pushups", "source": "free-exercise-db", "category": "calisthenics", "equipment": [], "mechanic": "compound", "force": "push", "level": "beginner", "instructions": ["Keep a straight line from head to heels.", "Lower until the chest nearly touches the floor."], "tracking_type": "bodyweight_reps", "bw_factor": 0.64, "eccentric_heavy": false, "straight_arm": false, "muscles": [{"muscle_id": "chest", "role": "primary"}, {"muscle_id": "triceps", "role": "secondary"}], "media": [], "aliases": ["push up", "push-up"], "ref_version": 0, "created_at": "2026-09-30T00:00:00.000Z", "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": null, "server_seq": 0},
    {"id": "pullups", "user_id": null, "name": "Pullups", "source": "free-exercise-db", "category": "calisthenics", "equipment": ["pull_up_bar"], "mechanic": "compound", "force": "pull", "level": "beginner", "instructions": ["Hang from the bar.", "Pull until the chin clears the bar."], "tracking_type": "bodyweight_reps", "bw_factor": 1.0, "eccentric_heavy": false, "straight_arm": false, "muscles": [{"muscle_id": "lats", "role": "primary"}, {"muscle_id": "biceps", "role": "secondary"}], "media": [], "aliases": ["pull up", "pull-up"], "ref_version": 0, "created_at": "2026-09-30T00:00:00.000Z", "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": null, "server_seq": 0},
    {"id": "barbell-squat", "user_id": null, "name": "Barbell Squat", "source": "free-exercise-db", "category": "strength", "equipment": ["barbell"], "mechanic": "compound", "force": "push", "level": "beginner", "instructions": ["Bar on upper back.", "Squat to depth and stand up."], "tracking_type": "weight_reps", "bw_factor": null, "eccentric_heavy": false, "straight_arm": false, "muscles": [{"muscle_id": "quads", "role": "primary"}, {"muscle_id": "glutes", "role": "secondary"}], "media": [], "aliases": ["squat", "squat (barbell)"], "ref_version": 0, "created_at": "2026-09-30T00:00:00.000Z", "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": null, "server_seq": 0},
    {"id": "plank", "user_id": null, "name": "Plank", "source": "free-exercise-db", "category": "calisthenics", "equipment": [], "mechanic": "isolation", "force": "static", "level": "beginner", "instructions": ["Hold a straight body on forearms and toes."], "tracking_type": "hold", "bw_factor": null, "eccentric_heavy": false, "straight_arm": false, "muscles": [{"muscle_id": "chest", "role": "secondary"}], "media": [], "aliases": [], "ref_version": 0, "created_at": "2026-09-30T00:00:00.000Z", "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": null, "server_seq": 0},
    {"id": "dumbbell-bench-press", "user_id": null, "name": "Dumbbell Bench Press", "source": "free-exercise-db", "category": "strength", "equipment": ["dumbbell"], "mechanic": "compound", "force": "push", "level": "beginner", "instructions": ["Press the dumbbells up from the chest."], "tracking_type": "weight_reps", "bw_factor": null, "eccentric_heavy": false, "straight_arm": false, "muscles": [{"muscle_id": "chest", "role": "primary"}, {"muscle_id": "triceps", "role": "secondary"}], "media": [], "aliases": ["bench press (dumbbell)"], "ref_version": 0, "created_at": "2026-09-30T00:00:00.000Z", "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": null, "server_seq": 0}
  ]
}
```

- [ ] **Step 5: Write the failing tests**

Create `ios/EddyTests/AppConfigTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

struct AppConfigTests {
    @Test func debugBuildPointsAtLocalBackend() {
        #expect(AppConfig.apiBaseURL().absoluteString == "http://localhost:8787")
    }

    @Test func liveActivitiesAreDeclared() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true)
    }
}
```

Create `ios/EddyUITests/LiveWorkoutUITests.swift`:

```swift
import XCTest

/// Smoke test: the app launches. Task 27 replaces this with the live-workout happy path.
@MainActor
final class LiveWorkoutUITests: XCTestCase {
    func testAppLaunches() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Eddy"].waitForExistence(timeout: 10))
    }
}
```

- [ ] **Step 6: Run the tests to verify they fail**

Run: `ios/scripts/test.sh EddyTests/AppConfigTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'AppConfig' in scope` (the code under test does not exist yet).

- [ ] **Step 7: Implement AppConfig**

Create `ios/Eddy/App/AppConfig.swift`:

```swift
import Foundation

/// Build-time configuration read from Info.plist (populated from Config/Base.xcconfig).
enum AppConfig {
    static func apiBaseURL(bundle: Bundle = .main) -> URL {
        guard let raw = bundle.object(forInfoDictionaryKey: "EddyAPIBaseURL") as? String,
              let url = URL(string: raw), url.scheme != nil else {
            return URL(string: "https://api.eddy.au")!
        }
        return url
    }

    /// Launch argument that makes the app use an in-memory store, skip auth and seed fixtures.
    static let uiTestingArgument = "-eddy-ui-testing"

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains(uiTestingArgument) }
}
```

- [ ] **Step 8: Run every test (unit + UI smoke)**

Run: `ios/scripts/test.sh`
Expected: `** TEST SUCCEEDED **`, `✔ Test run with 2 tests in 1 suite passed`, and `Test Case '-[EddyUITests.LiveWorkoutUITests testAppLaunches]' passed`.

- [ ] **Step 9: Commit**

```bash
git add ios/project.yml ios/.gitignore ios/Config/Base.xcconfig ios/scripts/test.sh ios/Eddy ios/Shared ios/EddyWidgets ios/EddyTests ios/EddyUITests
git commit -m "feat(ios): XcodeGen project with app, Live Activity widget and test targets"
```

---

### Task 2: UUIDv7, ISO-8601 timestamps, unit formatting

**Files:**
- Create: `ios/Eddy/Core/Util/UUIDv7.swift`, `ios/Eddy/Core/Util/ISO8601.swift`, `ios/Eddy/Core/Units/UnitFormatter.swift`
- Test: `ios/EddyTests/UtilTests.swift`, `ios/EddyTests/UnitFormatterTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `enum UUIDv7 { static func make(at: Date = .now) -> UUID; static func string(at: Date = .now) -> String }`; `extension UUID { var wireString: String }` (lowercase).
  - `enum ISO8601 { static func string(from: Date) -> String; static func date(from: String) -> Date?; static func localDate(_: Date, timeZone: TimeZone) -> String }`.
  - `enum UnitSystem: String { case metric, imperial }`; `struct UnitFormatter { var system; var weightUnit: String; func displayWeight(_ kg: Double) -> Double; func kg(fromInput: Double) -> Double; func format(kg: Double) -> String; func inputString(kg: Double?) -> String; static func trim(_: Double, maxFractionDigits: Int = 1) -> String; static func duration(_ seconds: Double) -> String; func distance(meters: Double) -> String }`.

- [ ] **Step 1: Write the failing tests**

Create `ios/EddyTests/UtilTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

struct UUIDv7Tests {
    @Test func versionAndVariantBits() {
        let s = UUIDv7.string()
        let chars = Array(s)
        #expect(chars[14] == "7")                       // version nibble
        #expect("89ab".contains(chars[19]))             // RFC 4122 variant
        #expect(s == s.lowercased())
        #expect(s.count == 36)
    }

    @Test func encodesTimestampMillis() {
        let date = Date(timeIntervalSince1970: 1_790_000_000.123)
        let hex = UUIDv7.string(at: date).replacingOccurrences(of: "-", with: "").prefix(12)
        #expect(UInt64(hex, radix: 16) == 1_790_000_000_123)
    }

    @Test func sortsByCreationTime() {
        let a = UUIDv7.string(at: Date(timeIntervalSince1970: 1_000))
        let b = UUIDv7.string(at: Date(timeIntervalSince1970: 1_001))
        #expect(a < b)
    }

    @Test func uniqueWithinSameMillisecond() {
        let now = Date.now
        let ids = Set((0..<1000).map { _ in UUIDv7.string(at: now) })
        #expect(ids.count == 1000)
    }
}

struct ISO8601Tests {
    @Test func formatsUTCWithMillis() {
        let d = Date(timeIntervalSince1970: 1_790_000_000.123)
        #expect(ISO8601.string(from: d) == "2026-09-21T14:13:20.123Z")
    }

    @Test func parsesWithAndWithoutMillis() throws {
        let withMillis = try #require(ISO8601.date(from: "2026-09-30T21:04:05.123Z"))
        #expect(abs(withMillis.timeIntervalSince1970 - 1_790_802_245.123) < 0.0005)
        #expect(ISO8601.date(from: "2026-09-30T21:04:05Z")?.timeIntervalSince1970 == 1_790_802_245)
        #expect(ISO8601.date(from: "not a date") == nil)
    }

    @Test func roundTripsEveryMillisecond() throws {
        for ms in stride(from: 0, to: 1000, by: 7) {
            let text = String(format: "2026-09-30T21:04:05.%03dZ", ms)
            let date = try #require(ISO8601.date(from: text))
            #expect(ISO8601.string(from: date) == text)
        }
    }

    @Test func localDateUsesTimeZone() {
        let d = ISO8601.date(from: "2026-09-30T20:00:00.000Z")!
        #expect(ISO8601.localDate(d, timeZone: TimeZone(identifier: "Australia/Sydney")!) == "2026-10-01")
        #expect(ISO8601.localDate(d, timeZone: .gmt) == "2026-09-30")
    }
}
```

Create `ios/EddyTests/UnitFormatterTests.swift`:

```swift
import Testing
@testable import Eddy

struct UnitFormatterTests {
    let metric = UnitFormatter(system: .metric)
    let imperial = UnitFormatter(system: .imperial)

    @Test func metricIsIdentity() {
        #expect(metric.displayWeight(62.5) == 62.5)
        #expect(metric.kg(fromInput: 62.5) == 62.5)
        #expect(metric.format(kg: 62.5) == "62.5 kg")
        #expect(metric.format(kg: 60) == "60 kg")
    }

    @Test func imperialConvertsBothWays() {
        #expect(imperial.format(kg: 100) == "220.5 lb")
        #expect(imperial.kg(fromInput: 225) == 102.058)
        #expect(imperial.inputString(kg: 45.359237) == "100")
    }

    @Test func roundTripThroughInputIsStable() {
        for lb in stride(from: 5.0, through: 500.0, by: 2.5) {
            let kg = imperial.kg(fromInput: lb)
            #expect(abs(imperial.displayWeight(kg) - lb) < 0.01)
        }
    }

    @Test func emptyInputString() {
        #expect(metric.inputString(kg: nil) == "")
    }

    @Test func durations() {
        #expect(UnitFormatter.duration(45) == "45s")
        #expect(UnitFormatter.duration(90) == "1:30")
        #expect(UnitFormatter.duration(3_725) == "62:05")
    }

    @Test func distances() {
        #expect(metric.distance(meters: 5200) == "5.20 km")
        #expect(imperial.distance(meters: 5200) == "3.23 mi")
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `ios/scripts/test.sh EddyTests/UUIDv7Tests EddyTests/ISO8601Tests EddyTests/UnitFormatterTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'UUIDv7' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Util/UUIDv7.swift`:

```swift
import Foundation

/// RFC 9562 UUID version 7: 48-bit Unix epoch milliseconds, then random bits.
/// IDs sort by creation time, which keeps SQLite primary-key inserts cheap.
enum UUIDv7 {
    static func make(at date: Date = .now) -> UUID {
        let millis = UInt64(max(0, date.timeIntervalSince1970 * 1000))
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<6 {
            bytes[i] = UInt8((millis >> (8 * (5 - i))) & 0xFF)
        }
        var rng = SystemRandomNumberGenerator()
        for i in 6..<16 {
            bytes[i] = UInt8.random(in: 0...255, using: &rng)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x70   // version 7
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 4122 variant
        let t = (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                 bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])
        return UUID(uuid: t)
    }

    /// Lowercase string form, as used on the wire.
    static func string(at date: Date = .now) -> String {
        make(at: date).wireString
    }
}

extension UUID {
    /// Lowercase form used in every REST body and sync row.
    var wireString: String { uuidString.lowercased() }
}
```

Create `ios/Eddy/Core/Util/ISO8601.swift`. `string(from:)` rounds to the nearest millisecond itself, because `Date.ISO8601FormatStyle` truncates and would print a parsed `.123` as `.122` (Review Focus 1):

```swift
import Foundation

/// Wire timestamps: ISO-8601 UTC with milliseconds, e.g. 2026-09-30T21:04:05.123Z.
enum ISO8601 {
    private static let withMillis = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)
    private static let withoutMillis = Date.ISO8601FormatStyle(includingFractionalSeconds: false, timeZone: .gmt)

    /// Rounds to the nearest millisecond. (Date.ISO8601FormatStyle truncates, so a parsed
    /// ".123" can print as ".122" because of binary floating point; that would break
    /// last-writer-wins comparisons after a round trip.)
    static func string(from date: Date) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded())
        var (seconds, millis) = ms.quotientAndRemainder(dividingBy: 1000)
        if millis < 0 { seconds -= 1; millis += 1000 }
        let whole = Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(withoutMillis)   // "…:20Z"
        return String(whole.dropLast()) + String(format: ".%03dZ", Int(millis))
    }

    /// Accepts timestamps with or without fractional seconds.
    static func date(from string: String) -> Date? {
        if let d = try? withMillis.parse(string) { return d }
        return try? withoutMillis.parse(string)
    }

    /// Local calendar date `YYYY-MM-DD` in the given time zone.
    static func localDate(_ date: Date, timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
```

Create `ios/Eddy/Core/Units/UnitFormatter.swift`:

```swift
import Foundation

enum UnitSystem: String, Codable, CaseIterable, Sendable {
    case metric, imperial
}

/// Converts kg ↔ lb for display and input only. Stored values are always kg.
struct UnitFormatter: Sendable, Equatable {
    static let kgPerLb = 0.45359237

    var system: UnitSystem

    var weightUnit: String { system == .metric ? "kg" : "lb" }

    /// kg → the number shown to the user.
    func displayWeight(_ kg: Double) -> Double {
        system == .metric ? kg : kg / Self.kgPerLb
    }

    /// The number the user typed → kg for storage. Rounded to 0.001 kg to avoid float noise.
    func kg(fromInput value: Double) -> Double {
        let kg = system == .metric ? value : value * Self.kgPerLb
        return (kg * 1000).rounded() / 1000
    }

    /// "62.5 kg", "137.8 lb". Trailing zeros are dropped.
    func format(kg: Double) -> String {
        "\(Self.trim(displayWeight(kg))) \(weightUnit)"
    }

    /// Number only, for text fields: "62.5".
    func inputString(kg: Double?) -> String {
        guard let kg else { return "" }
        return Self.trim(displayWeight(kg))
    }

    static func trim(_ v: Double, maxFractionDigits: Int = 1) -> String {
        v.formatted(.number.precision(.fractionLength(0...maxFractionDigits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    /// "1:30" for 90 seconds, "45s" under a minute.
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s < 60 ? "\(s)s" : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "5.20 km" or "3.23 mi".
    func distance(meters: Double) -> String {
        system == .metric
            ? String(format: "%.2f km", meters / 1000)
            : String(format: "%.2f mi", meters / 1609.344)
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `ios/scripts/test.sh EddyTests/UUIDv7Tests EddyTests/ISO8601Tests EddyTests/UnitFormatterTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 14 tests in 3 suites passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Util ios/Eddy/Core/Units ios/EddyTests/UtilTests.swift ios/EddyTests/UnitFormatterTests.swift
git commit -m "feat(ios): UUIDv7, millisecond ISO-8601 and kg/lb formatting"
```

---

### Task 3: Shared value types and JSONValue rows

**Files:**
- Create: `ios/Eddy/Core/Models/ModelTypes.swift`, `ios/Eddy/Core/Sync/JSONValue.swift`
- Test: `ios/EddyTests/TestSupport.swift`, `ios/EddyTests/JSONValueTests.swift`

**Interfaces:**
- Consumes: `ISO8601`, `UUID.wireString` (Task 2).
- Produces:
  - `enum SetType: String { warmup, normal, drop, failure, negative; var shortLabel; var title }`, `enum TrackingType: String` (7 cases with raw values `weight_reps` … `distance_duration`; `isPerSide`, `usesReps`, `usesHold`, `title`), `enum ExerciseCategory: String`, `enum SetSide: String { left, right }`, `enum MuscleRole: String { primary, secondary }`.
  - `struct ExerciseMuscle { muscleId; role }` (keys `muscle_id`, `role`), `struct MediaItem { kind; url; credit?; license? }`, `struct PlateSpec { kg: Double; count: Int }`, `struct BandSpec { color: String; kg: Double }`.
  - `enum EquipmentCatalog { static let all: [String]; static let bodyweightFilter = "bodyweight"; static func title(_:) -> String; static func describe(_ equipment: [String]) -> String }`.
  - `enum JSONValue: Codable, Sendable, Hashable { null, bool, number(Double), string, array, object }` with `stringValue`, `doubleValue`, `intValue`, `boolValue` (accepts 0/1), `arrayValue`, `objectValue`, `isNull`, builders `JSONValue.from(String?/Double?/Int?/Bool/Date?/UUID?)`, `static func encode<T: Encodable>(_:) throws -> JSONValue`, `func decode<T: Decodable>(_:) throws -> T`.
  - `typealias Row = [String: JSONValue]`; `enum RowError: Error { missing(String), invalid(String) }`; on `Row`: `string(_:)`, `double(_:)`, `int(_:)`, `bool(_:)`, `date(_:)`, `uuid(_:)`, `requireString/requireUUID/requireDate(_:) throws`, `json<T: Decodable>(_ key:, as:) -> T?` (accepts a JSON value or a JSON-encoded string).
  - Test helpers (`EddyTests/TestSupport.swift`): `let t0: Date` (2026-09-30T10:00:00.000Z), `func iso(_: Date) -> String`, `func makeDefaults() -> UserDefaults`, `final class Locked<Value: Sendable>: Sendable { var value; func mutate(_:) }`.

- [ ] **Step 1: Write the test helpers and the failing test**

Create `ios/EddyTests/TestSupport.swift`:

```swift
import Foundation
import Synchronization
@testable import Eddy

/// Fixed reference instant used across tests.
let t0 = ISO8601.date(from: "2026-09-30T10:00:00.000Z")!

func iso(_ d: Date) -> String { ISO8601.string(from: d) }

/// A throwaway UserDefaults suite.
func makeDefaults() -> UserDefaults {
    let name = "eddy.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

/// A thread-safe box for values shared with @Sendable test closures.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>
    init(_ value: Value) { mutex = Mutex(value) }
    var value: Value { mutex.withLock { $0 } }
    func mutate(_ body: (inout Value) -> Void) { mutex.withLock { body(&$0) } }
}
```

Create `ios/EddyTests/JSONValueTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

struct JSONValueTests {
    @Test func roundTripsEveryKind() throws {
        let text = #"{"a":null,"b":true,"c":3,"d":2.5,"e":"x","f":[1,"y"],"g":{"h":false}}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value.objectValue?["a"] == .null)
        #expect(value.objectValue?["b"] == .bool(true))
        #expect(value.objectValue?["c"] == .number(3))
        #expect(value.objectValue?["d"] == .number(2.5))
        #expect(value.objectValue?["f"] == .array([.number(1), .string("y")]))
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(again == value)
    }

    @Test func integersEncodeWithoutFraction() throws {
        let data = try JSONEncoder().encode(JSONValue.number(120))
        #expect(String(data: data, encoding: .utf8) == "120")
    }

    @Test func boolIsNotDecodedAsNumber() throws {
        let v = try JSONDecoder().decode(JSONValue.self, from: Data("true".utf8))
        #expect(v == .bool(true))
        #expect(v.intValue == nil)
    }

    @Test func rowAccessors() {
        let row: Row = [
            "name": .string("Bench"), "sort": .number(2), "flag": .number(1),
            "at": .string("2026-09-30T10:00:00.000Z"), "id": .string("0192a000-0000-7000-8000-000000000001"),
        ]
        #expect(row.string("name") == "Bench")
        #expect(row.int("sort") == 2)
        #expect(row.bool("flag") == true)                 // 0/1 tolerated
        #expect(row.date("at") == t0)
        #expect(row.uuid("id")?.wireString == "0192a000-0000-7000-8000-000000000001")
        #expect(row.string("missing") == nil)
        #expect(throws: RowError.missing("missing")) { try row.requireString("missing") }
    }

    @Test func jsonColumnAcceptsValueOrEncodedString() {
        let asValue: Row = ["m": .array([.object(["muscle_id": .string("chest"), "role": .string("primary")])])]
        let asString: Row = ["m": .string(#"[{"muscle_id":"chest","role":"primary"}]"#)]
        let expected = [ExerciseMuscle(muscleId: "chest", role: .primary)]
        #expect(asValue.json("m", as: [ExerciseMuscle].self) == expected)
        #expect(asString.json("m", as: [ExerciseMuscle].self) == expected)
        #expect(Row().json("m", as: [ExerciseMuscle].self) == nil)
    }

    @Test func encodesCodableIntoTree() throws {
        let v = try JSONValue.encode(PlateSpec(kg: 20, count: 2))
        #expect(v == .object(["kg": .number(20), "count": .number(2)]))
        #expect(try v.decode(PlateSpec.self) == PlateSpec(kg: 20, count: 2))
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/JSONValueTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'JSONValue' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Models/ModelTypes.swift`:

```swift
import Foundation

/// sets.type and TemplateSet.type.
enum SetType: String, Codable, CaseIterable, Sendable {
    case warmup, normal, drop, failure, negative

    var shortLabel: String {
        switch self {
        case .warmup: "W"
        case .normal: ""
        case .drop: "D"
        case .failure: "F"
        case .negative: "N"
        }
    }
    var title: String { rawValue.capitalized }
}

/// exercises.tracking_type. Decides which inputs a set row shows.
enum TrackingType: String, Codable, CaseIterable, Sendable {
    case weightReps = "weight_reps"
    case bodyweightReps = "bodyweight_reps"
    case hold
    case repsPerSide = "reps_per_side"
    case holdPerSide = "hold_per_side"
    case duration
    case distanceDuration = "distance_duration"

    var title: String {
        switch self {
        case .weightReps: "Weight × reps"
        case .bodyweightReps: "Bodyweight reps (+added / −assist)"
        case .hold: "Hold (seconds)"
        case .repsPerSide: "Reps per side"
        case .holdPerSide: "Hold per side"
        case .duration: "Duration"
        case .distanceDuration: "Distance + duration"
        }
    }
    var isPerSide: Bool { self == .repsPerSide || self == .holdPerSide }
    var usesReps: Bool { [.weightReps, .bodyweightReps, .repsPerSide].contains(self) }
    var usesHold: Bool { self == .hold || self == .holdPerSide }
}

enum ExerciseCategory: String, Codable, CaseIterable, Sendable {
    case strength, calisthenics, stretch, mobility, cardio
    var title: String { rawValue.capitalized }
}

enum SetSide: String, Codable, CaseIterable, Sendable {
    case left, right
}

enum MuscleRole: String, Codable, CaseIterable, Sendable {
    case primary, secondary
}

/// One element of exercises.muscles.
struct ExerciseMuscle: Codable, Hashable, Sendable {
    var muscleId: String
    var role: MuscleRole
    enum CodingKeys: String, CodingKey { case muscleId = "muscle_id", role }
}

/// One element of exercises.media.
struct MediaItem: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case image, gif, video }
    var kind: Kind
    var url: String
    var credit: String?
    var license: String?
}

/// One element of user_settings.plates (per side).
struct PlateSpec: Codable, Hashable, Sendable {
    var kg: Double
    var count: Int
}

/// One element of user_settings.bands.
struct BandSpec: Codable, Hashable, Sendable {
    var color: String
    var kg: Double
}

/// Equipment vocabulary shared by exercises.equipment and equipment_profiles.equipment
/// (M1a contract addition 3). Both columns are JSON arrays; `[]` means bodyweight only.
enum EquipmentCatalog {
    static let all: [String] = [
        "barbell", "ez_bar", "dumbbell", "kettlebell", "cable", "machine", "bands", "medicine_ball",
        "exercise_ball", "foam_roller", "bench", "pull_up_bar", "dip_bars", "rings", "other",
    ]

    /// Filter value meaning "needs no equipment" (matches `equipment == []`).
    static let bodyweightFilter = "bodyweight"

    /// "pull_up_bar" → "Pull-up bar", "ez_bar" → "EZ bar".
    static func title(_ id: String) -> String {
        switch id {
        case bodyweightFilter: return "Bodyweight"
        case "ez_bar": return "EZ bar"
        case "pull_up_bar": return "Pull-up bar"
        default:
            let words = id.replacingOccurrences(of: "_", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }

    /// "Barbell, Bench" or "Bodyweight".
    static func describe(_ equipment: [String]) -> String {
        equipment.isEmpty ? "Bodyweight" : equipment.map(title).joined(separator: ", ")
    }
}
```

Create `ios/Eddy/Core/Sync/JSONValue.swift`. Decoding tries `Bool` before `Double` (JSONDecoder never reads a number as a Bool), and integral numbers encode without a fraction (`120`, not `120.0`):

```swift
import Foundation

/// A JSON value. Sync rows are `[String: JSONValue]` so the engine stays table-agnostic.
enum JSONValue: Sendable, Equatable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

extension JSONValue: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: JSONValue].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n.rounded() == n, abs(n) < 9_007_199_254_740_992 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

// MARK: - Typed accessors

extension JSONValue {
    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var doubleValue: Double? { if case .number(let n) = self { n } else { nil } }
    var intValue: Int? { if case .number(let n) = self { Int(exactly: n.rounded()) } else { nil } }
    var boolValue: Bool? {
        switch self {
        case .bool(let b): b
        case .number(let n): n != 0   // tolerate 0/1 from D1
        default: nil
        }
    }
    var arrayValue: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var objectValue: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
    var isNull: Bool { self == .null }

    // Builders used by toRow().
    static func from(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
    static func from(_ d: Double?) -> JSONValue { d.map(JSONValue.number) ?? .null }
    static func from(_ i: Int?) -> JSONValue { i.map { .number(Double($0)) } ?? .null }
    static func from(_ b: Bool) -> JSONValue { .bool(b) }
    static func from(_ date: Date?) -> JSONValue { date.map { .string(ISO8601.string(from: $0)) } ?? .null }
    static func from(_ uuid: UUID?) -> JSONValue { uuid.map { .string($0.wireString) } ?? .null }

    /// Encodes any Codable value (e.g. a TemplateDoc) into a JSONValue tree.
    static func encode<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Decodes this JSONValue tree into a Codable type.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// A sync row: snake_case column name → value.
typealias Row = [String: JSONValue]

enum RowError: Error, Equatable {
    case missing(String)
    case invalid(String)
}

extension Dictionary where Key == String, Value == JSONValue {
    func string(_ key: String) -> String? { self[key]?.stringValue }
    func double(_ key: String) -> Double? { self[key]?.doubleValue }
    func int(_ key: String) -> Int? { self[key]?.intValue }
    func bool(_ key: String) -> Bool? { self[key]?.boolValue }
    func date(_ key: String) -> Date? { self[key]?.stringValue.flatMap(ISO8601.date(from:)) }
    func uuid(_ key: String) -> UUID? { self[key]?.stringValue.flatMap(UUID.init(uuidString:)) }

    func requireString(_ key: String) throws -> String {
        guard let v = string(key) else { throw RowError.missing(key) }
        return v
    }
    func requireUUID(_ key: String) throws -> UUID {
        guard let v = uuid(key) else { throw RowError.missing(key) }
        return v
    }
    func requireDate(_ key: String) throws -> Date {
        guard let v = date(key) else { throw RowError.missing(key) }
        return v
    }
    /// Decodes a JSON column. Accepts a real JSON value, or a JSON string (as stored in D1 TEXT).
    func json<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let v = self[key], !v.isNull else { return nil }
        if case .string(let s) = v, let data = s.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(T.self, from: data) {
            return decoded
        }
        return try? v.decode(T.self)
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/JSONValueTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 6 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Models/ModelTypes.swift ios/Eddy/Core/Sync/JSONValue.swift ios/EddyTests/TestSupport.swift ios/EddyTests/JSONValueTests.swift
git commit -m "feat(ios): JSONValue sync rows and shared model value types"
```

---

### Task 4: TemplateDoc Codable mirror

**Files:**
- Create: `ios/Eddy/Core/Template/TemplateDoc.swift`
- Test: `ios/EddyTests/TemplateDocTests.swift`

**Interfaces:**
- Consumes: `SetType` (Task 3).
- Produces: `struct TemplateDoc: Codable, Hashable, Sendable { var v = 1; var guided: Bool?; var blocks: [TemplateBlock]; init(guided:blocks:); static var empty; var allItems: [TemplateItem]; func validate() throws }` with `TemplateDoc.ValidationError { unsupportedVersion(Int), noBlocks, itemWithoutSets(exerciseId:), rirOutOfRange(Int) }`; `struct TemplateBlock { enum Kind: String { warmup, main, cooldown }; var kind; var items }`; `struct TemplateItem: Identifiable { var id (local only, not encoded); exerciseId; superset?; restS?; notes?; sets }`; `struct TemplateSet { type; repsMin?; repsMax?; weightKg?; addedKg?; assistKg?; holdS?; durationS?; distanceM?; rirTarget? }`. Snake_case `CodingKeys` exactly as contracts §8. Optional keys are omitted, never `null` (zod `.optional()` rejects `null`).

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/TemplateDocTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

struct TemplateDocTests {
    static let wire = #"""
    {"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"barbell-bench-press-medium-grip","superset":"A","rest_s":120,
    "sets":[{"type":"warmup","reps_min":10,"reps_max":10,"weight_kg":40},{"type":"normal","reps_min":6,"reps_max":10,"rir_target":2}]},
    {"exercise_id":"pullups","superset":"A","sets":[{"type":"normal","reps_min":5,"reps_max":8,"added_kg":10,"assist_kg":null}]}]}]}
    """#

    @Test func decodesSnakeCaseWireFormat() throws {
        let doc = try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8))
        #expect(doc.v == 1)
        #expect(doc.blocks[0].kind == .main)
        let bench = doc.blocks[0].items[0]
        #expect(bench.exerciseId == "barbell-bench-press-medium-grip")
        #expect(bench.superset == "A")
        #expect(bench.restS == 120)
        #expect(bench.sets[0].type == .warmup)
        #expect(bench.sets[0].weightKg == 40)
        #expect(bench.sets[1].rirTarget == 2)
        #expect(doc.blocks[0].items[1].sets[0].addedKg == 10)
    }

    @Test func encodingOmitsNilKeys() throws {
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "plank", sets: [TemplateSet(type: .normal, holdS: 30)]),
        ])])
        let text = String(data: try JSONEncoder().encode(doc), encoding: .utf8)!
        #expect(text.contains(#""hold_s":30"#))
        #expect(text.contains(#""exercise_id":"plank""#))
        #expect(!text.contains("null"))              // zod .optional() rejects null
        #expect(!text.contains("guided"))
        #expect(!text.contains(#""id""#))            // SwiftUI identity is local only
    }

    @Test func roundTrips() throws {
        let doc = try JSONDecoder().decode(TemplateDoc.self, from: Data(Self.wire.utf8))
        let again = try JSONDecoder().decode(TemplateDoc.self, from: JSONEncoder().encode(doc))
        #expect(again == doc)
    }

    @Test func validationMirrorsZod() {
        #expect(throws: TemplateDoc.ValidationError.noBlocks) { try TemplateDoc(blocks: []).validate() }
        let noSets = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [TemplateItem(exerciseId: "x", sets: [])])])
        #expect(throws: TemplateDoc.ValidationError.itemWithoutSets(exerciseId: "x")) { try noSets.validate() }
        let badRir = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "x", sets: [TemplateSet(rirTarget: 6)]),
        ])])
        #expect(throws: TemplateDoc.ValidationError.rirOutOfRange(6)) { try badRir.validate() }
        #expect(throws: Never.self) { try TemplateDoc.empty.validate() }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/TemplateDocTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'TemplateDoc' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Template/TemplateDoc.swift`:

```swift
import Foundation

/// Swift mirror of the TemplateDoc zod schema (contracts §8). Stored in routines.doc and planned_workouts.doc.
struct TemplateDoc: Codable, Equatable, Hashable, Sendable {
    var v: Int = 1
    var guided: Bool?
    var blocks: [TemplateBlock]

    init(guided: Bool? = nil, blocks: [TemplateBlock]) {
        self.v = 1
        self.guided = guided
        self.blocks = blocks
    }

    /// A doc with a single empty main block. Not valid for the server until an item is added.
    static var empty: TemplateDoc { TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [])]) }

    /// Every item across blocks, in display order.
    var allItems: [TemplateItem] { blocks.flatMap(\.items) }

    enum ValidationError: Error, Equatable {
        case unsupportedVersion(Int)
        case noBlocks
        case itemWithoutSets(exerciseId: String)
        case rirOutOfRange(Int)
    }

    /// Mirrors the zod constraints so the app never writes a doc the server would reject.
    func validate() throws {
        guard v == 1 else { throw ValidationError.unsupportedVersion(v) }
        guard !blocks.isEmpty else { throw ValidationError.noBlocks }
        for item in allItems {
            guard !item.sets.isEmpty else { throw ValidationError.itemWithoutSets(exerciseId: item.exerciseId) }
            for s in item.sets {
                if let r = s.rirTarget, !(0...5).contains(r) { throw ValidationError.rirOutOfRange(r) }
            }
        }
    }
}

struct TemplateBlock: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable { case warmup, main, cooldown }
    var kind: Kind
    var items: [TemplateItem]
}

struct TemplateItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Local-only identity for SwiftUI lists; not encoded.
    var id = UUID()
    var exerciseId: String
    var superset: String?
    var restS: Int?
    var notes: String?
    var sets: [TemplateSet]

    init(exerciseId: String, superset: String? = nil, restS: Int? = nil, notes: String? = nil, sets: [TemplateSet]) {
        self.exerciseId = exerciseId
        self.superset = superset
        self.restS = restS
        self.notes = notes
        self.sets = sets
    }

    enum CodingKeys: String, CodingKey {
        case exerciseId = "exercise_id", superset, restS = "rest_s", notes, sets
    }

    static func == (a: TemplateItem, b: TemplateItem) -> Bool {
        a.exerciseId == b.exerciseId && a.superset == b.superset && a.restS == b.restS
            && a.notes == b.notes && a.sets == b.sets
    }
    func hash(into h: inout Hasher) {
        h.combine(exerciseId); h.combine(superset); h.combine(restS); h.combine(notes); h.combine(sets)
    }
}

struct TemplateSet: Codable, Equatable, Hashable, Sendable {
    var type: SetType
    var repsMin: Int?
    var repsMax: Int?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var holdS: Double?
    var durationS: Double?
    var distanceM: Double?
    var rirTarget: Int?

    init(type: SetType = .normal, repsMin: Int? = nil, repsMax: Int? = nil, weightKg: Double? = nil,
         addedKg: Double? = nil, assistKg: Double? = nil, holdS: Double? = nil, durationS: Double? = nil,
         distanceM: Double? = nil, rirTarget: Int? = nil) {
        self.type = type; self.repsMin = repsMin; self.repsMax = repsMax; self.weightKg = weightKg
        self.addedKg = addedKg; self.assistKg = assistKg; self.holdS = holdS; self.durationS = durationS
        self.distanceM = distanceM; self.rirTarget = rirTarget
    }

    enum CodingKeys: String, CodingKey {
        case type
        case repsMin = "reps_min", repsMax = "reps_max", weightKg = "weight_kg", addedKg = "added_kg"
        case assistKg = "assist_kg", holdS = "hold_s", durationS = "duration_s", distanceM = "distance_m"
        case rirTarget = "rir_target"
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/TemplateDocTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 4 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Template ios/EddyTests/TemplateDocTests.swift
git commit -m "feat(ios): TemplateDoc Codable mirror of the zod schema"
```

---

### Task 5: SyncRecord protocol, reference models, container factory

**Files:**
- Create: `ios/Eddy/Core/Sync/SyncRecord.swift`, `ios/Eddy/Core/Models/Muscle.swift`, `ios/Eddy/Core/Models/Exercise.swift`, `ios/Eddy/Core/Models/EddySchema.swift`
- Modify: `docs/superpowers/plans/00-contracts.md` (§10 `SyncRecord` block; deviation 1)
- Test: `ios/EddyTests/ModelTestSupport.swift`, `ios/EddyTests/ReferenceModelTests.swift`, `ios/EddyTests/EddySchemaTests.swift`

**Interfaces:**
- Consumes: `Row`, `JSONValue`, `RowError` (Task 3); `ISO8601`, `UUIDv7` (Task 2); `ExerciseMuscle`, `MediaItem`, `TrackingType`, `ExerciseCategory` (Task 3).
- Produces:
  - `protocol SyncRecord: PersistentModel { static var tableName: String { get }; var syncId: String { get }; var createdAt: Date { get set }; var updatedAt: Date { get set }; var deletedAt: Date? { get set }; var serverSeq: Int { get set }; var needsSync: Bool { get set }; func toRow() -> Row; static func apply(row: Row, in: ModelContext) throws; static func fetchDirty(in: ModelContext) throws -> [Self] }`.
  - Extension: `touch(at: Date = .now)`, `markDeleted(at: Date = .now)`, `isDeleted`, `syncColumns() -> Row` (`id`, `created_at`, `updated_at`, `deleted_at`), `applySyncColumns(_ row:)` (also sets `serverSeq`, clears `needsSync`), `static func shouldApply(incomingUpdatedAt:over:) -> Bool` (keeps a dirty local row whose `updatedAt` is newer).
  - `@Model final class Muscle { id: String; name; region; musclemapIds: [String]; tauH; capacityC; weeklyTargetMin; weeklyTargetMax; refVersion; static func upsert(rows: [Row], in:) throws }`.
  - `@Model final class Exercise: SyncRecord` (`tableName = "exercises"`, `syncId = id`) with every column (`equipment: [String]`, `instructions: [String]`, `muscles: [ExerciseMuscle]`, `media: [MediaItem]`, `aliases: [String]`, `userId: String?` — nil = reference row), computed `isCustom`, `tracking`, `categoryKind`, `primaryMuscleIds`, `secondaryMuscleIds`; `static func find(id: String, in:) throws -> Exercise?`; `func update(from row: Row)`; `static func upsertReference(rows: [Row], in:) throws`.
  - `enum EddySchema { static let models: [any PersistentModel.Type]; static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer; static func removeStoreFiles(at: URL) }`.
  - Test helper `@MainActor func makeContext() throws -> ModelContext` (fresh in-memory store, autosave off).

- [ ] **Step 1: Write the test helper and the failing tests**

Create `ios/EddyTests/ModelTestSupport.swift`:

```swift
import Foundation
import SwiftData
@testable import Eddy

/// A fresh in-memory store per test.
@MainActor
func makeContext() throws -> ModelContext {
    let container = try EddySchema.makeContainer(inMemory: true)
    let context = ModelContext(container)
    context.autosaveEnabled = false
    TestContainers.keep(container)   // a ModelContext does not keep its container alive
    return context
}

@MainActor
enum TestContainers {
    private static var containers: [ModelContainer] = []
    static func keep(_ c: ModelContainer) { containers.append(c) }
}
```

Create `ios/EddyTests/ReferenceModelTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ReferenceModelTests {
    static let benchRow: Row = [
        "id": .string("barbell-bench-press-medium-grip"), "user_id": .null, "name": .string("Bench Press"),
        "source": .string("free-exercise-db"), "category": .string("strength"), "equipment": .array([.string("barbell")]),
        "mechanic": .string("compound"), "force": .string("push"), "level": .string("beginner"),
        "instructions": .array([.string("Lie down."), .string("Press.")]), "tracking_type": .string("weight_reps"),
        "bw_factor": .null, "eccentric_heavy": .bool(false), "straight_arm": .bool(false),
        "muscles": .array([.object(["muscle_id": .string("chest"), "role": .string("primary")]),
                           .object(["muscle_id": .string("triceps"), "role": .string("secondary")])]),
        "media": .array([.object(["kind": .string("image"), "url": .string("https://example.com/0.jpg")])]),
        "aliases": .array([.string("bench press (barbell)")]), "ref_version": .number(3),
        "created_at": .string("2026-09-30T00:00:00.000Z"), "updated_at": .string("2026-09-30T00:00:00.000Z"),
        "deleted_at": .null,
    ]

    @Test func upsertsReferenceExercises() throws {
        let context = try makeContext()
        try Exercise.upsertReference(rows: [Self.benchRow], in: context)
        var renamed = Self.benchRow
        renamed["name"] = .string("Barbell Bench Press")
        try Exercise.upsertReference(rows: [renamed], in: context)
        try context.save()

        let all = try context.fetch(FetchDescriptor<Exercise>())
        #expect(all.count == 1)
        let e = try #require(all.first)
        #expect(e.name == "Barbell Bench Press")
        #expect(e.userId == nil)
        #expect(e.isCustom == false)
        #expect(e.tracking == .weightReps)
        #expect(e.primaryMuscleIds == ["chest"])
        #expect(e.secondaryMuscleIds == ["triceps"])
        #expect(e.instructions == ["Lie down.", "Press."])
        #expect(e.media.first?.kind == .image)
        #expect(e.equipment == ["barbell"])
        #expect(e.needsSync == false)
        #expect(e.refVersion == 3)
    }

    @Test func toleratesStringInstructionsAndEncodedJSONColumns() throws {
        let context = try makeContext()
        var row = Self.benchRow
        row["instructions"] = .string("Step one\nStep two")
        row["muscles"] = .string(#"[{"muscle_id":"chest","role":"primary"}]"#)
        row["equipment"] = .string("body only")                  // legacy free-exercise-db scalar
        try Exercise.upsertReference(rows: [row], in: context)
        let e = try #require(try Exercise.find(id: "barbell-bench-press-medium-grip", in: context))
        #expect(e.instructions == ["Step one", "Step two"])
        #expect(e.primaryMuscleIds == ["chest"])
        #expect(e.equipment == [])
    }

    @Test func customExerciseRowRoundTrips() throws {
        let context = try makeContext()
        let id = UUIDv7.string()
        let e = Exercise(id: id, userId: "0192a000-0000-7000-8000-00000000000a", name: "Ring Row",
                         category: .calisthenics, equipment: ["rings"], trackingType: .bodyweightReps, bwFactor: 0.6,
                         muscles: [ExerciseMuscle(muscleId: "lats", role: .primary)], createdAt: t0, updatedAt: t0)
        context.insert(e)
        let row = e.toRow()
        #expect(row["id"] == .string(id))
        #expect(row["tracking_type"] == .string("bodyweight_reps"))
        #expect(row["equipment"] == .array([.string("rings")]))
        #expect(row["muscles"] == .array([.object(["muscle_id": .string("lats"), "role": .string("primary")])]))
        #expect(row["eccentric_heavy"] == .bool(false))
        #expect(row["updated_at"] == .string("2026-09-30T10:00:00.000Z"))
        #expect(row["deleted_at"] == .null)

        let other = try makeContext()
        var pulled = row
        pulled["user_id"] = .string("0192a000-0000-7000-8000-00000000000a")
        pulled["server_seq"] = .number(42)
        try Exercise.apply(row: pulled, in: other)
        let copy = try #require(try Exercise.find(id: id, in: other))
        #expect(copy.name == "Ring Row")
        #expect(copy.bwFactor == 0.6)
        #expect(copy.serverSeq == 42)
        #expect(copy.needsSync == false)
        #expect(copy.isCustom)
    }

    @Test func upsertsMuscles() throws {
        let context = try makeContext()
        let row: Row = ["id": .string("chest"), "name": .string("Chest"), "region": .string("upper"),
                        "musclemap_ids": .array([.string("chest-left"), .string("chest-right")]),
                        "tau_h": .number(30), "capacity_c": .number(8), "weekly_target_min": .number(10),
                        "weekly_target_max": .number(20), "ref_version": .number(1)]
        try Muscle.upsert(rows: [row, row], in: context)
        let all = try context.fetch(FetchDescriptor<Muscle>())
        #expect(all.count == 1)
        #expect(all.first?.musclemapIds == ["chest-left", "chest-right"])
    }
}
```

Create `ios/EddyTests/EddySchemaTests.swift` (Review Focus 5):

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct EddySchemaTests {
    @Test func unreadableStoreIsReplacedInsteadOfCrashing() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "Eddy.store")
        try Data("not a sqlite database".utf8).write(to: url)
        let container = try EddySchema.makeContainer(url: url)
        let context = ModelContext(container)
        context.insert(Muscle(id: "chest", name: "Chest", region: "upper"))
        try context.save()
        #expect(try context.fetch(FetchDescriptor<Muscle>()).count == 1)
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `ios/scripts/test.sh EddyTests/ReferenceModelTests EddyTests/EddySchemaTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'EddySchema' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the protocol and the reference models**

Create `ios/Eddy/Core/Sync/SyncRecord.swift`:

```swift
import Foundation
import SwiftData

/// A SwiftData model mirrored to a synced D1 table (contracts §5, §10).
///
/// Deviation from contracts §10: the identity requirement is `syncId: String` (the lowercase wire id)
/// instead of `id: UUID`, because `Exercise` is synced (custom rows) but keeps `id: String`
/// so reference slugs and custom UUIDv7 ids share one table.
protocol SyncRecord: PersistentModel {
    static var tableName: String { get }
    var syncId: String { get }
    var createdAt: Date { get set }
    var updatedAt: Date { get set }
    var deletedAt: Date? { get set }
    var serverSeq: Int { get set }
    var needsSync: Bool { get set }
    /// Snake_case wire row including id and the created/updated/deleted columns.
    func toRow() -> Row
    /// Upsert by id, last-writer-wins on updated_at. Never re-marks the row dirty.
    static func apply(row: Row, in context: ModelContext) throws
    /// Rows with `needsSync == true`.
    static func fetchDirty(in context: ModelContext) throws -> [Self]
}

extension SyncRecord {
    /// Call after every local mutation.
    func touch(at date: Date = .now) {
        updatedAt = date
        needsSync = true
    }

    /// Soft delete: sets the tombstone and marks the row for sync.
    func markDeleted(at date: Date = .now) {
        deletedAt = date
        touch(at: date)
    }

    var isDeleted: Bool { deletedAt != nil }

    /// The standard sync columns every row carries on the wire (user_id and server_seq are server-owned).
    func syncColumns() -> Row {
        [
            "id": .string(syncId),
            "created_at": .from(createdAt),
            "updated_at": .from(updatedAt),
            "deleted_at": .from(deletedAt),
        ]
    }

    /// Copies the standard columns from a server row and marks the row clean.
    func applySyncColumns(_ row: Row) {
        if let c = row.date("created_at") { createdAt = c }
        if let u = row.date("updated_at") { updatedAt = u }
        deletedAt = row.date("deleted_at")
        serverSeq = row.int("server_seq") ?? serverSeq
        needsSync = false
    }

    /// Last-writer-wins: a local row with unsynced edits newer than the incoming row is kept.
    static func shouldApply(incomingUpdatedAt: Date, over existing: Self?) -> Bool {
        guard let existing else { return true }
        if existing.needsSync && existing.updatedAt > incomingUpdatedAt { return false }
        return true
    }
}
```

Create `ios/Eddy/Core/Models/Muscle.swift`:

```swift
import Foundation
import SwiftData

/// Reference table `muscles`. Read-only on the device; loaded by ReferenceLoader.
@Model
final class Muscle {
    @Attribute(.unique) var id: String
    var name: String
    var region: String
    var musclemapIds: [String]
    var tauH: Double
    var capacityC: Double
    var weeklyTargetMin: Double
    var weeklyTargetMax: Double
    var refVersion: Int

    init(id: String, name: String, region: String, musclemapIds: [String] = [], tauH: Double = 30,
         capacityC: Double = 8, weeklyTargetMin: Double = 10, weeklyTargetMax: Double = 20, refVersion: Int = 0) {
        self.id = id; self.name = name; self.region = region; self.musclemapIds = musclemapIds
        self.tauH = tauH; self.capacityC = capacityC; self.weeklyTargetMin = weeklyTargetMin
        self.weeklyTargetMax = weeklyTargetMax; self.refVersion = refVersion
    }

    /// Upserts reference rows in one pass (one fetch for all existing rows).
    static func upsert(rows: [Row], in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<Muscle>())
        var byId = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in rows {
            let id = try row.requireString("id")
            let m = byId[id] ?? {
                let m = Muscle(id: id, name: id, region: "upper")
                context.insert(m)
                byId[id] = m
                return m
            }()
            m.name = row.string("name") ?? id
            m.region = row.string("region") ?? "upper"
            m.musclemapIds = row.json("musclemap_ids", as: [String].self) ?? []
            m.tauH = row.double("tau_h") ?? 30
            m.capacityC = row.double("capacity_c") ?? 8
            m.weeklyTargetMin = row.double("weekly_target_min") ?? 10
            m.weeklyTargetMax = row.double("weekly_target_max") ?? 20
            m.refVersion = row.int("ref_version") ?? 0
        }
    }
}
```

Create `ios/Eddy/Core/Models/Exercise.swift`:

```swift
import Foundation
import SwiftData

/// Table `exercises`. `userId == nil` means a global reference row (read-only);
/// otherwise a custom exercise that syncs like any user row.
@Model
final class Exercise {
    @Attribute(.unique) var id: String
    var userId: String?
    var name: String
    var source: String
    var category: String
    /// Required equipment (JSON array). Empty means bodyweight.
    var equipment: [String]
    var mechanic: String?
    var force: String?
    var level: String?
    var instructions: [String]
    var trackingType: String
    var bwFactor: Double?
    var eccentricHeavy: Bool
    var straightArm: Bool
    var muscles: [ExerciseMuscle]
    var media: [MediaItem]
    var aliases: [String]
    var refVersion: Int?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: String, userId: String? = nil, name: String, source: String = "custom",
         category: ExerciseCategory = .strength, equipment: [String] = [],
         mechanic: String? = nil, force: String? = nil, level: String? = nil, instructions: [String] = [],
         trackingType: TrackingType = .weightReps, bwFactor: Double? = nil, eccentricHeavy: Bool = false,
         straightArm: Bool = false, muscles: [ExerciseMuscle] = [], media: [MediaItem] = [],
         aliases: [String] = [], refVersion: Int? = nil, createdAt: Date = .now, updatedAt: Date = .now,
         deletedAt: Date? = nil, serverSeq: Int = 0, needsSync: Bool = false) {
        self.id = id; self.userId = userId; self.name = name; self.source = source
        self.category = category.rawValue; self.equipment = equipment; self.mechanic = mechanic
        self.force = force; self.level = level; self.instructions = instructions
        self.trackingType = trackingType.rawValue; self.bwFactor = bwFactor
        self.eccentricHeavy = eccentricHeavy; self.straightArm = straightArm; self.muscles = muscles
        self.media = media; self.aliases = aliases; self.refVersion = refVersion
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = deletedAt
        self.serverSeq = serverSeq; self.needsSync = needsSync
    }

    var isCustom: Bool { userId != nil || source == "custom" }
    var tracking: TrackingType { TrackingType(rawValue: trackingType) ?? .weightReps }
    var categoryKind: ExerciseCategory { ExerciseCategory(rawValue: category) ?? .strength }
    var primaryMuscleIds: [String] { muscles.filter { $0.role == .primary }.map(\.muscleId) }
    var secondaryMuscleIds: [String] { muscles.filter { $0.role == .secondary }.map(\.muscleId) }

    static func find(id: String, in context: ModelContext) throws -> Exercise? {
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Copies every non-sync column from a wire row.
    /// Tolerant decoding: JSON columns may arrive as JSON values or JSON strings, and
    /// `instructions` may be a string or an array of strings.
    func update(from row: Row) {
        userId = row.string("user_id")
        name = row.string("name") ?? name
        source = row.string("source") ?? source
        category = row.string("category") ?? category
        if let list = row.json("equipment", as: [String].self) {
            equipment = list
        } else if let single = row.string("equipment") {
            equipment = single == "body only" ? [] : [single]
        }
        mechanic = row.string("mechanic")
        force = row.string("force")
        level = row.string("level")
        if let list = row.json("instructions", as: [String].self) {
            instructions = list
        } else if let text = row.string("instructions") {
            instructions = text.split(separator: "\n").map(String.init)
        }
        trackingType = row.string("tracking_type") ?? trackingType
        bwFactor = row.double("bw_factor")
        eccentricHeavy = row.bool("eccentric_heavy") ?? false
        straightArm = row.bool("straight_arm") ?? false
        muscles = row.json("muscles", as: [ExerciseMuscle].self) ?? []
        media = row.json("media", as: [MediaItem].self) ?? []
        aliases = row.json("aliases", as: [String].self) ?? []
        refVersion = row.int("ref_version")
    }

    /// Reference rows from /v1/reference or the bundled reference.json. Always overwrite; never dirty.
    static func upsertReference(rows: [Row], in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.userId == nil }))
        var byId = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for row in rows {
            let id = try row.requireString("id")
            let ex = byId[id] ?? {
                let ex = Exercise(id: id, name: id, source: "free-exercise-db")
                context.insert(ex)
                byId[id] = ex
                return ex
            }()
            ex.update(from: row)
            ex.userId = nil
            ex.applySyncColumns(row)
        }
    }
}

extension Exercise: SyncRecord {
    static let tableName = "exercises"
    var syncId: String { id }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["source"] = .string(source)
        row["category"] = .string(category)
        row["equipment"] = .array(equipment.map(JSONValue.string))
        row["mechanic"] = .from(mechanic)
        row["force"] = .from(force)
        row["level"] = .from(level)
        row["instructions"] = .array(instructions.map(JSONValue.string))
        row["tracking_type"] = .string(trackingType)
        row["bw_factor"] = .from(bwFactor)
        row["eccentric_heavy"] = .bool(eccentricHeavy)
        row["straight_arm"] = .bool(straightArm)
        row["muscles"] = (try? JSONValue.encode(muscles)) ?? .array([])
        row["media"] = (try? JSONValue.encode(media)) ?? .array([])
        row["aliases"] = .array(aliases.map(JSONValue.string))
        row["ref_version"] = .from(refVersion)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireString("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let ex = existing ?? {
            let ex = Exercise(id: id, name: id)
            context.insert(ex)
            return ex
        }()
        ex.update(from: row)
        ex.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [Exercise] {
        try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Create `ios/Eddy/Core/Models/EddySchema.swift`. Tasks 6–8 extend `models` as they add types:

```swift
import Foundation
import SwiftData

/// All SwiftData model types and the container factory.
enum EddySchema {
    static let models: [any PersistentModel.Type] = [
        Muscle.self, Exercise.self,
    ]

    /// Opens the store. If an on-disk store cannot be opened (for example a development build
    /// changed a property type and SwiftData cannot migrate it), the store files are deleted and
    /// a fresh store is created; the next sync re-downloads everything the server has.
    /// Versioned migrations (VersionedSchema) replace this once the app ships to TestFlight.
    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(models)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("Eddy", schema: schema, isStoredInMemoryOnly: true)
        } else if let url {
            config = ModelConfiguration("Eddy", schema: schema, url: url)
        } else {
            config = ModelConfiguration("Eddy", schema: schema)
        }
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch where !inMemory {
            removeStoreFiles(at: config.url)
            return try ModelContainer(for: schema, configurations: [config])
        }
    }

    static func removeStoreFiles(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? fm.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `ios/scripts/test.sh EddyTests/ReferenceModelTests EddyTests/EddySchemaTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 5 tests in 2 suites passed`.

- [ ] **Step 5: Record deviation 1 in the contracts**

In `docs/superpowers/plans/00-contracts.md` §10, replace the `SyncRecord` code block

```swift
protocol SyncRecord: PersistentModel {
  static var tableName: String { get }
  var id: UUID { get }
  var updatedAt: Date { get set }
  var deletedAt: Date? { get set }
  var serverSeq: Int { get set }
  var needsSync: Bool { get set }
  func toRow() -> [String: JSONValue]
  static func apply(row: [String: JSONValue], in context: ModelContext) throws   // upsert by id, last-writer-wins
}
```

with

```swift
protocol SyncRecord: PersistentModel {
  static var tableName: String { get }
  var syncId: String { get }            // lowercase wire id; UUID models return id.wireString, Exercise returns its String id
  var createdAt: Date { get set }
  var updatedAt: Date { get set }
  var deletedAt: Date? { get set }
  var serverSeq: Int { get set }
  var needsSync: Bool { get set }
  func toRow() -> [String: JSONValue]
  static func apply(row: [String: JSONValue], in context: ModelContext) throws   // upsert by id, last-writer-wins
  static func fetchDirty(in context: ModelContext) throws -> [Self]              // concrete #Predicate per model
}
```

and add this line directly under the block:

```markdown
- **Deviation (M1b):** the identity requirement is `syncId: String`, not `id: UUID`, because `Exercise` is synced (custom rows) yet keeps `id: String` so reference slugs and custom UUIDv7 ids share one model. `fetchDirty(in:)` exists because SwiftData cannot evaluate a `#Predicate` through a protocol requirement.
```

- [ ] **Step 6: Commit**

```bash
git add ios/Eddy/Core/Sync/SyncRecord.swift ios/Eddy/Core/Models/Muscle.swift ios/Eddy/Core/Models/Exercise.swift ios/Eddy/Core/Models/EddySchema.swift ios/EddyTests/ModelTestSupport.swift ios/EddyTests/ReferenceModelTests.swift ios/EddyTests/EddySchemaTests.swift docs/superpowers/plans/00-contracts.md
git commit -m "feat(ios): SyncRecord protocol, Muscle and Exercise models, store factory with recovery"
```

---

### Task 6: UserSettings and EquipmentProfile models

**Files:**
- Create: `ios/Eddy/Core/Models/UserSettings.swift`, `ios/Eddy/Core/Models/EquipmentProfile.swift`
- Modify: `ios/Eddy/Core/Models/EddySchema.swift` (add both types to `models`)
- Test: `ios/EddyTests/SettingsModelTests.swift`

**Interfaces:**
- Consumes: `SyncRecord` (Task 5); `UnitSystem`, `UnitFormatter` (Task 2); `PlateSpec`, `BandSpec` (Task 3).
- Produces:
  - `@Model final class UserSettings: SyncRecord` (`tableName = "user_settings"`, `id: UUID` == user id) with every column; `plates: [PlateSpec]`, `bands: [BandSpec]`, `preferences: Data` (JSON object); `static let defaultPlates`, `static let defaultBands`; `var unitSystem: UnitSystem`; `var formatter: UnitFormatter`; `static func find(id:in:)`; `static func current(userId: UUID, in:) throws -> UserSettings` (inserts clean defaults stamped at the Unix epoch if missing, so the server's row — created at first sign-in by M1a — always wins the first pull).
  - `@Model final class EquipmentProfile: SyncRecord` (`tableName = "equipment_profiles"`) with `name`, `equipment: [String]`, `defaultWeekdays: [Int]` (ISO 1 = Monday … 7 = Sunday), `sort`; `func allows(_ required: [String]) -> Bool` (bodyweight `[]` always fits); `static func find(id:in:)`.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/SettingsModelTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SettingsModelTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func currentCreatesCleanEpochDefaultsOnce() throws {
        let context = try makeContext()
        let s = try UserSettings.current(userId: userId, in: context)
        #expect(s.needsSync == false)
        #expect(s.updatedAt == Date(timeIntervalSince1970: 0))
        #expect(s.barKg == 20)
        #expect(s.defaultRestS == 120)
        #expect(s.plates.first == PlateSpec(kg: 25, count: 4))
        #expect(s.unitSystem == .metric)
        _ = try UserSettings.current(userId: userId, in: context)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).count == 1)
    }

    @Test func serverRowReplacesEpochDefaults() throws {
        let context = try makeContext()
        let s = try UserSettings.current(userId: userId, in: context)
        let row: Row = [
            "id": .string(userId.wireString), "units": .string("imperial"), "timezone": .string("Europe/London"),
            "training_status": .string("untrained"), "preferred_training_time": .string("18:00"),
            "protein_g_per_kg": .number(2), "bar_kg": .number(15),
            "plates": .array([.object(["kg": .number(10), "count": .number(4)])]),
            "bands": .array([.object(["color": .string("red"), "kg": .number(12)])]),
            "default_rest_s": .number(90), "preferences": .object(["days_per_week": .number(4)]),
            "created_at": .string(iso(t0)), "updated_at": .string(iso(t0)), "deleted_at": .null, "server_seq": .number(7),
        ]
        try UserSettings.apply(row: row, in: context)
        #expect(s.unitSystem == .imperial)
        #expect(s.barKg == 15)
        #expect(s.plates == [PlateSpec(kg: 10, count: 4)])
        #expect(s.bands == [BandSpec(color: "red", kg: 12)])
        #expect(s.defaultRestS == 90)
        #expect(s.toRow()["preferences"] == .object(["days_per_week": .number(4)]))
        #expect(s.serverSeq == 7)
    }

    @Test func settingsRowHasEveryColumn() throws {
        let context = try makeContext()
        let s = UserSettings(id: userId)
        context.insert(s)
        let keys = Set(s.toRow().keys)
        let expected: Set<String> = ["id", "created_at", "updated_at", "deleted_at", "units", "timezone", "sex",
                                     "birth_year", "training_status", "preferred_training_time", "hr_rest", "hr_max",
                                     "protein_g_per_kg", "bar_kg", "plates", "bands", "default_rest_s", "preferences"]
        #expect(keys == expected)
    }

    @Test func equipmentProfileRoundTrip() throws {
        let context = try makeContext()
        let p = EquipmentProfile(name: "Home", equipment: ["dumbbell", "pull_up_bar"], defaultWeekdays: [6, 7],
                                 createdAt: t0, updatedAt: t0)
        context.insert(p)
        let row = p.toRow()
        #expect(row["equipment"] == .array([.string("dumbbell"), .string("pull_up_bar")]))
        #expect(row["default_weekdays"] == .array([.number(6), .number(7)]))
        #expect(p.allows(["dumbbell"]))
        #expect(p.allows([]))                                   // bodyweight always fits
        #expect(!p.allows(["barbell"]))
        #expect(!p.allows(["dumbbell", "bench"]))

        let other = try makeContext()
        try EquipmentProfile.apply(row: row, in: other)
        let copy = try #require(try EquipmentProfile.find(id: p.id, in: other))
        #expect(copy.defaultWeekdays == [6, 7])
        #expect(copy.equipment == ["dumbbell", "pull_up_bar"])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/SettingsModelTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'UserSettings' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Models/UserSettings.swift`:

```swift
import Foundation
import SwiftData

/// Table `user_settings`. One row per user; `id == user_id`.
@Model
final class UserSettings {
    @Attribute(.unique) var id: UUID
    var units: String
    var timezone: String
    var sex: String?
    var birthYear: Int?
    var trainingStatus: String
    var preferredTrainingTime: String
    var hrRest: Double?
    var hrMax: Double?
    var proteinGPerKg: Double
    var barKg: Double
    var plates: [PlateSpec]
    var bands: [BandSpec]
    var defaultRestS: Int
    /// JSON object bytes (goals, days per week, free text for Claude).
    var preferences: Data
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    static let defaultPlates: [PlateSpec] = [
        PlateSpec(kg: 25, count: 4), PlateSpec(kg: 20, count: 2), PlateSpec(kg: 15, count: 2),
        PlateSpec(kg: 10, count: 2), PlateSpec(kg: 5, count: 2), PlateSpec(kg: 2.5, count: 2),
        PlateSpec(kg: 1.25, count: 2),
    ]
    /// Approximate assistance of Rogue Monster bands, editable in Settings.
    static let defaultBands: [BandSpec] = [
        BandSpec(color: "orange", kg: 5), BandSpec(color: "red", kg: 10), BandSpec(color: "black", kg: 16),
        BandSpec(color: "purple", kg: 23), BandSpec(color: "green", kg: 30), BandSpec(color: "blue", kg: 40),
    ]

    init(id: UUID, units: UnitSystem = .metric, timezone: String = "Australia/Sydney",
         trainingStatus: String = "trained", barKg: Double = 20,
         plates: [PlateSpec] = UserSettings.defaultPlates, bands: [BandSpec] = UserSettings.defaultBands,
         defaultRestS: Int = 120, createdAt: Date = .now, updatedAt: Date = .now, needsSync: Bool = false) {
        self.id = id; self.units = units.rawValue; self.timezone = timezone; self.sex = nil
        self.birthYear = nil; self.trainingStatus = trainingStatus; self.preferredTrainingTime = "07:00"
        self.hrRest = nil; self.hrMax = nil; self.proteinGPerKg = 1.6; self.barKg = barKg
        self.plates = plates; self.bands = bands; self.defaultRestS = defaultRestS
        self.preferences = Data("{}".utf8); self.createdAt = createdAt; self.updatedAt = updatedAt
        self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    var unitSystem: UnitSystem { UnitSystem(rawValue: units) ?? .metric }
    var formatter: UnitFormatter { UnitFormatter(system: unitSystem) }

    static func find(id: UUID, in context: ModelContext) throws -> UserSettings? {
        var d = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// The user's settings row. If none exists yet, inserts defaults stamped at the epoch and
    /// not dirty, so any row the server already holds wins on the first pull and defaults are
    /// only pushed once the user edits something.
    static func current(userId: UUID, in context: ModelContext) throws -> UserSettings {
        if let s = try find(id: userId, in: context) { return s }
        let epoch = Date(timeIntervalSince1970: 0)
        let s = UserSettings(id: userId, createdAt: epoch, updatedAt: epoch, needsSync: false)
        context.insert(s)
        return s
    }
}

extension UserSettings: SyncRecord {
    static let tableName = "user_settings"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["units"] = .string(units)
        row["timezone"] = .string(timezone)
        row["sex"] = .from(sex)
        row["birth_year"] = .from(birthYear)
        row["training_status"] = .string(trainingStatus)
        row["preferred_training_time"] = .string(preferredTrainingTime)
        row["hr_rest"] = .from(hrRest)
        row["hr_max"] = .from(hrMax)
        row["protein_g_per_kg"] = .number(proteinGPerKg)
        row["bar_kg"] = .number(barKg)
        row["plates"] = (try? JSONValue.encode(plates)) ?? .array([])
        row["bands"] = (try? JSONValue.encode(bands)) ?? .array([])
        row["default_rest_s"] = .from(defaultRestS)
        row["preferences"] = (try? JSONDecoder().decode(JSONValue.self, from: preferences)) ?? .object([:])
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let s = existing ?? {
            let s = UserSettings(id: id)
            context.insert(s)
            return s
        }()
        s.units = row.string("units") ?? "metric"
        s.timezone = row.string("timezone") ?? "Australia/Sydney"
        s.sex = row.string("sex")
        s.birthYear = row.int("birth_year")
        s.trainingStatus = row.string("training_status") ?? "trained"
        s.preferredTrainingTime = row.string("preferred_training_time") ?? "07:00"
        s.hrRest = row.double("hr_rest")
        s.hrMax = row.double("hr_max")
        s.proteinGPerKg = row.double("protein_g_per_kg") ?? 1.6
        s.barKg = row.double("bar_kg") ?? 20
        s.plates = row.json("plates", as: [PlateSpec].self) ?? UserSettings.defaultPlates
        s.bands = row.json("bands", as: [BandSpec].self) ?? UserSettings.defaultBands
        s.defaultRestS = row.int("default_rest_s") ?? 120
        let prefs = row.json("preferences", as: JSONValue.self) ?? .object([:])
        s.preferences = (try? JSONEncoder().encode(prefs)) ?? Data("{}".utf8)
        s.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [UserSettings] {
        try context.fetch(FetchDescriptor<UserSettings>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Create `ios/Eddy/Core/Models/EquipmentProfile.swift`:

```swift
import Foundation
import SwiftData

/// Table `equipment_profiles` (Gym / Home / Nothing).
@Model
final class EquipmentProfile {
    @Attribute(.unique) var id: UUID
    var name: String
    var equipment: [String]
    /// ISO weekdays 1 (Mon) … 7 (Sun) on which this profile is the default.
    var defaultWeekdays: [Int]
    var sort: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, equipment: [String] = [], defaultWeekdays: [Int] = [],
         sort: Int = 0, createdAt: Date = .now, updatedAt: Date = .now, needsSync: Bool = true) {
        self.id = id; self.name = name; self.equipment = equipment; self.defaultWeekdays = defaultWeekdays
        self.sort = sort; self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = nil
        self.serverSeq = 0; self.needsSync = needsSync
    }

    /// Whether everything an exercise needs is in this profile. Bodyweight (`[]`) always fits.
    func allows(_ required: [String]) -> Bool {
        Set(required).isSubset(of: Set(equipment))
    }

    static func find(id: UUID, in context: ModelContext) throws -> EquipmentProfile? {
        var d = FetchDescriptor<EquipmentProfile>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension EquipmentProfile: SyncRecord {
    static let tableName = "equipment_profiles"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["equipment"] = .array(equipment.map(JSONValue.string))
        row["default_weekdays"] = .array(defaultWeekdays.map { .number(Double($0)) })
        row["sort"] = .from(sort)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let p = existing ?? {
            let p = EquipmentProfile(id: id, name: "")
            context.insert(p)
            return p
        }()
        p.name = row.string("name") ?? ""
        p.equipment = row.json("equipment", as: [String].self) ?? []
        p.defaultWeekdays = row.json("default_weekdays", as: [Int].self) ?? []
        p.sort = row.int("sort") ?? 0
        p.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [EquipmentProfile] {
        try context.fetch(FetchDescriptor<EquipmentProfile>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Replace the whole of `ios/Eddy/Core/Models/EddySchema.swift` with:

```swift
import Foundation
import SwiftData

/// All SwiftData model types and the container factory.
enum EddySchema {
    static let models: [any PersistentModel.Type] = [
        Muscle.self, Exercise.self, UserSettings.self, EquipmentProfile.self,
    ]

    /// Opens the store. If an on-disk store cannot be opened (for example a development build
    /// changed a property type and SwiftData cannot migrate it), the store files are deleted and
    /// a fresh store is created; the next sync re-downloads everything the server has.
    /// Versioned migrations (VersionedSchema) replace this once the app ships to TestFlight.
    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(models)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("Eddy", schema: schema, isStoredInMemoryOnly: true)
        } else if let url {
            config = ModelConfiguration("Eddy", schema: schema, url: url)
        } else {
            config = ModelConfiguration("Eddy", schema: schema)
        }
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch where !inMemory {
            removeStoreFiles(at: config.url)
            return try ModelContainer(for: schema, configurations: [config])
        }
    }

    static func removeStoreFiles(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? fm.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/SettingsModelTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 4 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Models ios/EddyTests/SettingsModelTests.swift
git commit -m "feat(ios): UserSettings and EquipmentProfile synced models"
```

---

### Task 7: RoutineFolder and Routine models

**Files:**
- Create: `ios/Eddy/Core/Models/RoutineFolder.swift`, `ios/Eddy/Core/Models/Routine.swift`
- Modify: `ios/Eddy/Core/Models/EddySchema.swift` (add both types)
- Test: `ios/EddyTests/RoutineModelTests.swift`, `ios/EddyTests/SyncRecordTests.swift`

**Interfaces:**
- Consumes: `SyncRecord` (Task 5); `TemplateDoc` (Task 4); `UUIDv7` (Task 2).
- Produces:
  - `@Model final class RoutineFolder: SyncRecord { id: UUID; name; sort; …; static func find(id:in:) }` (`tableName = "routine_folders"`).
  - `@Model final class Routine: SyncRecord { id: UUID; folderId: UUID?; name; notes?; docData: Data; sort; var doc: TemplateDoc { get set }; static func find(id:in:) }` (`tableName = "routines"`; `toRow()["doc"]` is the JSON object).
  - `SyncRecordTests` pins `touch`, `markDeleted` and last-writer-wins (Review Focus 4) using folders.

- [ ] **Step 1: Write the failing tests**

Create `ios/EddyTests/RoutineModelTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct RoutineModelTests {
    static let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
        TemplateItem(exerciseId: "pullups", superset: "A", restS: 90,
                     sets: [TemplateSet(type: .normal, repsMin: 5, repsMax: 8, assistKg: 16, rirTarget: 2)]),
    ])])

    @Test func routineDocSurvivesPersistence() throws {
        let context = try makeContext()
        let folder = RoutineFolder(name: "Pull", createdAt: t0, updatedAt: t0)
        let r = Routine(folderId: folder.id, name: "Pull A", notes: "Grip", doc: Self.doc, createdAt: t0, updatedAt: t0)
        context.insert(folder)
        context.insert(r)
        try context.save()
        let fetched = try #require(try Routine.find(id: r.id, in: context))
        #expect(fetched.doc == Self.doc)
        #expect(fetched.folderId == folder.id)
    }

    @Test func routineRowCarriesDocAsJSON() throws {
        let context = try makeContext()
        let r = Routine(name: "Pull A", doc: Self.doc, createdAt: t0, updatedAt: t0)
        context.insert(r)
        let row = r.toRow()
        #expect(row["folder_id"] == .null)
        #expect(row["notes"] == .null)
        let doc = try #require(row["doc"]?.objectValue)
        #expect(doc["v"] == .number(1))
        #expect(try row["doc"]!.decode(TemplateDoc.self) == Self.doc)

        let other = try makeContext()
        try Routine.apply(row: row, in: other)
        #expect(try Routine.find(id: r.id, in: other)?.doc == Self.doc)
    }

    @Test func folderRowRoundTrip() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Legs", sort: 3, createdAt: t0, updatedAt: t0)
        context.insert(f)
        let other = try makeContext()
        try RoutineFolder.apply(row: f.toRow(), in: other)
        let copy = try #require(try RoutineFolder.find(id: f.id, in: other))
        #expect(copy.name == "Legs")
        #expect(copy.sort == 3)
    }
}
```

Create `ios/EddyTests/SyncRecordTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SyncRecordTests {
    @Test func touchMarksDirtyAndStampsTime() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Push", createdAt: t0, updatedAt: t0, needsSync: false)
        context.insert(f)
        let later = t0.addingTimeInterval(60)
        f.touch(at: later)
        #expect(f.needsSync)
        #expect(f.updatedAt == later)
        f.needsSync = false
        f.markDeleted(at: later.addingTimeInterval(1))
        #expect(f.isDeleted)
        #expect(f.needsSync)
        #expect(f.toRow()["deleted_at"] == .string(iso(later.addingTimeInterval(1))))
    }

    @Test func lastWriterWinsKeepsNewerLocalEdit() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Local", createdAt: t0, updatedAt: t0.addingTimeInterval(100), needsSync: true)
        context.insert(f)
        var row = f.toRow()
        row["name"] = .string("Server")
        row["updated_at"] = .string(iso(t0.addingTimeInterval(50)))
        try RoutineFolder.apply(row: row, in: context)
        #expect(f.name == "Local")
        #expect(f.needsSync)

        row["updated_at"] = .string(iso(t0.addingTimeInterval(200)))
        try RoutineFolder.apply(row: row, in: context)
        #expect(f.name == "Server")
        #expect(f.needsSync == false)
    }

    @Test func cleanLocalRowAlwaysTakesServerRow() throws {
        let context = try makeContext()
        let f = RoutineFolder(name: "Old", createdAt: t0, updatedAt: t0.addingTimeInterval(100), needsSync: false)
        context.insert(f)
        var row = f.toRow()
        row["name"] = .string("Server")
        row["updated_at"] = .string(iso(t0))   // older, but local is clean: server is authoritative
        try RoutineFolder.apply(row: row, in: context)
        #expect(f.name == "Server")
    }

    @Test func applyRejectsRowWithoutId() throws {
        let context = try makeContext()
        #expect(throws: RowError.missing("id")) {
            try RoutineFolder.apply(row: ["updated_at": .string(iso(t0))], in: context)
        }
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `ios/scripts/test.sh EddyTests/RoutineModelTests EddyTests/SyncRecordTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'RoutineFolder' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Models/RoutineFolder.swift`:

```swift
import Foundation
import SwiftData

/// Table `routine_folders`.
@Model
final class RoutineFolder {
    @Attribute(.unique) var id: UUID
    var name: String
    var sort: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, sort: Int = 0, createdAt: Date = .now,
         updatedAt: Date = .now, needsSync: Bool = true) {
        self.id = id; self.name = name; self.sort = sort; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    static func find(id: UUID, in context: ModelContext) throws -> RoutineFolder? {
        var d = FetchDescriptor<RoutineFolder>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension RoutineFolder: SyncRecord {
    static let tableName = "routine_folders"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["sort"] = .from(sort)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let f = existing ?? {
            let f = RoutineFolder(id: id, name: "")
            context.insert(f)
            return f
        }()
        f.name = row.string("name") ?? ""
        f.sort = row.int("sort") ?? 0
        f.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [RoutineFolder] {
        try context.fetch(FetchDescriptor<RoutineFolder>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Create `ios/Eddy/Core/Models/Routine.swift`:

```swift
import Foundation
import SwiftData

/// Table `routines`. The TemplateDoc is stored as JSON bytes so it round-trips exactly.
@Model
final class Routine {
    @Attribute(.unique) var id: UUID
    var folderId: UUID?
    var name: String
    var notes: String?
    var docData: Data
    var sort: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: UUID = UUIDv7.make(), folderId: UUID? = nil, name: String, notes: String? = nil,
         doc: TemplateDoc = .empty, sort: Int = 0, createdAt: Date = .now, updatedAt: Date = .now,
         needsSync: Bool = true) {
        self.id = id; self.folderId = folderId; self.name = name; self.notes = notes
        self.docData = (try? JSONEncoder().encode(doc)) ?? Data()
        self.sort = sort; self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = nil
        self.serverSeq = 0; self.needsSync = needsSync
    }

    /// The routine's TemplateDoc (contracts §8).
    var doc: TemplateDoc {
        get { (try? JSONDecoder().decode(TemplateDoc.self, from: docData)) ?? .empty }
        set { docData = (try? JSONEncoder().encode(newValue)) ?? docData }
    }

    static func find(id: UUID, in context: ModelContext) throws -> Routine? {
        var d = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}

extension Routine: SyncRecord {
    static let tableName = "routines"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["folder_id"] = .from(folderId)
        row["name"] = .string(name)
        row["notes"] = .from(notes)
        row["doc"] = (try? JSONDecoder().decode(JSONValue.self, from: docData)) ?? .null
        row["sort"] = .from(sort)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let r = existing ?? {
            let r = Routine(id: id, name: "")
            context.insert(r)
            return r
        }()
        r.folderId = row.uuid("folder_id")
        r.name = row.string("name") ?? ""
        r.notes = row.string("notes")
        if let doc = row.json("doc", as: TemplateDoc.self) { r.doc = doc }
        r.sort = row.int("sort") ?? 0
        r.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [Routine] {
        try context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Replace the whole of `ios/Eddy/Core/Models/EddySchema.swift` with:

```swift
import Foundation
import SwiftData

/// All SwiftData model types and the container factory.
enum EddySchema {
    static let models: [any PersistentModel.Type] = [
        Muscle.self, Exercise.self, UserSettings.self, EquipmentProfile.self,
        RoutineFolder.self, Routine.self,
    ]

    /// Opens the store. If an on-disk store cannot be opened (for example a development build
    /// changed a property type and SwiftData cannot migrate it), the store files are deleted and
    /// a fresh store is created; the next sync re-downloads everything the server has.
    /// Versioned migrations (VersionedSchema) replace this once the app ships to TestFlight.
    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(models)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("Eddy", schema: schema, isStoredInMemoryOnly: true)
        } else if let url {
            config = ModelConfiguration("Eddy", schema: schema, url: url)
        } else {
            config = ModelConfiguration("Eddy", schema: schema)
        }
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch where !inMemory {
            removeStoreFiles(at: config.url)
            return try ModelContainer(for: schema, configurations: [config])
        }
    }

    static func removeStoreFiles(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? fm.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `ios/scripts/test.sh EddyTests/RoutineModelTests EddyTests/SyncRecordTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 7 tests in 2 suites passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Models ios/EddyTests/RoutineModelTests.swift ios/EddyTests/SyncRecordTests.swift
git commit -m "feat(ios): RoutineFolder and Routine models with TemplateDoc storage"
```

---

### Task 8: Workout models, sync registry, local store helpers

**Files:**
- Create: `ios/Eddy/Core/Models/Workout.swift`, `ios/Eddy/Core/Models/WorkoutExercise.swift`, `ios/Eddy/Core/Models/WorkoutSet.swift`, `ios/Eddy/Core/Sync/SyncRegistry.swift`, `ios/Eddy/Core/Models/LocalStore.swift`
- Modify: `ios/Eddy/Core/Models/EddySchema.swift` (final model list)
- Test: `ios/EddyTests/WorkoutModelTests.swift`, `ios/EddyTests/LocalStoreTests.swift`

**Interfaces:**
- Consumes: `SyncRecord` (Task 5); all earlier models; `SetType`, `SetSide` (Task 3).
- Produces:
  - `@Model final class Workout: SyncRecord` (`tableName = "workouts"`) with every column; `isInProgress`; `static func find(id:in:)`, `static func active(in:) throws -> Workout?` (newest with `endedAt == nil && deletedAt == nil`), `static func recentFinished(limit:in:) throws -> [Workout]`.
  - `@Model final class WorkoutExercise: SyncRecord` (`tableName = "workout_exercises"`) with `workoutId: UUID`, `exerciseId: String`, `sort`, `superset?`, `notes?`, local-only `restS: Int?`; `static func find(id:in:)`, `static func forWorkout(_ workoutId: UUID, in:) throws -> [WorkoutExercise]` (non-deleted, by `sort`).
  - `@Model final class WorkoutSet: SyncRecord` (`tableName = "sets"`) with every column (`type: String`, `side: String?`), local-only `targetRepsMin/targetRepsMax/targetRir`; computed `setType: SetType`, `setSide: SetSide?`, `isCompleted`; `static func find(id:in:)`, `static func forExercise(_ workoutExerciseId: UUID, in:) throws -> [WorkoutSet]`.
  - `enum SyncRegistry { static let types: [any SyncRecord.Type]; static func type(forTable:) -> (any SyncRecord.Type)? }` in push order `user_settings, equipment_profiles, exercises, routine_folders, routines, workouts, workout_exercises, sets` (parents before children).
  - `enum LocalStore { @MainActor static func wipeUserData(_:) throws; @MainActor static func pendingChanges(_:) -> Int }`.

- [ ] **Step 1: Write the failing tests**

Create `ios/EddyTests/WorkoutModelTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct WorkoutModelTests {
    @Test func workoutGraphRoundTrips() throws {
        let context = try makeContext()
        let w = Workout(name: "Push", startedAt: t0, endedAt: t0.addingTimeInterval(3600), createdAt: t0, updatedAt: t0)
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "pushups", sort: 0, superset: "A", notes: "slow", createdAt: t0, updatedAt: t0)
        let s = WorkoutSet(workoutExerciseId: e.id, sort: 0, type: .failure, side: .left, addedKg: 10, reps: 12, rir: 0,
                           completedAt: t0.addingTimeInterval(60), createdAt: t0, updatedAt: t0)
        context.insert(w); context.insert(e); context.insert(s)

        let sRow = s.toRow()
        #expect(sRow["type"] == .string("failure"))
        #expect(sRow["side"] == .string("left"))
        #expect(sRow["added_kg"] == .number(10))
        #expect(sRow["weight_kg"] == .null)
        #expect(sRow["rir_estimated"] == .bool(false))
        #expect(sRow["is_max_test"] == .bool(false))
        #expect(sRow["target_reps_min"] == nil)          // local-only fields never leave the device
        #expect(e.toRow()["rest_s"] == nil)

        let other = try makeContext()
        try Workout.apply(row: w.toRow(), in: other)
        try WorkoutExercise.apply(row: e.toRow(), in: other)
        try WorkoutSet.apply(row: sRow, in: other)
        let w2 = try #require(try Workout.find(id: w.id, in: other))
        #expect(w2.endedAt == t0.addingTimeInterval(3600))
        #expect(w2.source == "app")
        let e2 = try #require(try WorkoutExercise.forWorkout(w.id, in: other).first)
        #expect(e2.superset == "A")
        let s2 = try #require(try WorkoutSet.forExercise(e2.id, in: other).first)
        #expect(s2.setType == .failure)
        #expect(s2.setSide == .left)
        #expect(s2.reps == 12)
        #expect(s2.rir == 0)
    }

    @Test func activeAndRecentQueries() throws {
        let context = try makeContext()
        let done = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(10))
        let live = Workout(name: "Live", startedAt: t0.addingTimeInterval(100))
        let gone = Workout(name: "Gone", startedAt: t0.addingTimeInterval(50), endedAt: t0.addingTimeInterval(60))
        gone.deletedAt = t0
        [done, live, gone].forEach { context.insert($0) }
        try context.save()
        #expect(try Workout.active(in: context)?.name == "Live")
        #expect(try Workout.recentFinished(limit: 5, in: context).map(\.name) == ["Done"])
    }

    @Test func registryCoversEveryM1Table() {
        #expect(SyncRegistry.types.map { $0.tableName } == [
            "user_settings", "equipment_profiles", "exercises", "routine_folders", "routines",
            "workouts", "workout_exercises", "sets",
        ])
        #expect(SyncRegistry.type(forTable: "sets") == WorkoutSet.self)
        #expect(SyncRegistry.type(forTable: "planned_workouts") == nil)
    }
}
```

Create `ios/EddyTests/LocalStoreTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct LocalStoreTests {
    @Test func wipeRemovesUserRowsButKeepsReference() throws {
        let context = try makeContext()
        context.insert(Exercise(id: "pushups", name: "Pushups"))
        context.insert(Exercise(id: UUIDv7.string(), userId: "0192a000-0000-7000-8000-00000000000a", name: "Mine", needsSync: true))
        let w = Workout(name: "W", startedAt: t0, endedAt: t0)
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "pushups", sort: 0)
        context.insert(w); context.insert(e)
        context.insert(WorkoutSet(workoutExerciseId: e.id, sort: 0, reps: 5))
        context.insert(Routine(name: "R"))
        context.insert(RoutineFolder(name: "F"))
        context.insert(EquipmentProfile(name: "Gym"))
        context.insert(UserSettings(id: UUIDv7.make()))
        try context.save()
        #expect(LocalStore.pendingChanges(context) == 7)

        try LocalStore.wipeUserData(context)
        #expect(try context.fetch(FetchDescriptor<Exercise>()).map(\.id) == ["pushups"])
        #expect(try context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutSet>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Routine>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<UserSettings>()).isEmpty)
        #expect(LocalStore.pendingChanges(context) == 0)
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `ios/scripts/test.sh EddyTests/WorkoutModelTests EddyTests/LocalStoreTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'Workout' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Models/Workout.swift`:

```swift
import Foundation
import SwiftData

/// Table `workouts`. `endedAt == nil` means the workout is in progress; in-progress
/// workouts (and their exercises and sets) are held back from sync until finished.
@Model
final class Workout {
    @Attribute(.unique) var id: UUID
    var name: String
    var startedAt: Date
    var endedAt: Date?
    var routineId: UUID?
    var plannedWorkoutId: UUID?
    var equipmentProfileId: UUID?
    var source: String
    var notes: String?
    var externalRef: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: UUID = UUIDv7.make(), name: String, startedAt: Date = .now, endedAt: Date? = nil,
         routineId: UUID? = nil, equipmentProfileId: UUID? = nil, source: String = "app",
         notes: String? = nil, createdAt: Date = .now, updatedAt: Date = .now, needsSync: Bool = true) {
        self.id = id; self.name = name; self.startedAt = startedAt; self.endedAt = endedAt
        self.routineId = routineId; self.plannedWorkoutId = nil; self.equipmentProfileId = equipmentProfileId
        self.source = source; self.notes = notes; self.externalRef = nil; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    var isInProgress: Bool { endedAt == nil && deletedAt == nil }

    static func find(id: UUID, in context: ModelContext) throws -> Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// The in-progress workout, if any (at most one is expected).
    static func active(in context: ModelContext) throws -> Workout? {
        var d = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt == nil && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Finished, non-deleted workouts, newest first.
    static func recentFinished(limit: Int, in context: ModelContext) throws -> [Workout] {
        var d = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = limit
        return try context.fetch(d)
    }
}

extension Workout: SyncRecord {
    static let tableName = "workouts"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["name"] = .string(name)
        row["started_at"] = .from(startedAt)
        row["ended_at"] = .from(endedAt)
        row["routine_id"] = .from(routineId)
        row["planned_workout_id"] = .from(plannedWorkoutId)
        row["equipment_profile_id"] = .from(equipmentProfileId)
        row["source"] = .string(source)
        row["notes"] = .from(notes)
        row["external_ref"] = .from(externalRef)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let w = existing ?? {
            let w = Workout(id: id, name: "")
            context.insert(w)
            return w
        }()
        w.name = row.string("name") ?? ""
        w.startedAt = row.date("started_at") ?? w.startedAt
        w.endedAt = row.date("ended_at")
        w.routineId = row.uuid("routine_id")
        w.plannedWorkoutId = row.uuid("planned_workout_id")
        w.equipmentProfileId = row.uuid("equipment_profile_id")
        w.source = row.string("source") ?? "app"
        w.notes = row.string("notes")
        w.externalRef = row.string("external_ref")
        w.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [Workout] {
        try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Create `ios/Eddy/Core/Models/WorkoutExercise.swift`:

```swift
import Foundation
import SwiftData

/// Table `workout_exercises`.
@Model
final class WorkoutExercise {
    @Attribute(.unique) var id: UUID
    var workoutId: UUID
    var exerciseId: String
    var sort: Int
    var superset: String?
    var notes: String?
    /// Local only (not a D1 column): rest seconds for this exercise during a live workout.
    var restS: Int?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: UUID = UUIDv7.make(), workoutId: UUID, exerciseId: String, sort: Int, superset: String? = nil,
         notes: String? = nil, restS: Int? = nil, createdAt: Date = .now, updatedAt: Date = .now,
         needsSync: Bool = true) {
        self.id = id; self.workoutId = workoutId; self.exerciseId = exerciseId; self.sort = sort
        self.superset = superset; self.notes = notes; self.restS = restS; self.createdAt = createdAt
        self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0; self.needsSync = needsSync
    }

    static func find(id: UUID, in context: ModelContext) throws -> WorkoutExercise? {
        var d = FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Live (non-deleted) exercises of a workout in display order.
    static func forWorkout(_ workoutId: UUID, in context: ModelContext) throws -> [WorkoutExercise] {
        try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.workoutId == workoutId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))
    }
}

extension WorkoutExercise: SyncRecord {
    static let tableName = "workout_exercises"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["workout_id"] = .from(workoutId)
        row["exercise_id"] = .string(exerciseId)
        row["sort"] = .from(sort)
        row["superset"] = .from(superset)
        row["notes"] = .from(notes)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let workoutId = try row.requireUUID("workout_id")
        let e = existing ?? {
            let e = WorkoutExercise(id: id, workoutId: workoutId, exerciseId: "", sort: 0)
            context.insert(e)
            return e
        }()
        e.workoutId = workoutId
        e.exerciseId = row.string("exercise_id") ?? ""
        e.sort = row.int("sort") ?? 0
        e.superset = row.string("superset")
        e.notes = row.string("notes")
        e.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [WorkoutExercise] {
        try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Create `ios/Eddy/Core/Models/WorkoutSet.swift`:

```swift
import Foundation
import SwiftData

/// Table `sets`.
@Model
final class WorkoutSet {
    @Attribute(.unique) var id: UUID
    var workoutExerciseId: UUID
    var sort: Int
    var type: String
    var side: String?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var reps: Int?
    var holdS: Double?
    var durationS: Double?
    var distanceM: Double?
    /// 0…5, where 5 means "5+".
    var rir: Int?
    var rirEstimated: Bool
    var completedAt: Date?
    var isMaxTest: Bool
    /// Local only: targets copied from the routine, shown as placeholders.
    var targetRepsMin: Int?
    var targetRepsMax: Int?
    var targetRir: Int?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var serverSeq: Int
    var needsSync: Bool

    init(id: UUID = UUIDv7.make(), workoutExerciseId: UUID, sort: Int, type: SetType = .normal,
         side: SetSide? = nil, weightKg: Double? = nil, addedKg: Double? = nil, assistKg: Double? = nil,
         reps: Int? = nil, holdS: Double? = nil, durationS: Double? = nil, distanceM: Double? = nil,
         rir: Int? = nil, completedAt: Date? = nil, createdAt: Date = .now, updatedAt: Date = .now,
         needsSync: Bool = true) {
        self.id = id; self.workoutExerciseId = workoutExerciseId; self.sort = sort; self.type = type.rawValue
        self.side = side?.rawValue; self.weightKg = weightKg; self.addedKg = addedKg; self.assistKg = assistKg
        self.reps = reps; self.holdS = holdS; self.durationS = durationS; self.distanceM = distanceM
        self.rir = rir; self.rirEstimated = false; self.completedAt = completedAt; self.isMaxTest = false
        self.targetRepsMin = nil; self.targetRepsMax = nil; self.targetRir = nil
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.deletedAt = nil; self.serverSeq = 0
        self.needsSync = needsSync
    }

    var setType: SetType {
        get { SetType(rawValue: type) ?? .normal }
        set { type = newValue.rawValue }
    }
    var setSide: SetSide? {
        get { side.flatMap(SetSide.init(rawValue:)) }
        set { side = newValue?.rawValue }
    }
    var isCompleted: Bool { completedAt != nil }

    static func find(id: UUID, in context: ModelContext) throws -> WorkoutSet? {
        var d = FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Live (non-deleted) sets of a workout exercise in display order.
    static func forExercise(_ workoutExerciseId: UUID, in context: ModelContext) throws -> [WorkoutSet] {
        try context.fetch(FetchDescriptor<WorkoutSet>(
            predicate: #Predicate { $0.workoutExerciseId == workoutExerciseId && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort)]))
    }
}

extension WorkoutSet: SyncRecord {
    static let tableName = "sets"
    var syncId: String { id.wireString }

    func toRow() -> Row {
        var row = syncColumns()
        row["workout_exercise_id"] = .from(workoutExerciseId)
        row["sort"] = .from(sort)
        row["type"] = .string(type)
        row["side"] = .from(side)
        row["weight_kg"] = .from(weightKg)
        row["added_kg"] = .from(addedKg)
        row["assist_kg"] = .from(assistKg)
        row["reps"] = .from(reps)
        row["hold_s"] = .from(holdS)
        row["duration_s"] = .from(durationS)
        row["distance_m"] = .from(distanceM)
        row["rir"] = .from(rir)
        row["rir_estimated"] = .bool(rirEstimated)
        row["completed_at"] = .from(completedAt)
        row["is_max_test"] = .bool(isMaxTest)
        return row
    }

    static func apply(row: Row, in context: ModelContext) throws {
        let id = try row.requireUUID("id")
        let incoming = try row.requireDate("updated_at")
        let existing = try find(id: id, in: context)
        guard shouldApply(incomingUpdatedAt: incoming, over: existing) else { return }
        let wexId = try row.requireUUID("workout_exercise_id")
        let s = existing ?? {
            let s = WorkoutSet(id: id, workoutExerciseId: wexId, sort: 0)
            context.insert(s)
            return s
        }()
        s.workoutExerciseId = wexId
        s.sort = row.int("sort") ?? 0
        s.type = row.string("type") ?? SetType.normal.rawValue
        s.side = row.string("side")
        s.weightKg = row.double("weight_kg")
        s.addedKg = row.double("added_kg")
        s.assistKg = row.double("assist_kg")
        s.reps = row.int("reps")
        s.holdS = row.double("hold_s")
        s.durationS = row.double("duration_s")
        s.distanceM = row.double("distance_m")
        s.rir = row.int("rir")
        s.rirEstimated = row.bool("rir_estimated") ?? false
        s.completedAt = row.date("completed_at")
        s.isMaxTest = row.bool("is_max_test") ?? false
        s.applySyncColumns(row)
    }

    static func fetchDirty(in context: ModelContext) throws -> [WorkoutSet] {
        try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.needsSync }))
    }
}
```

Create `ios/Eddy/Core/Sync/SyncRegistry.swift`:

```swift
import Foundation
import SwiftData

/// Every synced model type, in push order (parents before children). Each milestone appends.
enum SyncRegistry {
    static let types: [any SyncRecord.Type] = [
        UserSettings.self,
        EquipmentProfile.self,
        Exercise.self,
        RoutineFolder.self,
        Routine.self,
        Workout.self,
        WorkoutExercise.self,
        WorkoutSet.self,
    ]

    static func type(forTable table: String) -> (any SyncRecord.Type)? {
        types.first { $0.tableName == table }
    }
}
```

Create `ios/Eddy/Core/Models/LocalStore.swift`:

```swift
import Foundation
import SwiftData

enum LocalStore {
    /// Removes every user-owned row (not reference data). Used on sign-out so a different
    /// account never sees the previous user's data. This is a local reset, not a sync delete.
    @MainActor
    static func wipeUserData(_ context: ModelContext) throws {
        try context.delete(model: WorkoutSet.self)
        try context.delete(model: WorkoutExercise.self)
        try context.delete(model: Workout.self)
        try context.delete(model: Routine.self)
        try context.delete(model: RoutineFolder.self)
        try context.delete(model: EquipmentProfile.self)
        try context.delete(model: UserSettings.self)
        try context.delete(model: Exercise.self, where: #Predicate { $0.userId != nil })
        try context.save()
    }

    /// Number of rows waiting to be pushed.
    @MainActor
    static func pendingChanges(_ context: ModelContext) -> Int {
        SyncRegistry.types.reduce(0) { $0 + ((try? $1.fetchDirty(in: context).count) ?? 0) }
    }
}
```

Replace the whole of `ios/Eddy/Core/Models/EddySchema.swift` with:

```swift
import Foundation
import SwiftData

/// All SwiftData model types and the container factory.
enum EddySchema {
    static let models: [any PersistentModel.Type] = [
        Muscle.self, Exercise.self, UserSettings.self, EquipmentProfile.self,
        RoutineFolder.self, Routine.self, Workout.self, WorkoutExercise.self, WorkoutSet.self,
    ]

    /// Opens the store. If an on-disk store cannot be opened (for example a development build
    /// changed a property type and SwiftData cannot migrate it), the store files are deleted and
    /// a fresh store is created; the next sync re-downloads everything the server has.
    /// Versioned migrations (VersionedSchema) replace this once the app ships to TestFlight.
    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(models)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("Eddy", schema: schema, isStoredInMemoryOnly: true)
        } else if let url {
            config = ModelConfiguration("Eddy", schema: schema, url: url)
        } else {
            config = ModelConfiguration("Eddy", schema: schema)
        }
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch where !inMemory {
            removeStoreFiles(at: config.url)
            return try ModelContainer(for: schema, configurations: [config])
        }
    }

    static func removeStoreFiles(at url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? fm.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `ios/scripts/test.sh EddyTests/WorkoutModelTests EddyTests/LocalStoreTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 4 tests in 2 suites passed`.

- [ ] **Step 5: Run every unit test so far**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 46 tests in 13 suites passed`.

- [ ] **Step 6: Commit**

```bash
git add ios/Eddy/Core ios/EddyTests/WorkoutModelTests.swift ios/EddyTests/LocalStoreTests.swift
git commit -m "feat(ios): workout, exercise-in-workout and set models; sync registry"
```

---

### Task 9: APIClient with single-flight token refresh, Keychain token store

**Files:**
- Create: `ios/Eddy/Core/API/APIError.swift`, `ios/Eddy/Core/API/DTOs.swift`, `ios/Eddy/Core/API/Endpoints.swift`, `ios/Eddy/Core/API/APIClient.swift`, `ios/Eddy/Core/Auth/Keychain.swift`
- Test: `ios/EddyTests/MockURLProtocol.swift`, `ios/EddyTests/APIClientTests.swift`

**Interfaces:**
- Consumes: `Row` (Task 3); `UUID.wireString` (Task 2).
- Produces:
  - `enum APIError: Error, Equatable, Sendable { unauthorized, server(status: Int, code: String, message: String), transport(String), decoding(String); var isOffline: Bool }`.
  - DTOs (explicit snake_case `CodingKeys`; no key strategy, because `.convertFromSnakeCase` would also rewrite `Row` dictionary keys): `AuthTokens { accessToken, refreshToken, expiresIn, userId }`, `SyncChange { table, row: Row }`, `SyncRequest { cursor, changes }`, `SyncRejection { table, id, reason }`, `SyncResponse { cursor, hasMore, changes, rejected }`, `ReferencePayload { version; muscles: [Row]?; exercises: [Row]? }`, `SubstituteDTO { exerciseId, name, score }`, `HevySuggestion`, `HevyUnmatched { hevyName, suggestions }`, `HevyPreview { importId, workouts, sets, unmatched }`, `HevyCommitBody { importId, mappings }`, `HevyCommitResult { importedWorkouts, skippedDuplicates }`.
  - `struct Endpoint { method; path; query; body; contentType; requiresAuth }` and `enum Endpoints` with `authApple`, `authDev`, `authRefresh`, `sync`, `reference(since:)`, `substitutes(exerciseId:profileId:)`, `hevyPreview(csv:)` (`text/csv` body), `hevyCommit`.
  - `actor APIClient { init(baseURL: URL, session: URLSession = .shared, tokens: any TokenStore, onSessionExpired: @escaping @Sendable () async -> Void = {}); func send<T: Decodable & Sendable>(_: Endpoint, as: T.Type = T.self) async throws -> T; func sendData(_: Endpoint) async throws -> Data; static func sessionIsDead(_: APIError) -> Bool }`. On 401 it refreshes once (concurrent callers share one refresh task), retries, and only clears the session when the refresh itself returns 400/401/403. An offline or 5xx refresh keeps the session (Review Focus 3).
  - Feature protocols, all adopted by `APIClient`: `SyncAPI.sync(_:)`, `ReferenceAPI.reference(since:)`, `SubstitutesAPI.substitutes(exerciseId:profileId:)`, `HevyImportAPI.hevyPreview(csv:)/hevyCommit(_:)`, `AuthAPI.signInWithApple(identityToken:email:)/devSignIn(appleSub:)`.
  - `protocol TokenStore: Sendable { load() -> AuthTokens?; save(_:); clear() }`; `struct KeychainTokenStore: TokenStore` (one generic-password item, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); `final class InMemoryTokenStore: TokenStore` (`Mutex`).
  - Test helpers: `MockURLProtocol.session(_ handler: @Sendable (URLRequest, Data?) throws -> (Int, Data)) -> URLSession` (handlers are keyed by an `X-Mock-Id` header, so parallel Swift Testing tests never collide), `json(_ object: Any) -> Data`, `tokensJSON(access:refresh:userId:) -> Data`.

- [ ] **Step 1: Write the mock and the failing test**

Create `ios/EddyTests/MockURLProtocol.swift`:

```swift
import Foundation
import Synchronization
@testable import Eddy

// MARK: - URLProtocol mock

/// Routes requests to a handler chosen by the `X-Mock-Id` header, so parallel tests don't collide.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data?) throws -> (Int, Data)
    private static let handlers = Mutex<[String: Handler]>([:])

    /// A URLSession whose requests go to `handler`.
    static func session(_ handler: @escaping Handler) -> URLSession {
        let id = UUID().uuidString
        handlers.withLock { $0[id] = handler }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Mock-Id": id]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "X-Mock-Id") ?? ""
        guard let handler = Self.handlers.withLock({ $0[id] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        do {
            let (status, data) = try handler(request, Self.body(of: request))
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    /// URLSession moves httpBody into a stream before it reaches URLProtocol.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

func json(_ object: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

func tokensJSON(access: String, refresh: String, userId: String = "0192a000-0000-7000-8000-00000000000a") -> Data {
    json(["access_token": access, "refresh_token": refresh, "expires_in": 900, "user_id": userId])
}
```

Create `ios/EddyTests/APIClientTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

struct APIClientTests {
    let base = URL(string: "http://localhost:8787")!

    @Test func sendsBearerTokenAndDecodes() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let session = MockURLProtocol.session { request, _ in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer A1")
            #expect(request.url?.absoluteString == "http://localhost:8787/v1/reference?since=3")
            return (200, json(["version": 4]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        let payload = try await client.reference(since: 3)
        #expect(payload.version == 4)
        #expect(payload.exercises == nil)
    }

    @Test func refreshesOnceOn401AndRetries() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let calls = Locked<[String]>([])
        let session = MockURLProtocol.session { request, body in
            let path = request.url!.path
            calls.mutate { $0.append("\(path) \(request.value(forHTTPHeaderField: "Authorization") ?? "-")") }
            if path == "/v1/auth/refresh" {
                let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
                #expect(sent?["refresh_token"] == "R1")
                return (200, tokensJSON(access: "new", refresh: "R2"))
            }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer old" {
                return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
            }
            return (200, json(["cursor": 5, "has_more": false, "changes": [], "rejected": []]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        let response = try await client.sync(SyncRequest(cursor: 0, changes: []))
        #expect(response.cursor == 5)
        #expect(calls.value == ["/v1/sync Bearer old", "/v1/auth/refresh -", "/v1/sync Bearer new"])
        #expect(tokens.load()?.refreshToken == "R2")
    }

    @Test func deadRefreshSignsOut() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let expired = Locked(false)
        let session = MockURLProtocol.session { _, _ in
            (401, json(["error": ["code": "unauthorized", "message": "nope"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens,
                               onSessionExpired: { expired.mutate { $0 = true } })
        await #expect(throws: APIError.unauthorized) { try await client.sync(SyncRequest(cursor: 0, changes: [])) }
        #expect(tokens.load() == nil)
        #expect(expired.value)
    }

    @Test func offlineRefreshKeepsSession() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let session = MockURLProtocol.session { request, _ in
            if request.url!.path == "/v1/auth/refresh" { throw URLError(.notConnectedToInternet) }
            return (401, json(["error": ["code": "unauthorized", "message": "expired"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: tokens)
        do {
            _ = try await client.sync(SyncRequest(cursor: 0, changes: []))
            Issue.record("expected an error")
        } catch let error as APIError {
            #expect(error.isOffline)
        }
        #expect(tokens.load()?.refreshToken == "R1")
    }

    @Test func mapsServerErrorShape() async throws {
        let session = MockURLProtocol.session { _, _ in
            (404, json(["error": ["code": "not_found", "message": "exercise 'x' not found"]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: InMemoryTokenStore())
        await #expect(throws: APIError.server(status: 404, code: "not_found", message: "exercise 'x' not found")) {
            try await client.substitutes(exerciseId: "x", profileId: nil)
        }
    }

    @Test func postsCSVForHevyPreview() async throws {
        let session = MockURLProtocol.session { request, body in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "text/csv")
            #expect(String(data: body ?? Data(), encoding: .utf8) == "title,start_time\n")
            return (200, json(["import_id": "imp1", "workouts": 2, "sets": 30,
                               "unmatched": [["hevy_name": "Chest Fly (Band)",
                                              "suggestions": [["exercise_id": "band-fly", "name": "Band Fly", "score": 0.8]]]]]))
        }
        let client = APIClient(baseURL: base, session: session, tokens: InMemoryTokenStore())
        let preview = try await client.hevyPreview(csv: Data("title,start_time\n".utf8))
        #expect(preview.importId == "imp1")
        #expect(preview.unmatched.first?.suggestions.first?.exerciseId == "band-fly")
    }

    @Test func syncBodyIsSnakeCase() throws {
        let request = SyncRequest(cursor: 7, changes: [SyncChange(table: "routine_folders", row: ["id": .string("f"), "sort": .number(1)])])
        let text = String(data: Endpoints.sync(request).body!, encoding: .utf8)!
        #expect(text.contains(#""cursor":7"#))
        #expect(text.contains(#""table":"routine_folders""#))
        let decoded = try JSONDecoder().decode(SyncResponse.self, from: json(["cursor": 9, "has_more": true, "changes": [], "rejected": [["table": "sets", "id": "s1", "reason": "forbidden"]]]))
        #expect(decoded.hasMore)
        #expect(decoded.rejected.first?.reason == "forbidden")
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/APIClientTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'AuthTokens' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the error type, DTOs and endpoints**

Create `ios/Eddy/Core/API/APIError.swift`:

```swift
import Foundation

/// Errors surfaced by APIClient. Server errors carry the contract error shape
/// `{ "error": { "code", "message", "details"? } }`.
enum APIError: Error, Equatable, Sendable {
    /// Refresh failed or no session: the user must sign in again.
    case unauthorized
    /// Any non-2xx response other than an unrecoverable 401.
    case server(status: Int, code: String, message: String)
    /// No network, timeout, DNS, TLS.
    case transport(String)
    /// The body did not match the expected type.
    case decoding(String)

    var isOffline: Bool {
        if case .transport = self { return true }
        return false
    }
}

struct APIErrorBody: Decodable, Sendable {
    struct Inner: Decodable, Sendable { let code: String; let message: String }
    let error: Inner
}
```

Create `ios/Eddy/Core/API/DTOs.swift`:

```swift
import Foundation

/// Response of /v1/auth/apple, /v1/auth/refresh and /v1/auth/dev.
struct AuthTokens: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresIn: Int
    var userId: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token"
        case expiresIn = "expires_in", userId = "user_id"
    }
}

struct AppleSignInBody: Encodable, Sendable {
    var identityToken: String
    var email: String?
    enum CodingKeys: String, CodingKey { case identityToken = "identity_token", email }
}

struct RefreshBody: Encodable, Sendable {
    var refreshToken: String
    enum CodingKeys: String, CodingKey { case refreshToken = "refresh_token" }
}

struct DevSignInBody: Encodable, Sendable {
    var appleSub: String
    enum CodingKeys: String, CodingKey { case appleSub = "apple_sub" }
}

/// One change in either direction of /v1/sync.
struct SyncChange: Codable, Equatable, Sendable {
    var table: String
    var row: Row
}

struct SyncRequest: Codable, Equatable, Sendable {
    var cursor: Int
    var changes: [SyncChange]
}

struct SyncRejection: Codable, Equatable, Sendable {
    var table: String
    var id: String
    var reason: String
}

struct SyncResponse: Codable, Equatable, Sendable {
    var cursor: Int
    var hasMore: Bool
    var changes: [SyncChange]
    var rejected: [SyncRejection]

    enum CodingKeys: String, CodingKey { case cursor, hasMore = "has_more", changes, rejected }
}

/// GET /v1/reference?since=. Only `version` is present when the client is current.
struct ReferencePayload: Decodable, Sendable {
    var version: Int
    var muscles: [Row]?
    var exercises: [Row]?
}

struct SubstituteDTO: Codable, Equatable, Sendable {
    var exerciseId: String
    var name: String
    var score: Double
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", name, score }
}

struct SubstitutesResponse: Codable, Sendable {
    var substitutes: [SubstituteDTO]
}

struct HevySuggestion: Codable, Equatable, Hashable, Sendable {
    var exerciseId: String
    var name: String
    var score: Double
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", name, score }
}

struct HevyUnmatched: Codable, Equatable, Sendable {
    var hevyName: String
    var suggestions: [HevySuggestion]
    enum CodingKeys: String, CodingKey { case hevyName = "hevy_name", suggestions }
}

struct HevyPreview: Codable, Equatable, Sendable {
    var importId: String
    var workouts: Int
    var sets: Int
    var unmatched: [HevyUnmatched]
    enum CodingKeys: String, CodingKey { case importId = "import_id", workouts, sets, unmatched }
}

struct HevyCommitBody: Codable, Equatable, Sendable {
    var importId: String
    var mappings: [String: String]
    enum CodingKeys: String, CodingKey { case importId = "import_id", mappings }
}

struct HevyCommitResult: Codable, Equatable, Sendable {
    var importedWorkouts: Int
    var skippedDuplicates: Int
    enum CodingKeys: String, CodingKey { case importedWorkouts = "imported_workouts", skippedDuplicates = "skipped_duplicates" }
}
```

Create `ios/Eddy/Core/API/Endpoints.swift`:

```swift
import Foundation

/// A single REST call. Paths are relative to the base URL and include `/v1`.
struct Endpoint: Sendable {
    enum Method: String, Sendable { case get = "GET", post = "POST" }
    var method: Method
    var path: String
    var query: [URLQueryItem] = []
    var body: Data?
    var contentType: String?
    var requiresAuth: Bool = true
}

enum Endpoints {
    private static func json<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func authApple(identityToken: String, email: String?) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/apple",
                 body: json(AppleSignInBody(identityToken: identityToken, email: email)),
                 contentType: "application/json", requiresAuth: false)
    }

    static func authDev(appleSub: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/dev", body: json(DevSignInBody(appleSub: appleSub)),
                 contentType: "application/json", requiresAuth: false)
    }

    static func authRefresh(refreshToken: String) -> Endpoint {
        Endpoint(method: .post, path: "/v1/auth/refresh", body: json(RefreshBody(refreshToken: refreshToken)),
                 contentType: "application/json", requiresAuth: false)
    }

    static func sync(_ request: SyncRequest) -> Endpoint {
        Endpoint(method: .post, path: "/v1/sync", body: json(request), contentType: "application/json")
    }

    static func reference(since: Int) -> Endpoint {
        Endpoint(method: .get, path: "/v1/reference", query: [URLQueryItem(name: "since", value: String(since))])
    }

    static func substitutes(exerciseId: String, profileId: UUID?) -> Endpoint {
        let encoded = exerciseId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? exerciseId
        var q: [URLQueryItem] = []
        if let profileId { q.append(URLQueryItem(name: "profile", value: profileId.wireString)) }
        return Endpoint(method: .get, path: "/v1/exercises/\(encoded)/substitutes", query: q)
    }

    static func hevyPreview(csv: Data) -> Endpoint {
        Endpoint(method: .post, path: "/v1/import/hevy/preview", body: csv, contentType: "text/csv")
    }

    static func hevyCommit(_ body: HevyCommitBody) -> Endpoint {
        Endpoint(method: .post, path: "/v1/import/hevy/commit", body: json(body), contentType: "application/json")
    }
}
```

- [ ] **Step 4: Implement the token store and the client**

Create `ios/Eddy/Core/Auth/Keychain.swift`:

```swift
import Foundation
import Security
import Synchronization

/// Persists the session. Implementations must be thread-safe.
protocol TokenStore: Sendable {
    func load() -> AuthTokens?
    func save(_ tokens: AuthTokens)
    func clear()
}

/// Stores the session as one JSON item in the Keychain (generic password).
struct KeychainTokenStore: TokenStore {
    var service = "au.eddy.app.session"
    var account = "default"

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func load() -> AuthTokens? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AuthTokens.self, from: data)
    }

    func save(_ tokens: AuthTokens) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

/// Used by tests and by the UI-testing launch mode.
final class InMemoryTokenStore: TokenStore {
    private let value: Mutex<AuthTokens?>
    init(_ initial: AuthTokens? = nil) { value = Mutex(initial) }
    func load() -> AuthTokens? { value.withLock { $0 } }
    func save(_ tokens: AuthTokens) { value.withLock { $0 = tokens } }
    func clear() { value.withLock { $0 = nil } }
}
```

Create `ios/Eddy/Core/API/APIClient.swift`:

```swift
import Foundation

/// REST client for /v1. Adds the bearer token, refreshes once on 401 (coalescing
/// concurrent refreshes), retries the original request, and maps errors to APIError.
actor APIClient {
    let baseURL: URL
    private let session: URLSession
    private let tokens: any TokenStore
    private let onSessionExpired: @Sendable () async -> Void
    private var refreshTask: Task<AuthTokens, Error>?

    init(baseURL: URL, session: URLSession = .shared, tokens: any TokenStore,
         onSessionExpired: @escaping @Sendable () async -> Void = {}) {
        self.baseURL = baseURL
        self.session = session
        self.tokens = tokens
        self.onSessionExpired = onSessionExpired
    }

    /// Sends a request and decodes a JSON response.
    func send<T: Decodable & Sendable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        let data = try await sendData(endpoint)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    /// Sends a request and returns the raw body of a 2xx response.
    func sendData(_ endpoint: Endpoint) async throws -> Data {
        let (data, status) = try await perform(endpoint, accessToken: endpoint.requiresAuth ? tokens.load()?.accessToken : nil)
        if status == 401 && endpoint.requiresAuth {
            let fresh: AuthTokens
            do {
                fresh = try await refreshedTokens()
            } catch let error as APIError where !Self.sessionIsDead(error) {
                throw error   // offline or 5xx: keep the session and let the caller retry later
            } catch {
                tokens.clear()
                await onSessionExpired()
                throw APIError.unauthorized
            }
            let (retryData, retryStatus) = try await perform(endpoint, accessToken: fresh.accessToken)
            if retryStatus == 401 {
                tokens.clear()
                await onSessionExpired()
                throw APIError.unauthorized
            }
            return try check(retryData, status: retryStatus)
        }
        return try check(data, status: status)
    }

    /// A refresh that fails with 400/401/403 (or no refresh token) means the user must sign in again.
    static func sessionIsDead(_ error: APIError) -> Bool {
        switch error {
        case .unauthorized: true
        case .server(let status, _, _): [400, 401, 403].contains(status)
        case .transport, .decoding: false
        }
    }

    // MARK: - Private

    private func refreshedTokens() async throws -> AuthTokens {
        if let refreshTask { return try await refreshTask.value }
        guard let refreshToken = tokens.load()?.refreshToken else { throw APIError.unauthorized }
        let task = Task { () throws -> AuthTokens in
            let (data, status) = try await self.perform(Endpoints.authRefresh(refreshToken: refreshToken), accessToken: nil)
            let body = try self.check(data, status: status)
            let fresh = try JSONDecoder().decode(AuthTokens.self, from: body)
            self.tokens.save(fresh)
            return fresh
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func perform(_ endpoint: Endpoint, accessToken: String?) async throws -> (Data, Int) {
        var components = URLComponents(url: baseURL.appending(path: endpoint.path), resolvingAgainstBaseURL: false)!
        if !endpoint.query.isEmpty { components.queryItems = endpoint.query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let contentType = endpoint.contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    private nonisolated func check(_ data: Data, status: Int) throws -> Data {
        if (200..<300).contains(status) { return data }
        if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
            throw APIError.server(status: status, code: body.error.code, message: body.error.message)
        }
        throw APIError.server(status: status, code: "http_\(status)", message: HTTPURLResponse.localizedString(forStatusCode: status))
    }
}

// MARK: - Typed calls used by features

/// The sync transport, abstracted so SyncEngine tests can fake the server.
protocol SyncAPI: Sendable {
    func sync(_ request: SyncRequest) async throws -> SyncResponse
}

protocol ReferenceAPI: Sendable {
    func reference(since: Int) async throws -> ReferencePayload
}

protocol SubstitutesAPI: Sendable {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO]
}

protocol HevyImportAPI: Sendable {
    func hevyPreview(csv: Data) async throws -> HevyPreview
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult
}

protocol AuthAPI: Sendable {
    func signInWithApple(identityToken: String, email: String?) async throws -> AuthTokens
    func devSignIn(appleSub: String) async throws -> AuthTokens
}

extension APIClient: SyncAPI, ReferenceAPI, SubstitutesAPI, HevyImportAPI, AuthAPI {
    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        try await send(Endpoints.sync(request))
    }
    func reference(since: Int) async throws -> ReferencePayload {
        try await send(Endpoints.reference(since: since))
    }
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] {
        try await send(Endpoints.substitutes(exerciseId: exerciseId, profileId: profileId), as: SubstitutesResponse.self).substitutes
    }
    func hevyPreview(csv: Data) async throws -> HevyPreview {
        try await send(Endpoints.hevyPreview(csv: csv))
    }
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult {
        try await send(Endpoints.hevyCommit(body))
    }
    func signInWithApple(identityToken: String, email: String?) async throws -> AuthTokens {
        try await send(Endpoints.authApple(identityToken: identityToken, email: email))
    }
    func devSignIn(appleSub: String) async throws -> AuthTokens {
        try await send(Endpoints.authDev(appleSub: appleSub))
    }
}
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/APIClientTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 7 tests in 1 suite passed`.

- [ ] **Step 6: Commit**

```bash
git add ios/Eddy/Core/API ios/Eddy/Core/Auth/Keychain.swift ios/EddyTests/MockURLProtocol.swift ios/EddyTests/APIClientTests.swift
git commit -m "feat(ios): APIClient with single-flight refresh on 401 and Keychain token store"
```

---

### Task 10: SyncEngine (push dirty → pull pages → cursor)

**Files:**
- Create: `ios/Eddy/Core/Sync/SyncEngine.swift`
- Test: `ios/EddyTests/SyncEngineTests.swift`

**Interfaces:**
- Consumes: `SyncAPI`, `SyncRequest`, `SyncResponse`, `SyncChange`, `SyncRejection` (Task 9); `SyncRecord`, `SyncRegistry` (Tasks 5, 8); `Workout`, `WorkoutExercise`, `WorkoutSet` (Task 8).
- Produces:
  - `struct SyncReport: Equatable { pushed; pulled; rejected: [SyncRejection]; cursor }`.
  - `@MainActor final class SyncEngine { static let cursorKey = "eddy.sync.cursor"; static let pushBatchSize = 500; init(context: ModelContext, api: any SyncAPI, defaults: UserDefaults = .standard, types: [any SyncRecord.Type] = SyncRegistry.types); var cursor: Int; @discardableResult func sync() async throws -> SyncReport; func syncQuietly() async; private(set) var lastReport; private(set) var lastError }`.
  - Behaviour: collects dirty rows in registry order (parents first), skipping the live workout; sends batches of ≤ 500 (always at least one request so it always pulls); after each response marks accepted rows clean **only if they were not edited meanwhile**; rejected rows stay dirty; applies pulled rows through `apply(row:in:)` (ignoring tables from later milestones); saves once per page; stores `cursor` after each page; then pulls while `has_more`. Concurrent `sync()` calls share one run.
  - `enum LiveWorkoutHoldback { @MainActor static func heldIds(in:) throws -> Set<String> }` (wire ids of every `endedAt == nil` workout, its exercises and their sets).
  - Test fakes in the test file: `FakeSyncAPI(responses:)` (records `requests`), `FailingSyncAPI`, `EditingSyncAPI`.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/SyncEngineTests.swift`:

```swift
import Foundation
import SwiftData
import Synchronization
import Testing
@testable import Eddy

@MainActor
struct SyncEngineTests {
    func response(cursor: Int, hasMore: Bool = false, changes: [SyncChange] = [], rejected: [SyncRejection] = []) -> SyncResponse {
        SyncResponse(cursor: cursor, hasMore: hasMore, changes: changes, rejected: rejected)
    }

    @Test func pushesDirtyRowsThenPullsAllPagesAndSavesCursor() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let folder = RoutineFolder(name: "Push", createdAt: t0, updatedAt: t0)
        context.insert(folder)
        try context.save()

        let remoteId = UUIDv7.make()
        let remote: Row = ["id": .string(remoteId.wireString), "name": .string("Legs"), "sort": .number(1),
                           "created_at": .string(iso(t0)), "updated_at": .string(iso(t0)), "deleted_at": .null,
                           "server_seq": .number(11)]
        let api = FakeSyncAPI(responses: [
            response(cursor: 10, hasMore: true, changes: [SyncChange(table: "routine_folders", row: folder.toRow())]),
            response(cursor: 11, changes: [SyncChange(table: "routine_folders", row: remote)]),
        ])
        let engine = SyncEngine(context: context, api: api, defaults: defaults)
        let report = try await engine.sync()

        #expect(api.requests.count == 2)
        #expect(api.requests[0].cursor == 0)
        #expect(api.requests[0].changes.map(\.table) == ["routine_folders"])
        #expect(api.requests[1].cursor == 10)
        #expect(api.requests[1].changes.isEmpty)
        #expect(report.pushed == 1)
        #expect(report.pulled == 2)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 11)
        #expect(folder.needsSync == false)
        #expect(try RoutineFolder.find(id: remoteId, in: context)?.name == "Legs")
    }

    @Test func pushesInBatchesOf500() async throws {
        let context = try makeContext()
        for i in 0..<1_201 { context.insert(RoutineFolder(name: "F\(i)", createdAt: t0, updatedAt: t0)) }
        try context.save()
        let api = FakeSyncAPI(responses: [response(cursor: 1), response(cursor: 2), response(cursor: 3)])
        let engine = SyncEngine(context: context, api: api, defaults: makeDefaults())
        let report = try await engine.sync()
        #expect(api.requests.map(\.changes.count) == [500, 500, 201])
        #expect(report.pushed == 1_201)
        #expect(try RoutineFolder.fetchDirty(in: context).isEmpty)
    }

    @Test func rejectedRowsStayInOutbox() async throws {
        let context = try makeContext()
        let ok = RoutineFolder(name: "OK", createdAt: t0, updatedAt: t0)
        let bad = RoutineFolder(name: "Bad", createdAt: t0, updatedAt: t0)
        context.insert(ok); context.insert(bad)
        try context.save()
        let api = FakeSyncAPI(responses: [response(cursor: 1, rejected: [SyncRejection(table: "routine_folders", id: bad.syncId, reason: "forbidden")])])
        let report = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(ok.needsSync == false)
        #expect(bad.needsSync == true)
        #expect(report.rejected.map(\.id) == [bad.syncId])
        #expect(report.pushed == 1)
    }

    @Test func holdsBackInProgressWorkout() async throws {
        let context = try makeContext()
        let live = Workout(name: "Live", startedAt: t0)
        let wex = WorkoutExercise(workoutId: live.id, exerciseId: "pushups", sort: 0)
        let set = WorkoutSet(workoutExerciseId: wex.id, sort: 0, reps: 10)
        let done = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(60))
        context.insert(live); context.insert(wex); context.insert(set); context.insert(done)
        try context.save()

        let api = FakeSyncAPI(responses: [response(cursor: 1)])
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        let pushedIds = api.requests[0].changes.compactMap { $0.row.string("id") }
        #expect(pushedIds == [done.syncId])
        #expect(live.needsSync && wex.needsSync && set.needsSync)
    }

    @Test func pushOrderIsParentsFirst() async throws {
        let context = try makeContext()
        let w = Workout(name: "Done", startedAt: t0, endedAt: t0.addingTimeInterval(60))
        let e = WorkoutExercise(workoutId: w.id, exerciseId: "pushups", sort: 0)
        let s = WorkoutSet(workoutExerciseId: e.id, sort: 0, reps: 10)
        context.insert(s); context.insert(e); context.insert(w)
        try context.save()
        let api = FakeSyncAPI(responses: [response(cursor: 1)])
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(api.requests[0].changes.map(\.table) == ["workouts", "workout_exercises", "sets"])
    }

    @Test func editDuringFlightStaysDirty() async throws {
        let context = try makeContext()
        let folder = RoutineFolder(name: "A", createdAt: t0, updatedAt: t0)
        context.insert(folder)
        try context.save()
        let api = EditingSyncAPI { folder.touch(at: t0.addingTimeInterval(5)) }
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(folder.needsSync)
    }

    @Test func offlineLeavesEverythingDirtyAndCursorUnchanged() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        defaults.set(4, forKey: SyncEngine.cursorKey)
        let folder = RoutineFolder(name: "A", createdAt: t0, updatedAt: t0)
        context.insert(folder)
        try context.save()
        let engine = SyncEngine(context: context, api: FailingSyncAPI(), defaults: defaults)
        await #expect(throws: APIError.transport("offline")) { try await engine.sync() }
        #expect(folder.needsSync)
        #expect(defaults.integer(forKey: SyncEngine.cursorKey) == 4)
    }

    @Test func ignoresTablesFromLaterMilestones() async throws {
        let context = try makeContext()
        let api = FakeSyncAPI(responses: [response(cursor: 3, changes: [SyncChange(table: "planned_workouts", row: ["id": .string("x")])])])
        let report = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(report.pulled == 0)
        #expect(report.cursor == 3)
    }

    @Test func pulledTombstoneIsApplied() async throws {
        let context = try makeContext()
        let folder = RoutineFolder(name: "A", createdAt: t0, updatedAt: t0, needsSync: false)
        context.insert(folder)
        try context.save()
        var row = folder.toRow()
        row["deleted_at"] = .string(iso(t0.addingTimeInterval(9)))
        row["updated_at"] = .string(iso(t0.addingTimeInterval(9)))
        let api = FakeSyncAPI(responses: [response(cursor: 2, changes: [SyncChange(table: "routine_folders", row: row)])])
        _ = try await SyncEngine(context: context, api: api, defaults: makeDefaults()).sync()
        #expect(folder.isDeleted)
        #expect(folder.needsSync == false)
    }
}

/// Mutates local data while the request is "on the wire".
@MainActor
final class EditingSyncAPI: SyncAPI {
    let edit: @MainActor () -> Void
    init(edit: @escaping @MainActor () -> Void) { self.edit = edit }
    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        edit()
        return SyncResponse(cursor: 1, hasMore: false, changes: [], rejected: [])
    }
}

// MARK: - Fakes

/// Scripted /v1/sync server: returns queued responses and records requests.
final class FakeSyncAPI: SyncAPI {
    private let state = Mutex<(requests: [SyncRequest], responses: [SyncResponse])>(([], []))

    init(responses: [SyncResponse]) { state.withLock { $0.responses = responses } }

    var requests: [SyncRequest] { state.withLock { $0.requests } }

    func sync(_ request: SyncRequest) async throws -> SyncResponse {
        try state.withLock { s in
            s.requests.append(request)
            guard !s.responses.isEmpty else { throw APIError.transport("no scripted response") }
            return s.responses.removeFirst()
        }
    }
}

struct FailingSyncAPI: SyncAPI {
    func sync(_ request: SyncRequest) async throws -> SyncResponse { throw APIError.transport("offline") }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/SyncEngineTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'SyncEngine' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Sync/SyncEngine.swift`:

```swift
import Foundation
import SwiftData

/// Outcome of one sync run.
struct SyncReport: Equatable, Sendable {
    var pushed = 0
    var pulled = 0
    var rejected: [SyncRejection] = []
    var cursor = 0
}

/// Client sync loop (contracts §5): push dirty rows in batches of ≤500, pull pages while
/// `has_more`, persist the cursor in UserDefaults `eddy.sync.cursor`.
@MainActor
final class SyncEngine {
    static let cursorKey = "eddy.sync.cursor"
    static let pushBatchSize = 500

    private let context: ModelContext
    private let api: any SyncAPI
    private let defaults: UserDefaults
    private let types: [any SyncRecord.Type]
    private var inFlight: Task<SyncReport, Error>?

    private(set) var lastReport: SyncReport?
    private(set) var lastError: Error?

    init(context: ModelContext, api: any SyncAPI, defaults: UserDefaults = .standard,
         types: [any SyncRecord.Type] = SyncRegistry.types) {
        self.context = context
        self.api = api
        self.defaults = defaults
        self.types = types
    }

    var cursor: Int {
        get { defaults.integer(forKey: Self.cursorKey) }
        set { defaults.set(newValue, forKey: Self.cursorKey) }
    }

    /// Runs one sync. Concurrent callers share the in-flight run.
    @discardableResult
    func sync() async throws -> SyncReport {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await self.run() }
        inFlight = task
        defer { inFlight = nil }
        do {
            let report = try await task.value
            lastReport = report
            lastError = nil
            return report
        } catch {
            lastError = error
            throw error
        }
    }

    /// Sync and swallow errors (for fire-and-forget triggers such as app foreground).
    func syncQuietly() async {
        _ = try? await sync()
    }

    // MARK: - Loop

    private func run() async throws -> SyncReport {
        var report = SyncReport()
        let outbox = try collectOutbox()
        let batches = stride(from: 0, to: outbox.count, by: Self.pushBatchSize).map {
            Array(outbox[$0..<min($0 + Self.pushBatchSize, outbox.count)])
        }

        var hasMore = true
        // At least one request, even with nothing to push, so we always pull.
        for batch in (batches.isEmpty ? [[]] : batches) {
            let response = try await api.sync(SyncRequest(cursor: cursor, changes: batch.map(\.change)))
            try markPushed(batch, rejected: response.rejected)
            report.pushed += batch.count - response.rejected.count
            report.rejected += response.rejected
            report.pulled += try applyPage(response)
            hasMore = response.hasMore
        }
        while hasMore {
            let response = try await api.sync(SyncRequest(cursor: cursor, changes: []))
            report.pulled += try applyPage(response)
            hasMore = response.hasMore
        }
        report.cursor = cursor
        return report
    }

    // MARK: - Push

    private struct Pending {
        let record: any SyncRecord
        let updatedAt: Date
        let change: SyncChange
    }

    private func collectOutbox() throws -> [Pending] {
        let held = try LiveWorkoutHoldback.heldIds(in: context)
        var out: [Pending] = []
        for type in types {
            for record in try type.fetchDirty(in: context) where !held.contains(record.syncId) {
                out.append(Pending(record: record, updatedAt: record.updatedAt,
                                   change: SyncChange(table: type.tableName, row: record.toRow())))
            }
        }
        return out
    }

    /// Accepted rows become clean unless they were edited while the request was in flight.
    private func markPushed(_ batch: [Pending], rejected: [SyncRejection]) throws {
        let rejectedKeys = Set(rejected.map { "\($0.table)/\($0.id)" })
        for p in batch where !rejectedKeys.contains("\(p.change.table)/\(p.record.syncId)") {
            if p.record.updatedAt == p.updatedAt { p.record.needsSync = false }
        }
        try context.save()
    }

    // MARK: - Pull

    private func applyPage(_ response: SyncResponse) throws -> Int {
        var applied = 0
        for change in response.changes {
            guard let type = types.first(where: { $0.tableName == change.table }) else {
                continue   // a table from a newer milestone: ignore
            }
            try type.apply(row: change.row, in: context)
            applied += 1
        }
        try context.save()
        if response.cursor > cursor { cursor = response.cursor }
        return applied
    }
}

/// In-progress workouts are local-only until finished (spec §6). This finds the wire ids
/// of the active workout, its exercises and their sets so the outbox can skip them.
enum LiveWorkoutHoldback {
    @MainActor
    static func heldIds(in context: ModelContext) throws -> Set<String> {
        let active = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil }))
        var ids = Set<String>()
        for w in active {
            ids.insert(w.syncId)
            let wid = w.id
            let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(predicate: #Predicate { $0.workoutId == wid }))
            for e in wexes {
                ids.insert(e.syncId)
                let eid = e.id
                let sets = try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.workoutExerciseId == eid }))
                ids.formUnion(sets.map(\.syncId))
            }
        }
        return ids
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/SyncEngineTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 9 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Sync/SyncEngine.swift ios/EddyTests/SyncEngineTests.swift
git commit -m "feat(ios): SyncEngine with batched push, paged pull and live-workout holdback"
```

---

### Task 11: AuthManager (Sign in with Apple, Debug dev sign-in)

**Files:**
- Create: `ios/Eddy/Core/Auth/AuthManager.swift`
- Test: `ios/EddyTests/AuthManagerTests.swift`

**Interfaces:**
- Consumes: `AuthAPI`, `AuthTokens`, `APIClient` (Task 9); `TokenStore`, `KeychainTokenStore`, `InMemoryTokenStore` (Task 9).
- Produces: `@MainActor @Observable final class AuthManager { enum State: Equatable { signedOut, signedIn(userId: UUID) }; private(set) var state; private(set) var lastError: String?; init(api: any AuthAPI, tokens: any TokenStore); var userId: UUID?; func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) async; func signInWithApple(identityToken: String, email: String?) async; func devSignIn(appleSub: String = "dev-user") async; func signOut(); func sessionExpired() }`. It restores the signed-in state from the token store at init. A cancelled Apple sheet is not an error.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/AuthManagerTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

@MainActor
struct AuthManagerTests {
    let base = URL(string: "http://localhost:8787")!
    let userId = "0192a000-0000-7000-8000-00000000000a"

    @Test func devSignInStoresTokensAndSignsIn() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { request, body in
            #expect(request.url?.path == "/v1/auth/dev")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent?["apple_sub"] == "dev-user")
            return (200, tokensJSON(access: "A", refresh: "R", userId: "0192a000-0000-7000-8000-00000000000a"))
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        #expect(auth.state == .signedOut)
        await auth.devSignIn()
        #expect(auth.userId?.wireString == userId)
        #expect(tokens.load()?.accessToken == "A")
        #expect(auth.lastError == nil)
    }

    @Test func appleSignInPostsIdentityToken() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { request, body in
            #expect(request.url?.path == "/v1/auth/apple")
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: String]
            #expect(sent?["identity_token"] == "jwt")
            #expect(sent?["email"] == "a@b.c")
            return (200, tokensJSON(access: "A", refresh: "R", userId: "0192a000-0000-7000-8000-00000000000a"))
        }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        await auth.signInWithApple(identityToken: "jwt", email: "a@b.c")
        #expect(auth.userId != nil)
    }

    @Test func failedSignInReportsErrorAndStaysSignedOut() async throws {
        let tokens = InMemoryTokenStore()
        let session = MockURLProtocol.session { _, _ in (404, json(["error": ["code": "not_found", "message": "Not Found"]])) }
        let auth = AuthManager(api: APIClient(baseURL: base, session: session, tokens: tokens), tokens: tokens)
        await auth.devSignIn()
        #expect(auth.state == .signedOut)
        #expect(auth.lastError != nil)
    }

    @Test func restoresSessionFromStoreAndSignsOut() {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId))
        let auth = AuthManager(api: APIClient(baseURL: base, tokens: tokens), tokens: tokens)
        #expect(auth.userId?.wireString == userId)
        auth.signOut()
        #expect(auth.state == .signedOut)
        #expect(tokens.load() == nil)
    }

    @Test func sessionExpiredSignsOutWithMessage() {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId))
        let auth = AuthManager(api: APIClient(baseURL: base, tokens: tokens), tokens: tokens)
        auth.sessionExpired()
        #expect(auth.state == .signedOut)
        #expect(auth.lastError?.contains("expired") == true)
    }

    @Test func keychainStoreRoundTrips() {
        let store = KeychainTokenStore(service: "au.eddy.app.tests.\(UUID().uuidString)")
        #expect(store.load() == nil)
        let t = AuthTokens(accessToken: "A", refreshToken: "R", expiresIn: 900, userId: userId)
        store.save(t)
        #expect(store.load() == t)
        store.save(AuthTokens(accessToken: "B", refreshToken: "R2", expiresIn: 900, userId: userId))
        #expect(store.load()?.accessToken == "B")
        store.clear()
        #expect(store.load() == nil)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/AuthManagerTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'AuthManager' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Auth/AuthManager.swift`:

```swift
import AuthenticationServices
import Foundation
import Observation

/// Owns the signed-in state. Tokens live in a TokenStore (Keychain in the app).
@MainActor
@Observable
final class AuthManager {
    enum State: Equatable {
        case signedOut
        case signedIn(userId: UUID)
    }

    private(set) var state: State
    private(set) var lastError: String?
    private let api: any AuthAPI
    private let tokens: any TokenStore

    init(api: any AuthAPI, tokens: any TokenStore) {
        self.api = api
        self.tokens = tokens
        if let stored = tokens.load(), let id = UUID(uuidString: stored.userId) {
            state = .signedIn(userId: id)
        } else {
            state = .signedOut
        }
    }

    var userId: UUID? {
        if case .signedIn(let id) = state { return id }
        return nil
    }

    /// Handles the result of `SignInWithAppleButton`.
    func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { lastError = error.localizedDescription }
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let token = String(data: tokenData, encoding: .utf8) else {
                lastError = "Apple did not return an identity token."
                return
            }
            await signInWithApple(identityToken: token, email: credential.email)
        }
    }

    func signInWithApple(identityToken: String, email: String?) async {
        await complete { try await self.api.signInWithApple(identityToken: identityToken, email: email) }
    }

    /// Debug builds only: POST /v1/auth/dev (the backend returns 404 unless DEV_AUTH=1).
    func devSignIn(appleSub: String = "dev-user") async {
        await complete { try await self.api.devSignIn(appleSub: appleSub) }
    }

    func signOut() {
        tokens.clear()
        state = .signedOut
    }

    /// Called by APIClient when a refresh fails: the session is gone.
    func sessionExpired() {
        tokens.clear()
        state = .signedOut
        lastError = "Your session expired. Please sign in again."
    }

    private func complete(_ call: () async throws -> AuthTokens) async {
        do {
            let t = try await call()
            guard let id = UUID(uuidString: t.userId) else {
                lastError = "The server returned an invalid user id."
                return
            }
            tokens.save(t)
            lastError = nil
            state = .signedIn(userId: id)
        } catch {
            lastError = String(describing: error)
        }
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/AuthManagerTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 6 tests in 1 suite passed` (this includes the real Keychain round trip on the simulator).

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Auth/AuthManager.swift ios/EddyTests/AuthManagerTests.swift
git commit -m "feat(ios): AuthManager with Sign in with Apple and dev sign-in"
```

---

### Task 12: ReferenceLoader (bundled first, then /v1/reference delta)

**Files:**
- Create: `ios/Eddy/Core/Reference/ReferenceLoader.swift`
- Test: `ios/EddyTests/ReferenceLoaderTests.swift`

**Interfaces:**
- Consumes: `ReferenceAPI`, `ReferencePayload` (Task 9); `Muscle.upsert`, `Exercise.upsertReference` (Task 5).
- Produces: `@MainActor final class ReferenceLoader { static let versionKey = "eddy.reference.version"; init(context:api: (any ReferenceAPI)?, defaults: UserDefaults = .standard, bundled: @escaping () throws -> Data = ReferenceLoader.bundledReferenceData); var version: Int?; @discardableResult func loadBundledIfNeeded() throws -> Bool; @discardableResult func refresh() async throws -> Int; nonisolated static func bundledReferenceData() throws -> Data }`. Reference rows are never dirty and never enter the outbox.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/ReferenceLoaderTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

struct FakeReferenceAPI: ReferenceAPI {
    let payload: Data
    func reference(since: Int) async throws -> ReferencePayload {
        try JSONDecoder().decode(ReferencePayload.self, from: payload)
    }
}

@MainActor
struct ReferenceLoaderTests {
    static let bundled = json([
        "version": 2,
        "muscles": [["id": "chest", "name": "Chest", "region": "upper", "musclemap_ids": [], "tau_h": 30,
                     "capacity_c": 8, "weekly_target_min": 10, "weekly_target_max": 20, "ref_version": 2]],
        "exercises": [["id": "pushups", "user_id": NSNull(), "name": "Pushups", "source": "free-exercise-db",
                       "category": "calisthenics", "equipment": [], "instructions": ["Push."],
                       "tracking_type": "bodyweight_reps", "bw_factor": 0.64, "eccentric_heavy": false,
                       "straight_arm": false, "muscles": [["muscle_id": "chest", "role": "primary"]], "media": [],
                       "aliases": ["push-up"], "ref_version": 2, "created_at": "2026-09-30T00:00:00.000Z",
                       "updated_at": "2026-09-30T00:00:00.000Z", "deleted_at": NSNull()]],
        "skills": [], "skill_steps": [], "skill_step_prereqs": [], "foods": [],
    ])

    @Test func loadsBundledOnFirstLaunchOnly() throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let loader = ReferenceLoader(context: context, api: nil, defaults: defaults, bundled: { Self.bundled })
        #expect(try loader.loadBundledIfNeeded() == true)
        #expect(loader.version == 2)
        #expect(try context.fetch(FetchDescriptor<Exercise>()).map(\.name) == ["Pushups"])
        #expect(try loader.loadBundledIfNeeded() == false)
    }

    @Test func appliesServerDeltaAndBumpsVersion() async throws {
        let context = try makeContext()
        let defaults = makeDefaults()
        let delta = json(["version": 3, "muscles": [],
                          "exercises": [["id": "pushups", "name": "Push-up", "source": "free-exercise-db",
                                         "category": "calisthenics", "equipment": [], "instructions": [],
                                         "tracking_type": "bodyweight_reps", "muscles": [["muscle_id": "chest", "role": "primary"]],
                                         "media": [], "aliases": [], "created_at": "2026-09-30T00:00:00.000Z",
                                         "updated_at": "2026-10-01T00:00:00.000Z", "deleted_at": NSNull()]]])
        let loader = ReferenceLoader(context: context, api: FakeReferenceAPI(payload: delta), defaults: defaults,
                                     bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try await loader.refresh() == 3)
        #expect(try Exercise.find(id: "pushups", in: context)?.name == "Push-up")
    }

    @Test func upToDateResponseChangesNothing() async throws {
        let context = try makeContext()
        let loader = ReferenceLoader(context: context, api: FakeReferenceAPI(payload: json(["version": 2])),
                                     defaults: makeDefaults(), bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try await loader.refresh() == 2)
        #expect(try context.fetch(FetchDescriptor<Exercise>()).count == 1)
    }

    @Test func referenceRowsDoNotEnterTheOutbox() throws {
        let context = try makeContext()
        let loader = ReferenceLoader(context: context, api: nil, defaults: makeDefaults(), bundled: { Self.bundled })
        try loader.loadBundledIfNeeded()
        #expect(try Exercise.fetchDirty(in: context).isEmpty)
    }

    @Test func appBundleShipsAReferenceFile() throws {
        let data = try ReferenceLoader.bundledReferenceData()
        let payload = try JSONDecoder().decode(ReferencePayload.self, from: data)
        #expect(payload.version >= 0)
        #expect(!(payload.exercises ?? []).isEmpty)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/ReferenceLoaderTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'ReferenceLoader' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Core/Reference/ReferenceLoader.swift`:

```swift
import Foundation
import SwiftData

/// Loads reference data (muscles, exercises): the bundled reference.json on first launch
/// (so the library works offline), then deltas from GET /v1/reference?since=<version>.
@MainActor
final class ReferenceLoader {
    static let versionKey = "eddy.reference.version"

    private let context: ModelContext
    private let api: (any ReferenceAPI)?
    private let defaults: UserDefaults
    private let bundled: () throws -> Data

    init(context: ModelContext, api: (any ReferenceAPI)?, defaults: UserDefaults = .standard,
         bundled: @escaping () throws -> Data = ReferenceLoader.bundledReferenceData) {
        self.context = context
        self.api = api
        self.defaults = defaults
        self.bundled = bundled
    }

    /// The reference version currently loaded, or nil if nothing has been loaded yet.
    var version: Int? {
        get { defaults.object(forKey: Self.versionKey) as? Int }
        set { defaults.set(newValue, forKey: Self.versionKey) }
    }

    /// Imports the bundled file if it is newer than what is loaded. Returns true if it imported.
    @discardableResult
    func loadBundledIfNeeded() throws -> Bool {
        let payload = try JSONDecoder().decode(ReferencePayload.self, from: bundled())
        if let version, version >= payload.version { return false }
        try apply(payload)
        return true
    }

    /// Fetches and applies the server delta. Returns the new version.
    @discardableResult
    func refresh() async throws -> Int {
        guard let api else { return version ?? 0 }
        let payload = try await api.reference(since: version ?? 0)
        if payload.version > (version ?? 0) || payload.muscles != nil || payload.exercises != nil {
            try apply(payload)
        }
        return version ?? 0
    }

    private func apply(_ payload: ReferencePayload) throws {
        if let muscles = payload.muscles { try Muscle.upsert(rows: muscles, in: context) }
        if let exercises = payload.exercises { try Exercise.upsertReference(rows: exercises, in: context) }
        try context.save()
        version = max(version ?? 0, payload.version)
    }

    nonisolated static func bundledReferenceData() throws -> Data {
        guard let url = Bundle.main.url(forResource: "reference", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/ReferenceLoaderTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 5 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Core/Reference ios/EddyTests/ReferenceLoaderTests.swift
git commit -m "feat(ios): ReferenceLoader for bundled and delta reference data"
```

---

### Task 13: Previous performance lookup

**Files:**
- Create: `ios/Eddy/Features/Workout/PreviousPerformance.swift`
- Test: `ios/EddyTests/PreviousPerformanceTests.swift`

**Interfaces:**
- Consumes: `Workout`, `WorkoutExercise`, `WorkoutSet` (Task 8); `UnitFormatter` (Task 2); `TrackingType`, `SetType`, `SetSide` (Task 3).
- Produces:
  - `struct SetSnapshot: Equatable, Sendable { type; side; weightKg; addedKg; assistKg; reps; holdS; durationS; distanceM; rir; init(…all optional…); init(_ s: WorkoutSet) }`.
  - `enum PreviousPerformance { @MainActor static func lastSets(exerciseId: String, excludingWorkoutId: UUID?, in:) throws -> [SetSnapshot]; static func match(previous: [SetSnapshot], type: SetType, index: Int) -> SetSnapshot?; static func describe(_: SetSnapshot, tracking: TrackingType, formatter: UnitFormatter) -> String }`. `lastSets` returns the completed sets from the most recent **finished** workout that logged the exercise. `match` pairs warm-ups with warm-ups and every other type with the non-warm-up sets, by position (Hevy behaviour).

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/PreviousPerformanceTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct PreviousPerformanceTests {
    @Test func findsMostRecentFinishedWorkoutExcludingLive() throws {
        let context = try makeContext()
        func log(_ name: String, at start: Date, ended: Bool, weights: [Double]) -> Workout {
            let w = Workout(name: name, startedAt: start, endedAt: ended ? start.addingTimeInterval(3600) : nil)
            let e = WorkoutExercise(workoutId: w.id, exerciseId: "bench", sort: 0)
            context.insert(w); context.insert(e)
            for (i, kg) in weights.enumerated() {
                context.insert(WorkoutSet(workoutExerciseId: e.id, sort: i, weightKg: kg, reps: 8, completedAt: start))
            }
            return w
        }
        _ = log("old", at: t0, ended: true, weights: [50])
        _ = log("recent", at: t0.addingTimeInterval(86_400), ended: true, weights: [60, 62.5])
        let live = log("live", at: t0.addingTimeInterval(2 * 86_400), ended: false, weights: [70])
        try context.save()

        let prev = try PreviousPerformance.lastSets(exerciseId: "bench", excludingWorkoutId: live.id, in: context)
        #expect(prev.map(\.weightKg) == [60, 62.5])
        #expect(try PreviousPerformance.lastSets(exerciseId: "squat", excludingWorkoutId: nil, in: context).isEmpty)
    }

    @Test func matchesWarmupsAndWorkingSetsSeparately() {
        let prev = [SetSnapshot(type: .warmup, weightKg: 20), SetSnapshot(type: .normal, weightKg: 60),
                    SetSnapshot(type: .failure, weightKg: 62.5)]
        #expect(PreviousPerformance.match(previous: prev, type: .warmup, index: 0)?.weightKg == 20)
        #expect(PreviousPerformance.match(previous: prev, type: .normal, index: 0)?.weightKg == 60)
        #expect(PreviousPerformance.match(previous: prev, type: .drop, index: 1)?.weightKg == 62.5)
        #expect(PreviousPerformance.match(previous: prev, type: .normal, index: 2) == nil)
    }

    @Test func describesEveryTrackingType() {
        let kg = UnitFormatter(system: .metric)
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 60, reps: 8, rir: 2), tracking: .weightReps, formatter: kg) == "60 kg × 8 @2")
        #expect(PreviousPerformance.describe(SetSnapshot(addedKg: 10, reps: 5), tracking: .bodyweightReps, formatter: kg) == "+10 kg × 5")
        #expect(PreviousPerformance.describe(SetSnapshot(assistKg: 16, reps: 6, rir: 5), tracking: .bodyweightReps, formatter: kg) == "−16 kg × 6 @5+")
        #expect(PreviousPerformance.describe(SetSnapshot(reps: 12), tracking: .bodyweightReps, formatter: kg) == "BW × 12")
        #expect(PreviousPerformance.describe(SetSnapshot(side: .left, holdS: 45), tracking: .holdPerSide, formatter: kg) == "L 45s")
        #expect(PreviousPerformance.describe(SetSnapshot(durationS: 1500, distanceM: 5000), tracking: .distanceDuration, formatter: kg) == "5.00 km · 25:00")
        #expect(PreviousPerformance.describe(SetSnapshot(weightKg: 100, reps: 5), tracking: .weightReps,
                                             formatter: UnitFormatter(system: .imperial)) == "220.5 lb × 5")
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/PreviousPerformanceTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'PreviousPerformance' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Features/Workout/PreviousPerformance.swift`:

```swift
import Foundation
import SwiftData

/// A value copy of a logged set, used for "previous" hints and summaries.
struct SetSnapshot: Equatable, Sendable {
    var type: SetType = .normal
    var side: SetSide?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var reps: Int?
    var holdS: Double?
    var durationS: Double?
    var distanceM: Double?
    var rir: Int?

    init(type: SetType = .normal, side: SetSide? = nil, weightKg: Double? = nil, addedKg: Double? = nil,
         assistKg: Double? = nil, reps: Int? = nil, holdS: Double? = nil, durationS: Double? = nil,
         distanceM: Double? = nil, rir: Int? = nil) {
        self.type = type; self.side = side; self.weightKg = weightKg; self.addedKg = addedKg
        self.assistKg = assistKg; self.reps = reps; self.holdS = holdS; self.durationS = durationS
        self.distanceM = distanceM; self.rir = rir
    }

    init(_ s: WorkoutSet) {
        self.init(type: s.setType, side: s.setSide, weightKg: s.weightKg, addedKg: s.addedKg,
                  assistKg: s.assistKg, reps: s.reps, holdS: s.holdS, durationS: s.durationS,
                  distanceM: s.distanceM, rir: s.rir)
    }
}

enum PreviousPerformance {
    /// Completed sets of `exerciseId` from the most recent finished workout that logged it,
    /// excluding `excludingWorkoutId` (the live workout).
    @MainActor
    static func lastSets(exerciseId: String, excludingWorkoutId: UUID?, in context: ModelContext) throws -> [SetSnapshot] {
        let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(
            predicate: #Predicate { $0.exerciseId == exerciseId && $0.deletedAt == nil }))
        let workoutIds = Array(Set(wexes.map(\.workoutId))).filter { $0 != excludingWorkoutId }
        guard !workoutIds.isEmpty else { return [] }
        let workouts = try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { workoutIds.contains($0.id) && $0.endedAt != nil && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
        for w in workouts {
            let inWorkout = wexes.filter { $0.workoutId == w.id }.sorted { $0.sort < $1.sort }
            var out: [SetSnapshot] = []
            for e in inWorkout {
                out += try WorkoutSet.forExercise(e.id, in: context).filter(\.isCompleted).map(SetSnapshot.init)
            }
            if !out.isEmpty { return out }
        }
        return []
    }

    /// Previous set shown next to row `index` of the given type: warm-ups match warm-ups by
    /// position, every other type matches the non-warm-up sets by position (Hevy behaviour).
    static func match(previous: [SetSnapshot], type: SetType, index: Int) -> SetSnapshot? {
        let pool = previous.filter { (type == .warmup) == ($0.type == .warmup) }
        return pool.indices.contains(index) ? pool[index] : nil
    }

    /// "60 kg × 8 @2", "+10 kg × 5", "−16 kg × 6", "BW × 12", "L 45s", "5.00 km · 25:00".
    static func describe(_ s: SetSnapshot, tracking: TrackingType, formatter: UnitFormatter) -> String {
        let side = s.side.map { $0 == .left ? "L " : "R " } ?? ""
        let rir = s.rir.map { " @\($0 >= 5 ? "5+" : String($0))" } ?? ""
        switch tracking {
        case .weightReps:
            return "\(side)\(s.weightKg.map(formatter.format(kg:)) ?? "–") × \(s.reps.map(String.init) ?? "–")\(rir)"
        case .bodyweightReps, .repsPerSide:
            let load: String
            if let added = s.addedKg, added > 0 { load = "+\(formatter.format(kg: added))" }
            else if let assist = s.assistKg, assist > 0 { load = "−\(formatter.format(kg: assist))" }
            else if let w = s.weightKg, w > 0 { load = formatter.format(kg: w) }
            else { load = "BW" }
            return "\(side)\(load) × \(s.reps.map(String.init) ?? "–")\(rir)"
        case .hold, .holdPerSide:
            return "\(side)\(s.holdS.map(UnitFormatter.duration) ?? "–")\(rir)"
        case .duration:
            return s.durationS.map(UnitFormatter.duration) ?? "–"
        case .distanceDuration:
            let d = s.distanceM.map(formatter.distance(meters:)) ?? "–"
            return "\(d) · \(s.durationS.map(UnitFormatter.duration) ?? "–")"
        }
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/PreviousPerformanceTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 3 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Workout/PreviousPerformance.swift ios/EddyTests/PreviousPerformanceTests.swift
git commit -m "feat(ios): previous-performance lookup and set descriptions"
```

---

### Task 14: Workout summary and PR detection

**Files:**
- Create: `ios/Eddy/Features/Workout/WorkoutSummary.swift`
- Test: `ios/EddyTests/WorkoutSummaryTests.swift`

**Interfaces:**
- Consumes: `SetSnapshot` (Task 13); workout models (Task 8).
- Produces: `struct WorkoutSummary: Equatable, Sendable { struct PR { exerciseId; exerciseName; e1rmKg; previousBestKg? }; durationS; exerciseCount; completedSets; volumeKg; prs; static func e1rm(weightKg:reps:rir:) -> Double?; struct ExerciseLog { exerciseId; name; tracking; sets: [SetSnapshot] }; static func make(durationS:logs:previousBestE1rm: [String: Double]) -> WorkoutSummary; @MainActor static func previousBest(exerciseIds: Set<String>, excluding workoutId: UUID, in:) throws -> [String: Double] }`. e1RM is Epley with RIR, `load × (1 + (reps + RIR)/30)`, for 1–10 reps; a missing RIR counts as 2 (the engine rule in spec §7.1/§7.3). Volume counts completed non-warm-up `weight_reps` sets.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/WorkoutSummaryTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

struct WorkoutSummaryTests {
    @Test func e1rmUsesRirAndCapsReps() {
        #expect(WorkoutSummary.e1rm(weightKg: 100, reps: 5, rir: 1) == 120)
        #expect(WorkoutSummary.e1rm(weightKg: 100, reps: 4, rir: nil) == 120)      // missing RIR counts as 2
        #expect(WorkoutSummary.e1rm(weightKg: 100, reps: 11, rir: 0) == nil)
        #expect(WorkoutSummary.e1rm(weightKg: nil, reps: 5, rir: 0) == nil)
    }

    @Test func volumeCountsWorkingWeightSetsOnly() {
        let logs = [
            WorkoutSummary.ExerciseLog(exerciseId: "bench", name: "Bench", tracking: .weightReps, sets: [
                SetSnapshot(type: .warmup, weightKg: 40, reps: 10), SetSnapshot(weightKg: 100, reps: 5, rir: 1),
            ]),
            WorkoutSummary.ExerciseLog(exerciseId: "pullups", name: "Pull-up", tracking: .bodyweightReps, sets: [
                SetSnapshot(addedKg: 10, reps: 8),
            ]),
        ]
        let s = WorkoutSummary.make(durationS: 3600, logs: logs, previousBestE1rm: ["bench": 125])
        #expect(s.volumeKg == 500)
        #expect(s.completedSets == 3)
        #expect(s.exerciseCount == 2)
        #expect(s.prs.isEmpty)                                  // 120 < 125

        let pr = WorkoutSummary.make(durationS: 3600, logs: logs, previousBestE1rm: ["bench": 110])
        #expect(pr.prs == [WorkoutSummary.PR(exerciseId: "bench", exerciseName: "Bench", e1rmKg: 120, previousBestKg: 110)])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/WorkoutSummaryTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'WorkoutSummary' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Features/Workout/WorkoutSummary.swift`:

```swift
import Foundation
import SwiftData

/// What the finish screen shows.
struct WorkoutSummary: Equatable, Sendable {
    struct PR: Equatable, Sendable {
        var exerciseId: String
        var exerciseName: String
        var e1rmKg: Double
        var previousBestKg: Double?
    }

    var durationS: TimeInterval
    var exerciseCount: Int
    var completedSets: Int
    /// Σ weight × reps over completed non-warm-up weight_reps sets.
    var volumeKg: Double
    var prs: [PR]

    /// Epley with RIR: load × (1 + (reps + RIR)/30); reps ≤ 10 only; missing RIR counts as 2 (engine rule).
    static func e1rm(weightKg: Double?, reps: Int?, rir: Int?) -> Double? {
        guard let w = weightKg, w > 0, let r = reps, r > 0, r <= 10 else { return nil }
        return w * (1 + Double(r + (rir ?? 2)) / 30)
    }

    struct ExerciseLog: Sendable {
        var exerciseId: String
        var name: String
        var tracking: TrackingType
        var sets: [SetSnapshot]
    }

    static func make(durationS: TimeInterval, logs: [ExerciseLog], previousBestE1rm: [String: Double]) -> WorkoutSummary {
        var volume = 0.0
        var completed = 0
        var prs: [PR] = []
        for log in logs {
            completed += log.sets.count
            let working = log.sets.filter { $0.type != .warmup }
            if log.tracking == .weightReps {
                volume += working.reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
                let best = working.compactMap { e1rm(weightKg: $0.weightKg, reps: $0.reps, rir: $0.rir) }.max()
                if let best {
                    let prev = previousBestE1rm[log.exerciseId]
                    if prev == nil || best > prev! + 0.0001 {
                        prs.append(PR(exerciseId: log.exerciseId, exerciseName: log.name,
                                      e1rmKg: (best * 10).rounded() / 10, previousBestKg: prev))
                    }
                }
            }
        }
        return WorkoutSummary(durationS: durationS, exerciseCount: logs.filter { !$0.sets.isEmpty }.count,
                              completedSets: completed, volumeKg: volume, prs: prs)
    }

    /// Best historical e1RM per exercise from finished workouts other than `excluding`.
    @MainActor
    static func previousBest(exerciseIds: Set<String>, excluding workoutId: UUID, in context: ModelContext) throws -> [String: Double] {
        var out: [String: Double] = [:]
        let finished = Set(try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil })).map(\.id))
        for exerciseId in exerciseIds {
            let wexes = try context.fetch(FetchDescriptor<WorkoutExercise>(
                predicate: #Predicate { $0.exerciseId == exerciseId && $0.deletedAt == nil }))
            for e in wexes where e.workoutId != workoutId && finished.contains(e.workoutId) {
                for s in try WorkoutSet.forExercise(e.id, in: context) where s.isCompleted && s.setType != .warmup {
                    if let v = e1rm(weightKg: s.weightKg, reps: s.reps, rir: s.rir) {
                        out[exerciseId] = max(out[exerciseId] ?? 0, v)
                    }
                }
            }
        }
        return out
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/WorkoutSummaryTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 2 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Workout/WorkoutSummary.swift ios/EddyTests/WorkoutSummaryTests.swift
git commit -m "feat(ios): workout summary with volume and e1RM PRs"
```

---

### Task 15: Plate calculator and warm-up generator

**Files:**
- Create: `ios/Eddy/Features/Workout/PlateCalculator.swift`, `ios/Eddy/Features/Workout/WarmupGenerator.swift`
- Test: `ios/EddyTests/PlateAndWarmupTests.swift`

**Interfaces:**
- Consumes: `PlateSpec` (Task 3); `UserSettings.defaultPlates` (Task 6, tests only).
- Produces:
  - `struct PlateLoad: Equatable { perSide: [Double]; totalKg; remainderKg; var isExact }`; `enum PlateCalculator { static func load(targetKg: Double, barKg: Double, plates: [PlateSpec]) -> PlateLoad }`. `plates` counts are **per side** (contracts §4 `user_settings.plates`). It searches exhaustively in grams: most weight not above the target, then fewest plates. Greedy picking fails on limited inventories (25 × 1 and 15 × 2 for 30 kg a side).
  - `struct WarmupSet: Equatable { weightKg; reps }`; `enum WarmupGenerator { static let ramp; static func generate(workingKg: Double, barKg: Double?, incrementKg: Double) -> [WarmupSet]; static func barbellIncrement(plates: [PlateSpec]) -> Double }`. The ramp is empty bar × 10 (barbell only), then 40 % × 5, 60 % × 3 and 80 % × 2, rounded to the increment and never below the bar. Weights strictly increase and stay strictly below the working weight.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/PlateAndWarmupTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

struct PlateCalculatorTests {
    let gym = UserSettings.defaultPlates

    @Test func loadsHeaviestFirst() {
        let load = PlateCalculator.load(targetKg: 100, barKg: 20, plates: gym)
        #expect(load.perSide == [25, 15])
        #expect(load.totalKg == 100)
        #expect(load.isExact)
    }

    @Test func handlesFractionalPlates() {
        let load = PlateCalculator.load(targetKg: 62.5, barKg: 20, plates: gym)
        #expect(load.perSide == [20, 1.25])
        #expect(load.isExact)
    }

    @Test func respectsLimitedInventoryWhereGreedyFails() {
        // Greedy takes 25 and gets stuck at 25; 15 + 15 is exact.
        let plates = [PlateSpec(kg: 25, count: 1), PlateSpec(kg: 15, count: 2)]
        let load = PlateCalculator.load(targetKg: 80, barKg: 20, plates: plates)
        #expect(load.perSide == [15, 15])
        #expect(load.isExact)
    }

    @Test func reportsShortfallWhenUnreachable() {
        let load = PlateCalculator.load(targetKg: 101, barKg: 20, plates: gym)
        #expect(load.totalKg == 100)
        #expect(load.remainderKg == 1)
        #expect(!load.isExact)
    }

    @Test func belowOrAtBar() {
        #expect(PlateCalculator.load(targetKg: 20, barKg: 20, plates: gym) == PlateLoad(perSide: [], totalKg: 20, remainderKg: 0))
        #expect(PlateCalculator.load(targetKg: 15, barKg: 20, plates: gym).remainderKg == -5)
    }

    @Test func runsOutOfPlates() {
        let load = PlateCalculator.load(targetKg: 400, barKg: 20, plates: [PlateSpec(kg: 20, count: 2)])
        #expect(load.perSide == [20, 20])
        #expect(load.totalKg == 100)
    }
}

struct WarmupGeneratorTests {
    @Test func barbellRamp() {
        #expect(WarmupGenerator.generate(workingKg: 100, barKg: 20, incrementKg: 2.5) == [
            WarmupSet(weightKg: 20, reps: 10), WarmupSet(weightKg: 40, reps: 5),
            WarmupSet(weightKg: 60, reps: 3), WarmupSet(weightKg: 80, reps: 2),
        ])
    }

    @Test func lightWorkingWeightSkipsDuplicateSteps() {
        #expect(WarmupGenerator.generate(workingKg: 40, barKg: 20, incrementKg: 2.5) == [
            WarmupSet(weightKg: 20, reps: 10), WarmupSet(weightKg: 25, reps: 3), WarmupSet(weightKg: 32.5, reps: 2),
        ])
    }

    @Test func dumbbellsRoundToIncrementWithoutBar() {
        #expect(WarmupGenerator.generate(workingKg: 30, barKg: nil, incrementKg: 2) == [
            WarmupSet(weightKg: 12, reps: 5), WarmupSet(weightKg: 18, reps: 3), WarmupSet(weightKg: 24, reps: 2),
        ])
    }

    @Test func emptyBarOrNothingNeeded() {
        #expect(WarmupGenerator.generate(workingKg: 20, barKg: 20, incrementKg: 2.5).isEmpty)
        #expect(WarmupGenerator.generate(workingKg: 0, barKg: 20, incrementKg: 2.5).isEmpty)
    }

    @Test func incrementFromPlates() {
        #expect(WarmupGenerator.barbellIncrement(plates: UserSettings.defaultPlates) == 2.5)
        #expect(WarmupGenerator.barbellIncrement(plates: [PlateSpec(kg: 5, count: 2), PlateSpec(kg: 0.5, count: 0)]) == 10)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/PlateCalculatorTests EddyTests/WarmupGeneratorTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'PlateCalculator' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Features/Workout/PlateCalculator.swift`:

```swift
import Foundation

/// Result of loading a barbell.
struct PlateLoad: Equatable, Sendable {
    /// Plates for ONE side, heaviest first.
    var perSide: [Double]
    /// Bar plus both sides.
    var totalKg: Double
    /// target − total. Positive when the target cannot be reached exactly; negative when below the bar.
    var remainderKg: Double
    var isExact: Bool { abs(remainderKg) < 0.001 }
}

/// Picks plates per side from a limited inventory. Exhaustive search (inventories are tiny),
/// maximising the loaded weight without exceeding the target, then minimising the plate count.
/// Works in grams to avoid floating-point drift (1.25 kg plates).
enum PlateCalculator {
    static func load(targetKg: Double, barKg: Double, plates: [PlateSpec]) -> PlateLoad {
        let targetSide = Int(((targetKg - barKg) / 2 * 1000).rounded(.down))
        guard targetSide > 0 else {
            return PlateLoad(perSide: [], totalKg: barKg, remainderKg: targetKg - barKg)
        }
        let kinds = plates
            .filter { $0.kg > 0 && $0.count > 0 }
            .map { (grams: Int(($0.kg * 1000).rounded()), count: $0.count) }
            .sorted { $0.grams > $1.grams }
        var suffixCapacity = [Int](repeating: 0, count: kinds.count + 1)
        for i in stride(from: kinds.count - 1, through: 0, by: -1) {
            suffixCapacity[i] = suffixCapacity[i + 1] + kinds[i].grams * kinds[i].count
        }

        var bestLoaded = 0
        var bestPlates: [Int] = []
        var current: [Int] = []

        func search(_ i: Int, _ remaining: Int) {
            let loaded = targetSide - remaining
            if loaded > bestLoaded || (loaded == bestLoaded && current.count < bestPlates.count) {
                bestLoaded = loaded
                bestPlates = current
            }
            if remaining == 0 || i == kinds.count { return }
            // Cannot beat the best even using every remaining plate.
            if loaded + min(remaining, suffixCapacity[i]) < bestLoaded { return }
            if bestLoaded == targetSide && current.count >= bestPlates.count { return }
            let kind = kinds[i]
            let maxN = min(kind.count, remaining / kind.grams)
            for n in stride(from: maxN, through: 0, by: -1) {
                current.append(contentsOf: repeatElement(kind.grams, count: n))
                search(i + 1, remaining - n * kind.grams)
                current.removeLast(n)
            }
        }
        search(0, targetSide)

        let perSide = bestPlates.map { Double($0) / 1000 }
        let total = barKg + 2 * perSide.reduce(0, +)
        return PlateLoad(perSide: perSide, totalKg: total, remainderKg: ((targetKg - total) * 1000).rounded() / 1000)
    }
}
```

Create `ios/Eddy/Features/Workout/WarmupGenerator.swift`:

```swift
import Foundation

struct WarmupSet: Equatable, Sendable {
    var weightKg: Double
    var reps: Int
}

/// Ramp to the working weight: empty bar ×10 (barbell only), then 40% ×5, 60% ×3, 80% ×2.
/// Weights are rounded to the loading increment, never below the bar, strictly increasing,
/// and strictly below the working weight.
enum WarmupGenerator {
    static let ramp: [(fraction: Double, reps: Int)] = [(0.4, 5), (0.6, 3), (0.8, 2)]

    /// - Parameters:
    ///   - barKg: the bar weight for barbell exercises, nil otherwise.
    ///   - incrementKg: smallest total jump (2 × smallest plate for barbells, e.g. 2.5; 2 for dumbbells).
    static func generate(workingKg: Double, barKg: Double?, incrementKg: Double) -> [WarmupSet] {
        guard workingKg > 0, incrementKg > 0 else { return [] }
        var out: [WarmupSet] = []
        let floor = barKg ?? 0
        if let barKg, workingKg > barKg {
            out.append(WarmupSet(weightKg: barKg, reps: 10))
        }
        for step in ramp {
            let raw = workingKg * step.fraction
            let rounded = max(floor, (raw / incrementKg).rounded() * incrementKg)
            let weight = (rounded * 1000).rounded() / 1000
            guard weight > 0, weight < workingKg else { continue }
            if let last = out.last, weight <= last.weightKg { continue }
            out.append(WarmupSet(weightKg: weight, reps: step.reps))
        }
        return out
    }

    /// Increment implied by a plate inventory: twice the smallest plate (one per side).
    static func barbellIncrement(plates: [PlateSpec]) -> Double {
        let smallest = plates.filter { $0.count > 0 }.map(\.kg).min() ?? 1.25
        return smallest * 2
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/PlateCalculatorTests EddyTests/WarmupGeneratorTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 11 tests in 2 suites passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Workout/PlateCalculator.swift ios/Eddy/Features/Workout/WarmupGenerator.swift ios/EddyTests/PlateAndWarmupTests.swift
git commit -m "feat(ios): plate calculator and warm-up generator"
```

---

### Task 16: WorkoutSession (crash-safe live workout)

**Files:**
- Create: `ios/Eddy/Features/Workout/WorkoutSession.swift`
- Test: `ios/EddyTests/WorkoutSessionTests.swift`

**Interfaces:**
- Consumes: workout models, `Routine`, `Exercise` (Tasks 5–8); `SetSnapshot` (Task 13); `WorkoutSummary` (Task 14); `WarmupSet` (Task 15); `LiveWorkoutHoldback` (Task 10, test only).
- Produces: `@MainActor @Observable final class WorkoutSession` with:
  - `let context: ModelContext`, `let workout: Workout`, `private(set) var revision: Int`, `init(workout:context:clock: @escaping () -> Date = { .now })`;
  - `static func startEmpty(name: String = "Workout", profileId: UUID? = nil, in:clock:) throws -> WorkoutSession`, `static func start(routine: Routine, defaultRestS: Int, profileId: UUID? = nil, in:clock:) throws -> WorkoutSession`, `static func resume(in:) throws -> WorkoutSession?`, `static func sides(for: TrackingType) -> [SetSide?]`;
  - reads `exercises: [WorkoutExercise]`, `sets(for:) -> [WorkoutSet]`, `exercise(for:) -> Exercise?`;
  - exercise edits `addExercise(_ exerciseId: String, restS: Int) throws -> WorkoutExercise` (`@discardableResult`), `removeExercise(_:)`, `moveExercises(from: IndexSet, to: Int)`, `swapExercise(_:to:)`, `supersetWithNext(_:)`, `removeFromSuperset(_:)`, `setNotes(_:for:)`, `setRest(_ seconds: Int, for:)`;
  - set edits `addSet(to:type:) -> WorkoutSet` (`@discardableResult`; copies load, alternates side), `removeSet(_:)`, `update(_ set:, _ edit: (WorkoutSet) -> Void)`, `complete(_ set:, fallback: SetSnapshot? = nil)`, `uncomplete(_:)`, `insertWarmups(_: [WarmupSet], into:)`;
  - `restSeconds(after wex: WorkoutExercise, defaultRestS: Int) -> Int?` (nil mid-superset or when rest is 0);
  - `finish() throws -> WorkoutSummary` (`@discardableResult`) and `discard() throws`.
  - Every mutation saves immediately (Review Focus 2). Starting from a routine creates a left and a right row per template set for per-side exercises. Routine targets become placeholders (`targetRepsMin/Max`, `targetRir`), not logged values.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/WorkoutSessionTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct WorkoutSessionTests {
    func seededContext() throws -> ModelContext {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench", equipment: ["barbell"], trackingType: .weightReps,
                                muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "split-squat", name: "Split Squat", trackingType: .repsPerSide,
                                muscles: [.init(muscleId: "quads", role: .primary)]))
        context.insert(Exercise(id: "pullups", name: "Pull-up", trackingType: .bodyweightReps,
                                muscles: [.init(muscleId: "lats", role: .primary)]))
        try context.save()
        return context
    }

    var clock: () -> Date { { t0 } }

    @Test func startFromRoutineMaterialisesTemplate() throws {
        let context = try seededContext()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", superset: "A", restS: 90, notes: "pause",
                         sets: [TemplateSet(type: .warmup, repsMin: 10, weightKg: 40),
                                TemplateSet(type: .normal, repsMin: 6, repsMax: 8, weightKg: 80, rirTarget: 2)]),
            TemplateItem(exerciseId: "split-squat", sets: [TemplateSet(repsMin: 10)]),
        ])])
        let routine = Routine(name: "Push", doc: doc)
        context.insert(routine)
        let session = try WorkoutSession.start(routine: routine, defaultRestS: 120, in: context, clock: clock)

        #expect(session.workout.name == "Push")
        #expect(session.workout.routineId == routine.id)
        #expect(session.workout.isInProgress)
        let exercises = session.exercises
        #expect(exercises.map(\.exerciseId) == ["bench", "split-squat"])
        #expect(exercises[0].superset == "A")
        #expect(exercises[0].restS == 90)
        #expect(exercises[1].restS == 120)
        #expect(exercises[0].notes == "pause")
        let bench = session.sets(for: exercises[0])
        #expect(bench.map(\.setType) == [.warmup, .normal])
        #expect(bench[1].weightKg == 80)
        #expect(bench[1].reps == nil)                     // targets are hints, not logged values
        #expect(bench[1].targetRepsMax == 8)
        #expect(bench[1].targetRir == 2)
        #expect(session.sets(for: exercises[1]).map(\.setSide) == [.left, .right])
    }

    @Test func mutationsAreSavedImmediately() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        let set = try #require(session.sets(for: wex).first)
        try session.update(set) { $0.weightKg = 100; $0.reps = 5 }

        // A second context on the same store sees everything: nothing is lost if the app dies now.
        let fresh = ModelContext(context.container)
        let resumed = try #require(try WorkoutSession.resume(in: fresh))
        #expect(resumed.workout.id == session.workout.id)
        let resumedExercise = try #require(resumed.exercises.first)
        let s = try #require(resumed.sets(for: resumedExercise).first)
        #expect(s.weightKg == 100)
        #expect(s.reps == 5)
    }

    @Test func addSetCopiesLoadAndAlternatesSide() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let bench = try session.addExercise("bench", restS: 120)
        try session.update(session.sets(for: bench)[0]) { $0.weightKg = 60 }
        let second = try session.addSet(to: bench)
        #expect(second.weightKg == 60)
        #expect(second.sort == 1)
        #expect(second.reps == nil)

        let split = try session.addExercise("split-squat", restS: 60)
        #expect(session.sets(for: split).map(\.setSide) == [.left, .right])
        #expect(try session.addSet(to: split).setSide == .left)
    }

    @Test func completeUsesPreviousWhenEmpty() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        let set = session.sets(for: wex)[0]
        try session.complete(set, fallback: SetSnapshot(weightKg: 70, reps: 6))
        #expect(set.isCompleted)
        #expect(set.weightKg == 70)
        #expect(set.reps == 6)
        try session.uncomplete(set)
        #expect(!set.isCompleted)
    }

    @Test func removeReorderSwapAndSuperset() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let a = try session.addExercise("bench", restS: 120)
        let b = try session.addExercise("pullups", restS: 120)
        let c = try session.addExercise("split-squat", restS: 120)
        try session.moveExercises(from: [2], to: 0)
        #expect(session.exercises.map(\.exerciseId) == ["split-squat", "bench", "pullups"])
        try session.supersetWithNext(a)
        #expect(a.superset == "A" && b.superset == "A")
        #expect(session.restSeconds(after: a, defaultRestS: 90) == nil)   // mid-superset: go straight on
        #expect(session.restSeconds(after: b, defaultRestS: 90) == 120)
        try session.swapExercise(b, to: "bench")
        #expect(b.exerciseId == "bench")
        try session.removeExercise(c)
        #expect(session.exercises.map(\.sort) == [0, 1])
        #expect(try context.fetch(FetchDescriptor<WorkoutExercise>()).count == 2)   // hard-deleted: never synced
    }

    @Test func insertWarmupsGoFirst() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        let wex = try session.addExercise("bench", restS: 120)
        try session.insertWarmups([WarmupSet(weightKg: 20, reps: 10), WarmupSet(weightKg: 40, reps: 5)], into: wex)
        #expect(session.sets(for: wex).map(\.setType) == [.warmup, .warmup, .normal])
        #expect(session.sets(for: wex).map(\.sort) == [0, 1, 2])
    }

    @Test func finishDropsUnfinishedAndMarksAllForSync() throws {
        let context = try seededContext()
        let start = t0
        var now = t0
        let session = try WorkoutSession.startEmpty(in: context, clock: { now })
        let bench = try session.addExercise("bench", restS: 120)
        let unused = try session.addExercise("pullups", restS: 120)
        _ = unused
        try session.addSet(to: bench)
        let sets = session.sets(for: bench)
        try session.update(sets[0]) { $0.weightKg = 100; $0.reps = 5; $0.rir = 1 }
        try session.complete(sets[0])
        now = start.addingTimeInterval(1_800)
        let summary = try session.finish()

        #expect(session.workout.endedAt == now)
        #expect(session.workout.needsSync)
        #expect(session.exercises.map(\.exerciseId) == ["bench"])
        #expect(session.sets(for: bench).count == 1)
        #expect(summary.completedSets == 1)
        #expect(summary.durationS == 1_800)
        #expect(summary.volumeKg == 500)
        #expect(summary.prs.first?.exerciseId == "bench")
        #expect(try WorkoutSession.resume(in: context) == nil)
        #expect(try LiveWorkoutHoldback.heldIds(in: context).isEmpty)
    }

    @Test func discardRemovesEverything() throws {
        let context = try seededContext()
        let session = try WorkoutSession.startEmpty(in: context, clock: clock)
        try session.addExercise("bench", restS: 120)
        try session.discard()
        #expect(try context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WorkoutSet>()).isEmpty)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/WorkoutSessionTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'WorkoutSession' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Features/Workout/WorkoutSession.swift`:

```swift
import Foundation
import Observation
import SwiftData

/// The live workout. Every mutation is saved immediately so a crash or kill loses nothing;
/// `WorkoutSession.resume(in:)` reopens the in-progress workout on next launch.
///
/// Rows of an in-progress workout have never been synced (SyncEngine holds them back), so
/// removing a set or exercise, or discarding the workout, deletes the SwiftData rows outright
/// instead of writing tombstones.
@MainActor
@Observable
final class WorkoutSession {
    let context: ModelContext
    let workout: Workout
    /// Bumped on every mutation so SwiftUI views re-read the fetched rows.
    private(set) var revision = 0
    private let clock: () -> Date

    init(workout: Workout, context: ModelContext, clock: @escaping () -> Date = { .now }) {
        self.workout = workout
        self.context = context
        self.clock = clock
    }

    // MARK: - Start / resume

    static func startEmpty(name: String = "Workout", profileId: UUID? = nil, in context: ModelContext,
                           clock: @escaping () -> Date = { .now }) throws -> WorkoutSession {
        let now = clock()
        let w = Workout(name: name, startedAt: now, equipmentProfileId: profileId, createdAt: now, updatedAt: now)
        context.insert(w)
        try context.save()
        return WorkoutSession(workout: w, context: context, clock: clock)
    }

    /// Materialises a routine's TemplateDoc into workout exercises and sets.
    /// Per-side exercises get a left and a right row for each template set.
    static func start(routine: Routine, defaultRestS: Int, profileId: UUID? = nil, in context: ModelContext,
                      clock: @escaping () -> Date = { .now }) throws -> WorkoutSession {
        let session = try startEmpty(name: routine.name, profileId: profileId, in: context, clock: clock)
        session.workout.routineId = routine.id
        for item in routine.doc.allItems {
            let tracking = try Exercise.find(id: item.exerciseId, in: context)?.tracking ?? .weightReps
            let wex = try session.insertExercise(item.exerciseId, restS: item.restS ?? defaultRestS,
                                                 superset: item.superset, notes: item.notes)
            var sort = 0
            for t in item.sets {
                for side in sides(for: tracking) {
                    let s = WorkoutSet(workoutExerciseId: wex.id, sort: sort, type: t.type, side: side,
                                       weightKg: t.weightKg, addedKg: t.addedKg, assistKg: t.assistKg,
                                       holdS: t.holdS, durationS: t.durationS, distanceM: t.distanceM,
                                       createdAt: session.clock(), updatedAt: session.clock())
                    s.targetRepsMin = t.repsMin
                    s.targetRepsMax = t.repsMax
                    s.targetRir = t.rirTarget
                    context.insert(s)
                    sort += 1
                }
            }
        }
        try session.commit()
        return session
    }

    static func resume(in context: ModelContext) throws -> WorkoutSession? {
        try Workout.active(in: context).map { WorkoutSession(workout: $0, context: context) }
    }

    // MARK: - Reads

    var exercises: [WorkoutExercise] {
        _ = revision
        return (try? WorkoutExercise.forWorkout(workout.id, in: context)) ?? []
    }

    func sets(for wex: WorkoutExercise) -> [WorkoutSet] {
        _ = revision
        return (try? WorkoutSet.forExercise(wex.id, in: context)) ?? []
    }

    func exercise(for wex: WorkoutExercise) -> Exercise? {
        try? Exercise.find(id: wex.exerciseId, in: context)
    }

    // MARK: - Exercises

    @discardableResult
    func addExercise(_ exerciseId: String, restS: Int) throws -> WorkoutExercise {
        let wex = try insertExercise(exerciseId, restS: restS, superset: nil, notes: nil)
        let tracking = exercise(for: wex)?.tracking ?? .weightReps
        for (i, side) in Self.sides(for: tracking).enumerated() {
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: i, side: side, createdAt: clock(), updatedAt: clock()))
        }
        try commit()
        return wex
    }

    func removeExercise(_ wex: WorkoutExercise) throws {
        for s in sets(for: wex) { context.delete(s) }
        context.delete(wex)
        try context.save()
        try renumberExercises()
        try commit()
    }

    /// Moves exercises like `List.onMove`.
    func moveExercises(from source: IndexSet, to destination: Int) throws {
        var list = exercises
        list.move(fromOffsets: source, toOffset: destination)
        for (i, e) in list.enumerated() where e.sort != i {
            e.sort = i
            e.touch(at: clock())
        }
        try commit()
    }

    /// Replaces the exercise but keeps the logged sets.
    func swapExercise(_ wex: WorkoutExercise, to exerciseId: String) throws {
        wex.exerciseId = exerciseId
        wex.touch(at: clock())
        try commit()
    }

    /// Links `wex` with the exercise after it into a superset (reusing its label if it has one).
    func supersetWithNext(_ wex: WorkoutExercise) throws {
        let list = exercises
        guard let i = list.firstIndex(where: { $0.id == wex.id }), i + 1 < list.count else { return }
        let label = wex.superset ?? list[i + 1].superset ?? nextSupersetLabel(in: list)
        for e in [list[i], list[i + 1]] {
            e.superset = label
            e.touch(at: clock())
        }
        try commit()
    }

    func removeFromSuperset(_ wex: WorkoutExercise) throws {
        wex.superset = nil
        wex.touch(at: clock())
        try commit()
    }

    func setNotes(_ notes: String, for wex: WorkoutExercise) throws {
        wex.notes = notes.isEmpty ? nil : notes
        wex.touch(at: clock())
        try commit()
    }

    /// Rest seconds for this exercise (local only; 0 = no timer).
    func setRest(_ seconds: Int, for wex: WorkoutExercise) throws {
        wex.restS = seconds
        try commit()
    }

    // MARK: - Sets

    /// Adds a set, copying load from the last set so the user only edits what changed.
    @discardableResult
    func addSet(to wex: WorkoutExercise, type: SetType = .normal) throws -> WorkoutSet {
        let existing = sets(for: wex)
        let last = existing.last
        let s = WorkoutSet(workoutExerciseId: wex.id, sort: (last?.sort ?? -1) + 1, type: type,
                           side: last?.setSide.map { $0 == .left ? .right : .left },
                           weightKg: last?.weightKg, addedKg: last?.addedKg, assistKg: last?.assistKg,
                           createdAt: clock(), updatedAt: clock())
        context.insert(s)
        try commit()
        return s
    }

    func removeSet(_ set: WorkoutSet) throws {
        context.delete(set)
        try commit()
    }

    /// Applies an edit to a set and saves.
    func update(_ set: WorkoutSet, _ edit: (WorkoutSet) -> Void) throws {
        edit(set)
        set.touch(at: clock())
        try commit()
    }

    /// Marks a set done. Empty inputs take the previous performance (tap-the-check-to-repeat).
    func complete(_ set: WorkoutSet, fallback: SetSnapshot? = nil) throws {
        if let f = fallback {
            if set.weightKg == nil { set.weightKg = f.weightKg }
            if set.addedKg == nil { set.addedKg = f.addedKg }
            if set.assistKg == nil { set.assistKg = f.assistKg }
            if set.reps == nil { set.reps = f.reps }
            if set.holdS == nil { set.holdS = f.holdS }
            if set.durationS == nil { set.durationS = f.durationS }
            if set.distanceM == nil { set.distanceM = f.distanceM }
        }
        if set.reps == nil, let target = set.targetRepsMax ?? set.targetRepsMin { set.reps = target }
        set.completedAt = clock()
        set.touch(at: clock())
        try commit()
    }

    func uncomplete(_ set: WorkoutSet) throws {
        set.completedAt = nil
        set.touch(at: clock())
        try commit()
    }

    /// Inserts generated warm-up sets before the existing sets of an exercise.
    func insertWarmups(_ warmups: [WarmupSet], into wex: WorkoutExercise) throws {
        let existing = sets(for: wex)
        for (i, w) in warmups.enumerated() {
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: i, type: .warmup, weightKg: w.weightKg,
                                      reps: w.reps, createdAt: clock(), updatedAt: clock()))
        }
        for (j, s) in existing.enumerated() {
            s.sort = warmups.count + j
            s.touch(at: clock())
        }
        try commit()
    }

    /// Rest to start after completing a set of `wex`, or nil for no timer. Inside a superset
    /// the timer only runs after the last exercise of the group (you move straight on otherwise).
    func restSeconds(after wex: WorkoutExercise, defaultRestS: Int) -> Int? {
        if let label = wex.superset {
            let members = exercises.filter { $0.superset == label }
            if let last = members.last, last.id != wex.id { return nil }
        }
        let rest = wex.restS ?? defaultRestS
        return rest > 0 ? rest : nil
    }

    // MARK: - Finish / discard

    /// Ends the workout: drops unfinished sets and empty exercises, stamps `endedAt`, and marks
    /// every remaining row dirty so the next sync pushes the whole workout.
    @discardableResult
    func finish() throws -> WorkoutSummary {
        let now = clock()
        var logs: [WorkoutSummary.ExerciseLog] = []
        for wex in exercises {
            let all = sets(for: wex)
            for s in all where !s.isCompleted { context.delete(s) }
            let done = all.filter(\.isCompleted)
            if done.isEmpty {
                context.delete(wex)
                continue
            }
            for (i, s) in done.enumerated() {
                s.sort = i
                s.touch(at: now)
            }
            wex.touch(at: now)
            let ex = exercise(for: wex)
            logs.append(.init(exerciseId: wex.exerciseId, name: ex?.name ?? wex.exerciseId,
                              tracking: ex?.tracking ?? .weightReps, sets: done.map(SetSnapshot.init)))
        }
        try context.save()
        try renumberExercises()
        workout.endedAt = now
        workout.touch(at: now)
        try commit()
        let best = try WorkoutSummary.previousBest(exerciseIds: Set(logs.map(\.exerciseId)), excluding: workout.id, in: context)
        return WorkoutSummary.make(durationS: now.timeIntervalSince(workout.startedAt), logs: logs, previousBestE1rm: best)
    }

    /// Throws the workout away entirely (it was never synced).
    func discard() throws {
        for wex in (try? WorkoutExercise.forWorkout(workout.id, in: context)) ?? [] {
            for s in sets(for: wex) { context.delete(s) }
            context.delete(wex)
        }
        context.delete(workout)
        try context.save()
        revision += 1
    }

    // MARK: - Private

    /// Per-side exercises log a left and a right row; everything else one row with no side.
    static func sides(for tracking: TrackingType) -> [SetSide?] {
        tracking.isPerSide ? [.left, .right] : [nil]
    }

    private func insertExercise(_ exerciseId: String, restS: Int?, superset: String?, notes: String?) throws -> WorkoutExercise {
        let sort = (exercises.last?.sort ?? -1) + 1
        let wex = WorkoutExercise(workoutId: workout.id, exerciseId: exerciseId, sort: sort, superset: superset,
                                  notes: notes, restS: restS, createdAt: clock(), updatedAt: clock())
        context.insert(wex)
        try context.save()
        return wex
    }

    private func renumberExercises() throws {
        for (i, e) in exercises.enumerated() where e.sort != i {
            e.sort = i
            e.touch(at: clock())
        }
    }

    private func nextSupersetLabel(in list: [WorkoutExercise]) -> String {
        let used = Set(list.compactMap(\.superset))
        return "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init).first { !used.contains($0) } ?? UUIDv7.string()
    }

    private func commit() throws {
        workout.updatedAt = clock()
        try context.save()
        revision += 1
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/WorkoutSessionTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 8 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Workout/WorkoutSession.swift ios/EddyTests/WorkoutSessionTests.swift
git commit -m "feat(ios): crash-safe WorkoutSession for live logging"
```

---

### Task 17: Rest timer state, Live Activity and notification

**Files:**
- Create: `ios/Eddy/Features/Workout/RestTimer.swift`, `ios/Eddy/Features/Workout/RestTimerController.swift`
- Test: `ios/EddyTests/RestTimerTests.swift`

**Interfaces:**
- Consumes: `RestTimerAttributes` (Task 1).
- Produces:
  - `struct RestTimerState: Equatable, Sendable { private(set) var endsAt: Date?; private(set) var totalSeconds; static let idle; mutating func start(seconds:now:); mutating func adjust(by:now:); mutating func skip(); func isRunning(at:) -> Bool; func remaining(at:) -> TimeInterval; func progress(at:) -> Double }`.
  - `@MainActor protocol RestAlertPresenting: AnyObject { func show(endsAt: Date, workoutName: String, detail: String); func cancel() }`.
  - `@MainActor @Observable final class RestTimerController { private(set) var state; private(set) var detail; var workoutName; init(presenter: any RestAlertPresenting, clock: @escaping () -> Date = { .now }); func start(seconds: Int, detail: String); func adjust(by seconds: Int); func skip(); var isRunning: Bool }`.
  - `@MainActor final class SystemRestAlertPresenter: RestAlertPresenting` (starts or updates one `Activity<RestTimerAttributes>` with `pushType: nil` and a stale date 60 s after the end, and schedules the `UNTimeIntervalNotificationTrigger` with identifier `eddy.rest-timer`; `cancel()` removes the notification and ends the activity with `.immediate`; `requestNotificationPermission() async`).
  - `@MainActor final class NoopRestAlertPresenter` (UI tests and previews: no system prompts).

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/RestTimerTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

struct RestTimerStateTests {
    @Test func countsDown() {
        var s = RestTimerState.idle
        s.start(seconds: 90, now: t0)
        #expect(s.isRunning(at: t0.addingTimeInterval(89)))
        #expect(s.remaining(at: t0.addingTimeInterval(30)) == 60)
        #expect(!s.isRunning(at: t0.addingTimeInterval(90)))
        #expect(s.remaining(at: t0.addingTimeInterval(200)) == 0)
        #expect(s.progress(at: t0.addingTimeInterval(45)) == 0.5)
    }

    @Test func adjustAndSkip() {
        var s = RestTimerState.idle
        s.start(seconds: 60, now: t0)
        s.adjust(by: 15, now: t0.addingTimeInterval(10))
        #expect(s.remaining(at: t0.addingTimeInterval(10)) == 65)
        s.adjust(by: -100, now: t0.addingTimeInterval(10))
        #expect(s == .idle)
        s.start(seconds: 60, now: t0)
        s.skip()
        #expect(!s.isRunning(at: t0))
    }

    @Test func zeroSecondsMeansNoTimer() {
        var s = RestTimerState.idle
        s.start(seconds: 0, now: t0)
        #expect(s == .idle)
    }
}

@MainActor
final class RecordingPresenter: RestAlertPresenting {
    var events: [String] = []
    func show(endsAt: Date, workoutName: String, detail: String) { events.append("show \(Int(endsAt.timeIntervalSince(t0))) \(detail)") }
    func cancel() { events.append("cancel") }
}

@MainActor
struct RestTimerControllerTests {
    @Test func drivesLiveActivityAndNotification() {
        let presenter = RecordingPresenter()
        var now = t0
        let timer = RestTimerController(presenter: presenter, clock: { now })
        timer.start(seconds: 90, detail: "Bench · set 1 of 3")
        now = t0.addingTimeInterval(10)
        timer.adjust(by: 30)
        timer.skip()
        #expect(presenter.events == ["show 90 Bench · set 1 of 3", "show 120 Bench · set 1 of 3", "cancel"])
        #expect(!timer.isRunning)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/RestTimerStateTests EddyTests/RestTimerControllerTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find type 'RestAlertPresenting' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Features/Workout/RestTimer.swift`:

```swift
import Foundation

/// Pure rest-timer state. Time is passed in so tests are deterministic.
struct RestTimerState: Equatable, Sendable {
    private(set) var endsAt: Date?
    private(set) var totalSeconds: TimeInterval = 0

    static let idle = RestTimerState()

    mutating func start(seconds: TimeInterval, now: Date) {
        guard seconds > 0 else { self = .idle; return }
        totalSeconds = seconds
        endsAt = now.addingTimeInterval(seconds)
    }

    /// +/− adjustment. Adjusting to zero or below stops the timer.
    mutating func adjust(by seconds: TimeInterval, now: Date) {
        guard let endsAt, endsAt > now else { return }
        let newEnd = endsAt.addingTimeInterval(seconds)
        if newEnd <= now {
            self = .idle
        } else {
            self.endsAt = newEnd
            totalSeconds = max(1, totalSeconds + seconds)
        }
    }

    mutating func skip() { self = .idle }

    func isRunning(at now: Date) -> Bool { (endsAt ?? .distantPast) > now }

    func remaining(at now: Date) -> TimeInterval {
        guard let endsAt else { return 0 }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// 0 → 1 as the rest elapses.
    func progress(at now: Date) -> Double {
        guard totalSeconds > 0, endsAt != nil else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / totalSeconds))
    }
}
```

Create `ios/Eddy/Features/Workout/RestTimerController.swift`:

```swift
import ActivityKit
import Foundation
import Observation
import UserNotifications

/// Side effects of the rest timer (Live Activity + local notification), behind a protocol
/// so RestTimerController is testable.
@MainActor
protocol RestAlertPresenting: AnyObject {
    func show(endsAt: Date, workoutName: String, detail: String)
    func cancel()
}

/// Owns the running rest timer for the live workout.
@MainActor
@Observable
final class RestTimerController {
    private(set) var state = RestTimerState.idle
    private(set) var detail = ""
    private let presenter: any RestAlertPresenting
    private let clock: () -> Date
    var workoutName = "Workout"

    init(presenter: any RestAlertPresenting, clock: @escaping () -> Date = { .now }) {
        self.presenter = presenter
        self.clock = clock
    }

    func start(seconds: Int, detail: String) {
        self.detail = detail
        state.start(seconds: TimeInterval(seconds), now: clock())
        if let endsAt = state.endsAt {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
    }

    func adjust(by seconds: Int) {
        state.adjust(by: TimeInterval(seconds), now: clock())
        if let endsAt = state.endsAt, state.isRunning(at: clock()) {
            presenter.show(endsAt: endsAt, workoutName: workoutName, detail: detail)
        } else {
            presenter.cancel()
        }
    }

    func skip() {
        state.skip()
        presenter.cancel()
    }

    var isRunning: Bool { state.isRunning(at: clock()) }
}

/// Production presenter: a Live Activity on the lock screen / Dynamic Island plus a
/// local notification when the rest ends.
@MainActor
final class SystemRestAlertPresenter: RestAlertPresenting {
    static let notificationId = "eddy.rest-timer"
    private var activity: Activity<RestTimerAttributes>?

    func requestNotificationPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func show(endsAt: Date, workoutName: String, detail: String) {
        scheduleNotification(endsAt: endsAt, detail: detail)
        let content = ActivityContent(state: RestTimerAttributes.ContentState(endsAt: endsAt, detail: detail),
                                      staleDate: endsAt.addingTimeInterval(60))
        if let activity {
            Task { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: RestTimerAttributes(workoutName: workoutName),
                                             content: content, pushType: nil)
        }
    }

    func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        if let activity {
            self.activity = nil
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func scheduleNotification(endsAt: Date, detail: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationId])
        let interval = endsAt.timeIntervalSinceNow
        guard interval > 0.5 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = detail.isEmpty ? "Time for your next set." : detail
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.notificationId, content: content, trigger: trigger))
    }
}

/// Used by previews and the UI-testing launch mode: no system prompts.
@MainActor
final class NoopRestAlertPresenter: RestAlertPresenting {
    func show(endsAt: Date, workoutName: String, detail: String) {}
    func cancel() {}
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/RestTimerStateTests EddyTests/RestTimerControllerTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 4 tests in 2 suites passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Workout/RestTimer.swift ios/Eddy/Features/Workout/RestTimerController.swift ios/EddyTests/RestTimerTests.swift
git commit -m "feat(ios): rest timer with Live Activity and local notification"
```

---

### Task 18: Substitutes with offline fallback

**Files:**
- Create: `ios/Eddy/Features/Workout/Substitutes.swift`
- Test: `ios/EddyTests/SubstituteTests.swift`

**Interfaces:**
- Consumes: `SubstitutesAPI`, `SubstituteDTO`, `APIError` (Task 9); `Exercise`, `EquipmentProfile` (Tasks 5–6).
- Produces:
  - `struct ExerciseFacts: Equatable, Sendable { id; name; category; equipment: [String]; primary: Set<String>; secondary: Set<String>; init(…); init(_ e: Exercise) }`.
  - `enum SubstituteFinder { static func local(for: ExerciseFacts, candidates: [ExerciseFacts], availableEquipment: Set<String>?, limit: Int = 10) -> [SubstituteDTO] }`. The score is Jaccard(primary) + 0.5 × Jaccard(secondary) + 0.1 for the same category. Candidates need at least one shared primary muscle and all of their equipment in the profile (bodyweight always fits).
  - `@MainActor struct SubstitutesService { let api: (any SubstitutesAPI)?; let context: ModelContext; func substitutes(for exerciseId: String, profileId: UUID?) async -> (items: [SubstituteDTO], offline: Bool); func localSubstitutes(for:profileId:) throws -> [SubstituteDTO] }`. It asks the server first and falls back to local matching on any error (offline, or a 404 for a custom exercise that has not synced yet).

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/SubstituteTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SubstituteTests {
    let bench = ExerciseFacts(id: "bench", name: "Bench", category: "strength", equipment: ["barbell"],
                              primary: ["chest"], secondary: ["triceps", "front_delts"])
    let candidates = [
        ExerciseFacts(id: "db-bench", name: "DB Bench", category: "strength", equipment: ["dumbbell"], primary: ["chest"], secondary: ["triceps"]),
        ExerciseFacts(id: "pushups", name: "Pushups", category: "strength", equipment: [], primary: ["chest"], secondary: ["triceps", "front_delts"]),
        ExerciseFacts(id: "dips", name: "Dips", category: "calisthenics", equipment: ["dip_bars"], primary: ["chest", "triceps"], secondary: []),
        ExerciseFacts(id: "squat", name: "Squat", category: "strength", equipment: ["barbell"], primary: ["quads"], secondary: []),
        ExerciseFacts(id: "bench", name: "Bench", category: "strength", equipment: ["barbell"], primary: ["chest"], secondary: []),
    ]

    @Test func scoresBySharedMusclesAndExcludesSelf() {
        let result = SubstituteFinder.local(for: bench, candidates: candidates, availableEquipment: nil)
        #expect(result.map(\.exerciseId) == ["pushups", "db-bench", "dips"])
        #expect(result[0].score == 1.6)
    }

    @Test func filtersByProfileEquipmentButKeepsBodyweight() {
        let result = SubstituteFinder.local(for: bench, candidates: candidates, availableEquipment: ["dumbbell"])
        #expect(result.map(\.exerciseId) == ["pushups", "db-bench"])
    }

    @Test func serviceFallsBackToLocalWhenOffline() async throws {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench", equipment: ["barbell"], muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "pushups", name: "Pushups", muscles: [.init(muscleId: "chest", role: .primary)]))
        try context.save()
        let offline = SubstitutesService(api: OfflineSubstitutesAPI(), context: context)
        let result = await offline.substitutes(for: "bench", profileId: nil)
        #expect(result.offline)
        #expect(result.items.map(\.exerciseId) == ["pushups"])

        let online = SubstitutesService(api: FixedSubstitutesAPI(), context: context)
        let remote = await online.substitutes(for: "bench", profileId: nil)
        #expect(!remote.offline)
        #expect(remote.items.map(\.exerciseId) == ["server-pick"])
    }
}

struct OfflineSubstitutesAPI: SubstitutesAPI {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] { throw APIError.transport("offline") }
}

struct FixedSubstitutesAPI: SubstitutesAPI {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] {
        [SubstituteDTO(exerciseId: "server-pick", name: "Server pick", score: 0.9)]
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/SubstituteTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'ExerciseFacts' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/Features/Workout/Substitutes.swift`:

```swift
import Foundation
import SwiftData

/// Minimal exercise facts needed to score substitutes.
struct ExerciseFacts: Equatable, Sendable {
    var id: String
    var name: String
    var category: String
    var equipment: [String]
    var primary: Set<String>
    var secondary: Set<String>

    init(id: String, name: String, category: String, equipment: [String], primary: Set<String>, secondary: Set<String>) {
        self.id = id; self.name = name; self.category = category; self.equipment = equipment
        self.primary = primary; self.secondary = secondary
    }

    init(_ e: Exercise) {
        self.init(id: e.id, name: e.name, category: e.category, equipment: e.equipment,
                  primary: Set(e.primaryMuscleIds), secondary: Set(e.secondaryMuscleIds))
    }
}

enum SubstituteFinder {
    /// Offline fallback for GET /v1/exercises/:id/substitutes: same primary muscles, equipment available.
    /// score = Jaccard(primary) + 0.5 × Jaccard(secondary) + 0.1 if same category.
    static func local(for target: ExerciseFacts, candidates: [ExerciseFacts],
                      availableEquipment: Set<String>?, limit: Int = 10) -> [SubstituteDTO] {
        func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
            let union = a.union(b)
            return union.isEmpty ? 0 : Double(a.intersection(b).count) / Double(union.count)
        }
        func available(_ c: ExerciseFacts) -> Bool {
            guard let availableEquipment else { return true }
            return Set(c.equipment).isSubset(of: availableEquipment)
        }
        var scored: [SubstituteDTO] = []
        for c in candidates where c.id != target.id && !c.primary.isDisjoint(with: target.primary) && available(c) {
            var score = jaccard(c.primary, target.primary)
            score += 0.5 * jaccard(c.secondary, target.secondary)
            if c.category == target.category { score += 0.1 }
            scored.append(SubstituteDTO(exerciseId: c.id, name: c.name, score: (score * 1000).rounded() / 1000))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }
        return Array(scored.prefix(limit))
    }
}

/// Server substitutes first; local muscle matching when offline or on any error.
@MainActor
struct SubstitutesService {
    let api: (any SubstitutesAPI)?
    let context: ModelContext

    func substitutes(for exerciseId: String, profileId: UUID?) async -> (items: [SubstituteDTO], offline: Bool) {
        if let api, let remote = try? await api.substitutes(exerciseId: exerciseId, profileId: profileId) {
            return (remote, false)
        }
        return ((try? localSubstitutes(for: exerciseId, profileId: profileId)) ?? [], true)
    }

    func localSubstitutes(for exerciseId: String, profileId: UUID?) throws -> [SubstituteDTO] {
        guard let target = try Exercise.find(id: exerciseId, in: context) else { return [] }
        let all = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.deletedAt == nil }))
        let equipment = try profileId.flatMap { try EquipmentProfile.find(id: $0, in: context) }.map { Set($0.equipment) }
        return SubstituteFinder.local(for: ExerciseFacts(target), candidates: all.map(ExerciseFacts.init),
                                      availableEquipment: equipment)
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/SubstituteTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 3 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Workout/Substitutes.swift ios/EddyTests/SubstituteTests.swift
git commit -m "feat(ios): exercise substitutes with offline muscle matching"
```

---

### Task 19: AppModel (service owner, live session, sign-out) and UI-test fixtures

**Files:**
- Create: `ios/Eddy/App/AppModel.swift`, `ios/Eddy/App/UITestSeeder.swift`
- Test: `ios/EddyTests/AppShellTests.swift`

**Interfaces:**
- Consumes: everything in Core (Tasks 2–12); `WorkoutSession` (Task 16); `WorkoutSummary` (Task 14); `RestTimerController`, `SystemRestAlertPresenter`, `NoopRestAlertPresenter` (Task 17); `AppConfig` (Task 1).
- Produces:
  - `@MainActor final class SessionExpiryRelay` (forwards `APIClient`'s expiry callback to the `AuthManager` that is created after it).
  - `@MainActor @Observable final class AppModel` with:
    - `let container: ModelContainer`, `let auth: AuthManager`, `let api: APIClient`, `let restTimer: RestTimerController`, `let isUITesting: Bool`, `let syncEngine: SyncEngine?` (nil in UI-testing mode), `let reference: ReferenceLoader`;
    - `var activeSession: WorkoutSession?`, `private(set) var isSyncing`, `private(set) var lastSyncError: String?`, `var context: ModelContext`;
    - `init(uiTesting: Bool = AppConfig.isUITesting)`;
    - `func refresh() async` (reference delta, then sync; no-op when signed out) and `func syncNow() async`;
    - `var settings: UserSettings?`, `var formatter: UnitFormatter`;
    - `func startEmptyWorkout()`, `func startWorkout(routine: Routine)` (both ignored while a workout runs), `func finishActiveWorkout() -> WorkoutSummary?` (finishes and starts a sync), `func closeFinishedWorkout()`, `func discardActiveWorkout()`;
    - `func todaysProfileId(now: Date = .now) -> UUID?` (the profile whose `defaultWeekdays` contain today's ISO weekday in the user's time zone);
    - `func signOut() async` (sync once, then deviation 4).
  - UI-testing mode (`-eddy-ui-testing`): in-memory store, `InMemoryTokenStore` signed in as `UITestSeeder.userId`, no sync engine, no reference API, `NoopRestAlertPresenter`, fixtures from `UITestSeeder.seed(_:)`.
  - `enum UITestSeeder { static let userId: UUID; static let benchId = "ui-bench-press"; static let routineName = "Push Day"; @MainActor static func seed(_: ModelContext) throws }`. It seeds two muscles, "Bench Press (UI Test)", "Push-up (UI Test)", settings with 90 s default rest, the "Push Day" routine (bench, 2 × 8–10 @2, rest 60 s) and a finished workout two days ago with bench 60 kg × 8 × 2.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/AppShellTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct AppShellTests {
    @Test func uiTestingModeIsSignedInSeededAndOffline() throws {
        let app = AppModel(uiTesting: true)
        #expect(app.auth.userId == UITestSeeder.userId)
        #expect(app.syncEngine == nil)
        let routines = try app.context.fetch(FetchDescriptor<Routine>())
        #expect(routines.map(\.name) == [UITestSeeder.routineName])
        #expect(try Workout.recentFinished(limit: 5, in: app.context).count == 1)
        #expect(app.settings?.defaultRestS == 90)
    }

    @Test func startFinishAndCloseWorkout() throws {
        let app = AppModel(uiTesting: true)
        let routine = try #require(try app.context.fetch(FetchDescriptor<Routine>()).first)
        app.startWorkout(routine: routine)
        let session = try #require(app.activeSession)
        app.startEmptyWorkout()                                  // ignored while one is running
        #expect(app.activeSession === session)
        let wex = try #require(session.exercises.first)
        let set = try #require(session.sets(for: wex).first)
        try session.update(set) { $0.weightKg = 62.5; $0.reps = 8 }
        try session.complete(set)
        let summary = try #require(app.finishActiveWorkout())
        #expect(summary.completedSets == 1)
        #expect(summary.prs.map(\.exerciseId) == [UITestSeeder.benchId])
        app.closeFinishedWorkout()
        #expect(app.activeSession == nil)
        #expect(try Workout.recentFinished(limit: 5, in: app.context).first?.name == UITestSeeder.routineName)
    }

    @Test func wipeRemovesUserDataButKeepsReference() throws {
        let app = AppModel(uiTesting: true)
        app.context.insert(Exercise(id: "custom", userId: UITestSeeder.userId.wireString, name: "Mine"))
        try app.context.save()
        try LocalStore.wipeUserData(app.context)
        #expect(try app.context.fetch(FetchDescriptor<Workout>()).isEmpty)
        #expect(try app.context.fetch(FetchDescriptor<Routine>()).isEmpty)
        #expect(try Exercise.find(id: "custom", in: app.context) == nil)
        #expect(try Exercise.find(id: UITestSeeder.benchId, in: app.context) != nil)
    }

    @Test func todaysProfileFollowsWeekday() throws {
        let app = AppModel(uiTesting: true)
        let gym = EquipmentProfile(name: "Gym", equipment: ["barbell"], defaultWeekdays: [1, 2, 3, 4, 5])
        let home = EquipmentProfile(name: "Home", equipment: ["dumbbell"], defaultWeekdays: [6, 7], sort: 1)
        app.context.insert(gym)
        app.context.insert(home)
        try app.context.save()
        let wednesday = ISO8601.date(from: "2026-09-30T00:00:00.000Z")!    // 10:00 Wednesday in Sydney
        let saturday = ISO8601.date(from: "2026-10-03T00:00:00.000Z")!
        #expect(app.todaysProfileId(now: wednesday) == gym.id)
        #expect(app.todaysProfileId(now: saturday) == home.id)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/AppShellTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'AppModel' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement**

Create `ios/Eddy/App/UITestSeeder.swift`:

```swift
import Foundation
import SwiftData

/// Deterministic fixtures for the `-eddy-ui-testing` launch mode (in-memory store, no network).
enum UITestSeeder {
    static let userId = UUID(uuidString: "0192a000-0000-7000-8000-000000000001")!
    static let benchId = "ui-bench-press"
    static let routineName = "Push Day"

    @MainActor
    static func seed(_ context: ModelContext) throws {
        context.insert(Muscle(id: "chest", name: "Chest", region: "upper"))
        context.insert(Muscle(id: "triceps", name: "Triceps", region: "arms"))
        context.insert(Exercise(id: benchId, name: "Bench Press (UI Test)", source: "curated",
                                equipment: ["barbell"], trackingType: .weightReps,
                                muscles: [ExerciseMuscle(muscleId: "chest", role: .primary),
                                          ExerciseMuscle(muscleId: "triceps", role: .secondary)]))
        context.insert(Exercise(id: "ui-push-up", name: "Push-up (UI Test)", source: "curated",
                                trackingType: .bodyweightReps, bwFactor: 0.64,
                                muscles: [ExerciseMuscle(muscleId: "chest", role: .primary)]))
        context.insert(UserSettings(id: userId, defaultRestS: 90))

        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: benchId, restS: 60, sets: [
                TemplateSet(type: .normal, repsMin: 8, repsMax: 10, rirTarget: 2),
                TemplateSet(type: .normal, repsMin: 8, repsMax: 10, rirTarget: 2),
            ]),
        ])])
        context.insert(Routine(name: routineName, doc: doc, needsSync: false))

        // A finished workout two days ago so "previous" shows 60 kg × 8.
        let start = Date.now.addingTimeInterval(-2 * 86_400)
        let past = Workout(name: "Old Push", startedAt: start, endedAt: start.addingTimeInterval(3_600), needsSync: false)
        context.insert(past)
        let wex = WorkoutExercise(workoutId: past.id, exerciseId: benchId, sort: 0, needsSync: false)
        context.insert(wex)
        for i in 0..<2 {
            context.insert(WorkoutSet(workoutExerciseId: wex.id, sort: i, weightKg: 60, reps: 8, rir: 2,
                                      completedAt: start.addingTimeInterval(Double(600 * (i + 1))), needsSync: false))
        }
        try context.save()
    }
}
```

Create `ios/Eddy/App/AppModel.swift`:

```swift
import Foundation
import Observation
import SwiftData

/// Forwards APIClient's "session expired" callback to the AuthManager created after it.
@MainActor
final class SessionExpiryRelay {
    weak var auth: AuthManager?
    func fire() { auth?.sessionExpired() }
}

/// Owns the services and the live workout. Injected into the view tree with `.environment`.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let auth: AuthManager
    let api: APIClient
    let restTimer: RestTimerController
    let isUITesting: Bool
    @ObservationIgnored let syncEngine: SyncEngine?
    @ObservationIgnored let reference: ReferenceLoader
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let presenter: any RestAlertPresenting

    /// The in-progress workout, shown full screen while non-nil.
    var activeSession: WorkoutSession?
    private(set) var isSyncing = false
    private(set) var lastSyncError: String?

    var context: ModelContext { container.mainContext }

    init(uiTesting: Bool = AppConfig.isUITesting) {
        isUITesting = uiTesting
        let defaults = uiTesting ? UserDefaults(suiteName: "eddy.uitesting")! : .standard
        if uiTesting { defaults.removePersistentDomain(forName: "eddy.uitesting") }
        self.defaults = defaults

        do {
            container = try EddySchema.makeContainer(inMemory: uiTesting)
        } catch {
            fatalError("Could not open the Eddy store: \(error)")
        }

        let tokens: any TokenStore = uiTesting
            ? InMemoryTokenStore(AuthTokens(accessToken: "ui", refreshToken: "ui", expiresIn: 3600,
                                            userId: UITestSeeder.userId.wireString))
            : KeychainTokenStore()
        let relay = SessionExpiryRelay()
        api = APIClient(baseURL: AppConfig.apiBaseURL(), tokens: tokens, onSessionExpired: { await relay.fire() })
        auth = AuthManager(api: api, tokens: tokens)
        relay.auth = auth

        let presenter: any RestAlertPresenting = uiTesting ? NoopRestAlertPresenter() : SystemRestAlertPresenter()
        self.presenter = presenter
        restTimer = RestTimerController(presenter: presenter)

        let context = container.mainContext
        syncEngine = uiTesting ? nil : SyncEngine(context: context, api: api, defaults: defaults)
        reference = ReferenceLoader(context: context, api: uiTesting ? nil : api, defaults: defaults)

        if uiTesting {
            try? UITestSeeder.seed(context)
        } else {
            _ = try? reference.loadBundledIfNeeded()
        }
        activeSession = try? WorkoutSession.resume(in: context)
    }

    // MARK: - Lifecycle

    /// Called when signed in and whenever the app becomes active.
    func refresh() async {
        guard auth.userId != nil, let syncEngine else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            try await reference.refresh()
            try await syncEngine.sync()
            lastSyncError = nil
        } catch {
            lastSyncError = String(describing: error)
        }
    }

    func syncNow() async {
        await refresh()
    }

    // MARK: - Settings

    /// The signed-in user's settings (created with defaults if missing).
    var settings: UserSettings? {
        guard let id = auth.userId else { return nil }
        return try? UserSettings.current(userId: id, in: context)
    }

    var formatter: UnitFormatter { settings?.formatter ?? UnitFormatter(system: .metric) }

    // MARK: - Workouts

    func startEmptyWorkout() {
        guard activeSession == nil else { return }
        activeSession = try? WorkoutSession.startEmpty(profileId: todaysProfileId(), in: context)
        prepareRestTimer()
    }

    func startWorkout(routine: Routine) {
        guard activeSession == nil else { return }
        activeSession = try? WorkoutSession.start(routine: routine, defaultRestS: settings?.defaultRestS ?? 120,
                                                  profileId: todaysProfileId(), in: context)
        prepareRestTimer()
    }

    /// Finishes the live workout and starts a sync. The live screen stays up to show the
    /// returned summary until `closeFinishedWorkout()`.
    func finishActiveWorkout() -> WorkoutSummary? {
        guard let session = activeSession else { return nil }
        restTimer.skip()
        let summary = try? session.finish()
        Task { await syncNow() }
        return summary
    }

    func closeFinishedWorkout() {
        activeSession = nil
    }

    func discardActiveWorkout() {
        restTimer.skip()
        try? activeSession?.discard()
        activeSession = nil
    }

    private func prepareRestTimer() {
        restTimer.workoutName = activeSession?.workout.name ?? "Workout"
        if let presenter = presenter as? SystemRestAlertPresenter {
            Task { await presenter.requestNotificationPermission() }
        }
    }

    /// The equipment profile whose default weekdays include today (ISO 1 = Monday).
    func todaysProfileId(now: Date = .now) -> UUID? {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(identifier: settings?.timezone ?? "") ?? .current
        let weekday = cal.component(.weekday, from: now)          // 1 = Sunday
        let iso = weekday == 1 ? 7 : weekday - 1
        let profiles = (try? context.fetch(FetchDescriptor<EquipmentProfile>(
            predicate: #Predicate { $0.deletedAt == nil }, sortBy: [SortDescriptor(\.sort)]))) ?? []
        return profiles.first { $0.defaultWeekdays.contains(iso) }?.id
    }

    // MARK: - Account

    /// Pushes what it can, then signs out and clears local user data and the sync cursor.
    func signOut() async {
        if let syncEngine { _ = try? await syncEngine.sync() }
        restTimer.skip()
        activeSession = nil
        try? LocalStore.wipeUserData(context)
        defaults.removeObject(forKey: SyncEngine.cursorKey)
        auth.signOut()
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/AppShellTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 4 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/App/AppModel.swift ios/Eddy/App/UITestSeeder.swift ios/EddyTests/AppShellTests.swift
git commit -m "feat(ios): AppModel owning services, live session and sign-out reset"
```

---

### Task 20: Exercise library (search, filters, detail, custom exercises)

**Files:**
- Create: `ios/Eddy/Features/Library/ExerciseFilter.swift`, `ios/Eddy/Features/Library/ExerciseDraft.swift`
- Create: `ios/Eddy/Features/Shared/NumericField.swift`, `ios/Eddy/Features/Library/ExerciseLibraryView.swift`, `ios/Eddy/Features/Library/ExerciseDetailView.swift`, `ios/Eddy/Features/Library/ExerciseEditorView.swift`
- Test: `ios/EddyTests/LibraryTests.swift`

**Interfaces:**
- Consumes: `Exercise`, `Muscle` (Task 5); `EquipmentCatalog`, `ExerciseCategory`, `TrackingType`, `MuscleRole` (Task 3); `UnitFormatter` (Task 2); `AppModel` (Task 19, environment).
- Produces:
  - `struct ExerciseQuery: Equatable { var text = ""; var muscle: String?; var equipment: String?; var category: ExerciseCategory? }`; `enum ExerciseFilter { static func apply(_: ExerciseQuery, to: [Exercise]) -> [Exercise]; static func normalize(_: String) -> String }`. Every token must match the name or an alias, case- and diacritic-insensitively. Muscle matches primary or secondary. `equipment == EquipmentCatalog.bodyweightFilter` matches `[]`. Deleted rows are hidden. Name-prefix matches come first, then alphabetical order.
  - `struct ExerciseDraft: Equatable { name; category; equipment: Set<String>; trackingType; roles: [String: MuscleRole]; instructions; bwFactor; straightArm; eccentricHeavy; init(name:); init(exercise:); var validationMessage: String?; var muscles: [ExerciseMuscle]; @MainActor func save(into: Exercise?, userId: UUID, in: ModelContext, now: Date = .now) throws -> Exercise }`. A new exercise gets a UUIDv7 id, `source = "custom"` and `userId = userId.wireString`, and is marked for sync. A `bodyweight_reps` exercise defaults `bwFactor` to 1.0.
  - `NumericField(placeholder:initial:keyboard:onChange:)` (keeps its own text while typing; `static func parse(_:) -> Double?` accepts `,` decimals), `WeightField(label:kg:formatter:)` (shows the user's unit and stores kg), `IntField(label:value:)`, `DoubleField(label:value:)`.
  - Views: `ExerciseListContent(onSelect: ((Exercise) -> Void)?)`, `ExerciseRow`, `ExerciseLibraryView`, `ExercisePickerView(onPick:)` (a modal that dismisses after a pick), `ExerciseDetailView(exercise:)` (media, facts, muscles, numbered instructions, edit and delete for custom exercises), `ExerciseEditorView(exercise:initialName:onSave:)`.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/LibraryTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ExerciseFilterTests {
    func sample() -> [Exercise] {
        [
            Exercise(id: "bench", name: "Barbell Bench Press", source: "free-exercise-db", equipment: ["barbell"],
                     muscles: [.init(muscleId: "chest", role: .primary), .init(muscleId: "triceps", role: .secondary)],
                     aliases: ["bench press (barbell)"]),
            Exercise(id: "db-bench", name: "Dumbbell Bench Press", source: "free-exercise-db", equipment: ["dumbbell", "bench"],
                     muscles: [.init(muscleId: "chest", role: .primary)]),
            Exercise(id: "pushups", name: "Pushups", source: "free-exercise-db", category: .calisthenics,
                     trackingType: .bodyweightReps, muscles: [.init(muscleId: "chest", role: .primary)], aliases: ["push-up"]),
            Exercise(id: "squat", name: "Barbell Squat", source: "free-exercise-db", equipment: ["barbell"],
                     muscles: [.init(muscleId: "quads", role: .primary)]),
            Exercise(id: "pike", name: "Pike Stretch", source: "curated", category: .stretch, trackingType: .hold,
                     muscles: [.init(muscleId: "hamstrings", role: .primary)]),
        ]
    }

    @Test func emptyQueryReturnsAllAlphabetically() {
        #expect(ExerciseFilter.apply(ExerciseQuery(), to: sample()).map(\.id) == ["bench", "squat", "db-bench", "pike", "pushups"])
    }

    @Test func allTokensMustMatchNameOrAlias() {
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "bench bar"), to: sample()).map(\.id) == ["bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "push up"), to: sample()).map(\.id) == ["pushups"])
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "BÉNCH"), to: sample()).count == 2)
    }

    @Test func prefixMatchesRankFirst() {
        #expect(ExerciseFilter.apply(ExerciseQuery(text: "dumbbell"), to: sample()).first?.id == "db-bench")
    }

    @Test func filtersByMuscleEquipmentCategory() {
        #expect(ExerciseFilter.apply(ExerciseQuery(muscle: "triceps"), to: sample()).map(\.id) == ["bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(muscle: "chest", equipment: "barbell"), to: sample()).map(\.id) == ["bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(category: .stretch), to: sample()).map(\.id) == ["pike"])
        #expect(ExerciseFilter.apply(ExerciseQuery(equipment: "bench"), to: sample()).map(\.id) == ["db-bench"])
        #expect(ExerciseFilter.apply(ExerciseQuery(equipment: EquipmentCatalog.bodyweightFilter), to: sample()).map(\.id) == ["pike", "pushups"])
    }

    @Test func hidesDeleted() {
        let list = sample()
        list[0].deletedAt = .now
        #expect(!ExerciseFilter.apply(ExerciseQuery(), to: list).contains { $0.id == "bench" })
    }
}

@MainActor
struct ExerciseDraftTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func validation() {
        var d = ExerciseDraft()
        #expect(d.validationMessage == "Enter a name.")
        d.name = "Ring Row"
        #expect(d.validationMessage == "Pick at least one primary muscle.")
        d.roles["lats"] = .secondary
        #expect(d.validationMessage != nil)
        d.roles["upper_back"] = .primary
        #expect(d.validationMessage == nil)
        #expect(d.muscles.map(\.muscleId) == ["upper_back", "lats"])
    }

    @Test func savesNewCustomExerciseMarkedForSync() throws {
        let context = try makeContext()
        var d = ExerciseDraft(name: "  Ring Row ")
        d.category = .calisthenics
        d.equipment = ["rings"]
        d.trackingType = .bodyweightReps
        d.roles = ["upper_back": .primary, "biceps": .secondary]
        d.instructions = "Hang under rings\n\n  Row chest to rings  "
        let e = try d.save(into: nil, userId: userId, in: context, now: t0)
        #expect(e.name == "Ring Row")
        #expect(e.userId == userId.wireString)
        #expect(e.isCustom)
        #expect(e.source == "custom")
        #expect(e.needsSync)
        #expect(e.bwFactor == 1.0)
        #expect(e.instructions == ["Hang under rings", "Row chest to rings"])
        #expect(e.equipment == ["rings"])
        #expect(Array(e.id)[14] == "7")
        #expect(try Exercise.fetchDirty(in: context).map(\.id) == [e.id])
    }

    @Test func editsExistingExercise() throws {
        let context = try makeContext()
        var d = ExerciseDraft(name: "Ring Row")
        d.roles = ["upper_back": .primary]
        let e = try d.save(into: nil, userId: userId, in: context, now: t0)
        var edit = ExerciseDraft(exercise: e)
        edit.trackingType = .hold
        try edit.save(into: e, userId: userId, in: context, now: t0.addingTimeInterval(10))
        #expect(e.tracking == .hold)
        #expect(e.updatedAt == t0.addingTimeInterval(10))
        #expect(try context.fetch(FetchDescriptor<Exercise>()).count == 1)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/ExerciseFilterTests EddyTests/ExerciseDraftTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'ExerciseFilter' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the filter and the draft**

Create `ios/Eddy/Features/Library/ExerciseFilter.swift`:

```swift
import Foundation

/// Library search state.
struct ExerciseQuery: Equatable, Sendable {
    var text = ""
    var muscle: String?
    var equipment: String?
    var category: ExerciseCategory?
}

enum ExerciseFilter {
    /// Every whitespace-separated token must appear in the name or an alias (case- and
    /// diacritic-insensitive). Muscle matches primary or secondary. Deleted rows are hidden.
    /// Results: names starting with the query first, then alphabetical.
    static func apply(_ q: ExerciseQuery, to exercises: [Exercise]) -> [Exercise] {
        let tokens = normalize(q.text).split(separator: " ").map(String.init)
        let needle = normalize(q.text)
        return exercises
            .filter { $0.deletedAt == nil }
            .filter { e in
                if let c = q.category, e.category != c.rawValue { return false }
                if let eq = q.equipment {
                    if eq == EquipmentCatalog.bodyweightFilter ? !e.equipment.isEmpty : !e.equipment.contains(eq) { return false }
                }
                if let m = q.muscle, !e.muscles.contains(where: { $0.muscleId == m }) { return false }
                guard !tokens.isEmpty else { return true }
                let haystack = ([e.name] + e.aliases).map(normalize).joined(separator: " | ")
                return tokens.allSatisfy { haystack.contains($0) }
            }
            .sorted { a, b in
                let ap = !needle.isEmpty && normalize(a.name).hasPrefix(needle)
                let bp = !needle.isEmpty && normalize(b.name).hasPrefix(needle)
                if ap != bp { return ap }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .init(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
```

Create `ios/Eddy/Features/Library/ExerciseDraft.swift`:

```swift
import Foundation
import SwiftData

/// Editable custom exercise.
struct ExerciseDraft: Equatable {
    var name = ""
    var category: ExerciseCategory = .strength
    /// Empty = bodyweight.
    var equipment: Set<String> = []
    var trackingType: TrackingType = .weightReps
    /// muscle_id → role. Absent means "not worked".
    var roles: [String: MuscleRole] = [:]
    var instructions = ""
    var bwFactor: Double?
    var straightArm = false
    var eccentricHeavy = false

    init(name: String = "") { self.name = name }

    init(exercise e: Exercise) {
        name = e.name
        category = e.categoryKind
        equipment = Set(e.equipment)
        trackingType = e.tracking
        roles = Dictionary(e.muscles.map { ($0.muscleId, $0.role) }, uniquingKeysWith: { a, _ in a })
        instructions = e.instructions.joined(separator: "\n")
        bwFactor = e.bwFactor
        straightArm = e.straightArm
        eccentricHeavy = e.eccentricHeavy
    }

    /// nil when saveable.
    var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a name." }
        if !roles.values.contains(.primary) { return "Pick at least one primary muscle." }
        return nil
    }

    var muscles: [ExerciseMuscle] {
        roles.map { ExerciseMuscle(muscleId: $0.key, role: $0.value) }
            .sorted { ($0.role == .primary ? 0 : 1, $0.muscleId) < ($1.role == .primary ? 0 : 1, $1.muscleId) }
    }

    /// Creates a new custom exercise (UUIDv7 id) or updates `existing`. Marks it for sync.
    @MainActor
    @discardableResult
    func save(into existing: Exercise?, userId: UUID, in context: ModelContext, now: Date = .now) throws -> Exercise {
        let ex = existing ?? {
            let e = Exercise(id: UUIDv7.string(at: now), userId: userId.wireString, name: name, source: "custom",
                             createdAt: now, updatedAt: now)
            context.insert(e)
            return e
        }()
        ex.name = name.trimmingCharacters(in: .whitespaces)
        ex.category = category.rawValue
        ex.equipment = equipment.sorted()
        ex.trackingType = trackingType.rawValue
        ex.muscles = muscles
        ex.instructions = instructions.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        ex.bwFactor = trackingType == .bodyweightReps ? (bwFactor ?? 1.0) : bwFactor
        ex.straightArm = straightArm
        ex.eccentricHeavy = eccentricHeavy
        ex.touch(at: now)
        try context.save()
        return ex
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/ExerciseFilterTests EddyTests/ExerciseDraftTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 8 tests in 2 suites passed`.

- [ ] **Step 5: Add the shared numeric inputs and the library screens**

Create `ios/Eddy/Features/Shared/NumericField.swift`:

```swift
import SwiftUI

/// Text field bound to an optional number. Keeps its own text while typing so partial input
/// like "62." is not reformatted, and writes the parsed value on every change.
struct NumericField: View {
    let placeholder: String
    let initial: String
    let keyboard: UIKeyboardType
    let onChange: (String) -> Void
    @State private var text: String

    init(placeholder: String, initial: String, keyboard: UIKeyboardType = .decimalPad, onChange: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.initial = initial
        self.keyboard = keyboard
        self.onChange = onChange
        _text = State(initialValue: initial)
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 52, maxWidth: 80)
            .onChange(of: text) { _, new in onChange(new) }
            .onChange(of: initial) { _, new in
                if Self.parse(new) != Self.parse(text) { text = new }
            }
    }

    /// Accepts "62.5" and "62,5".
    static func parse(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }
}

/// Weight input in the user's unit; stores kg.
struct WeightField: View {
    let label: String
    @Binding var kg: Double?
    let formatter: UnitFormatter
    var body: some View {
        NumericField(placeholder: label, initial: formatter.inputString(kg: kg)) { text in
            kg = NumericField.parse(text).map(formatter.kg(fromInput:))
        }
    }
}

struct IntField: View {
    let label: String
    @Binding var value: Int?
    var body: some View {
        NumericField(placeholder: label, initial: value.map(String.init) ?? "", keyboard: .numberPad) { text in
            value = NumericField.parse(text).map { Int($0) }
        }
    }
}

struct DoubleField: View {
    let label: String
    @Binding var value: Double?
    var body: some View {
        NumericField(placeholder: label, initial: value.map { UnitFormatter.trim($0) } ?? "") { text in
            value = NumericField.parse(text)
        }
    }
}
```

Create `ios/Eddy/Features/Library/ExerciseLibraryView.swift`:

```swift
import SwiftData
import SwiftUI

/// Searchable, filterable list of exercises. Used as the library screen and as a picker.
struct ExerciseListContent: View {
    let onSelect: ((Exercise) -> Void)?
    @Query(filter: #Predicate<Exercise> { $0.deletedAt == nil }, sort: \Exercise.name)
    private var exercises: [Exercise]
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var query = ExerciseQuery()
    @State private var creating = false

    var body: some View {
        let results = ExerciseFilter.apply(query, to: exercises)
        List {
            Section {
                filterBar
            }
            Section("\(results.count) exercises") {
                ForEach(results) { e in
                    if let onSelect {
                        Button { onSelect(e) } label: { ExerciseRow(exercise: e) }
                            .accessibilityIdentifier("pick-\(e.id)")
                    } else {
                        NavigationLink { ExerciseDetailView(exercise: e) } label: { ExerciseRow(exercise: e) }
                    }
                }
            }
        }
        .searchable(text: $query.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .toolbar {
            Button { creating = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("New custom exercise")
        }
        .sheet(isPresented: $creating) {
            ExerciseEditorView(exercise: nil, initialName: query.text) { created in onSelect?(created) }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                Menu {
                    Button("Any muscle") { query.muscle = nil }
                    ForEach(muscles) { m in Button(m.name) { query.muscle = m.id } }
                } label: { chip(query.muscle.flatMap { id in muscles.first { $0.id == id }?.name } ?? "Muscle") }
                Menu {
                    Button("Any equipment") { query.equipment = nil }
                    Button("Bodyweight") { query.equipment = EquipmentCatalog.bodyweightFilter }
                    ForEach(EquipmentCatalog.all, id: \.self) { e in Button(EquipmentCatalog.title(e)) { query.equipment = e } }
                } label: { chip(query.equipment.map(EquipmentCatalog.title) ?? "Equipment") }
                Menu {
                    Button("Any category") { query.category = nil }
                    ForEach(ExerciseCategory.allCases, id: \.self) { c in Button(c.title) { query.category = c } }
                } label: { chip(query.category?.title ?? "Category") }
                if query != ExerciseQuery(text: query.text) {
                    Button("Clear") { query = ExerciseQuery(text: query.text) }.font(.subheadline)
                }
            }
        }
    }

    private func chip(_ title: String) -> some View {
        Text(title).font(.subheadline)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.quaternary, in: Capsule())
    }
}

struct ExerciseRow: View {
    let exercise: Exercise
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(exercise.name).font(.body)
                if exercise.isCustom { Text("Custom").font(.caption2).padding(3).background(.tint.opacity(0.2), in: .rect(cornerRadius: 4)) }
            }
            Text("\(exercise.primaryMuscleIds.joined(separator: ", ")) · \(EquipmentCatalog.describe(exercise.equipment))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ExerciseLibraryView: View {
    var body: some View {
        ExerciseListContent(onSelect: nil)
            .navigationTitle("Exercises")
    }
}

/// Modal picker that returns one exercise and dismisses.
struct ExercisePickerView: View {
    let onPick: (Exercise) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ExerciseListContent { e in
                onPick(e)
                dismiss()
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
```

Create `ios/Eddy/Features/Library/ExerciseDetailView.swift`:

```swift
import SwiftData
import SwiftUI

struct ExerciseDetailView: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var editing = false

    var body: some View {
        List {
            if !exercise.media.isEmpty {
                Section {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(exercise.media.filter { $0.kind != .video }, id: \.url) { item in
                                AsyncImage(url: URL(string: item.url)) { image in
                                    image.resizable().scaledToFit()
                                } placeholder: {
                                    ProgressView()
                                }
                                .frame(width: 240, height: 180)
                                .clipShape(.rect(cornerRadius: 8))
                            }
                        }
                    }
                    if let credit = exercise.media.compactMap(\.credit).first {
                        Text(credit).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                LabeledContent("Category", value: exercise.categoryKind.title)
                LabeledContent("Equipment", value: EquipmentCatalog.describe(exercise.equipment))
                LabeledContent("Tracking", value: exercise.tracking.title)
                if let level = exercise.level { LabeledContent("Level", value: level.capitalized) }
                if let bw = exercise.bwFactor { LabeledContent("Bodyweight factor", value: UnitFormatter.trim(bw, maxFractionDigits: 2)) }
            }
            Section("Muscles") {
                ForEach(exercise.muscles, id: \.muscleId) { m in
                    LabeledContent(muscles.first { $0.id == m.muscleId }?.name ?? m.muscleId, value: m.role.rawValue.capitalized)
                }
            }
            if !exercise.instructions.isEmpty {
                Section("Instructions") {
                    ForEach(Array(exercise.instructions.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top) {
                            Text("\(i + 1).").foregroundStyle(.secondary)
                            Text(step)
                        }
                    }
                }
            }
            if exercise.isCustom {
                Section {
                    Button("Delete exercise", role: .destructive) {
                        exercise.markDeleted()
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(exercise.name)
        .toolbar {
            if exercise.isCustom { Button("Edit") { editing = true } }
        }
        .sheet(isPresented: $editing) { ExerciseEditorView(exercise: exercise, initialName: "") { _ in } }
    }
}
```

Create `ios/Eddy/Features/Library/ExerciseEditorView.swift`:

```swift
import SwiftData
import SwiftUI

/// Create or edit a custom exercise: muscles with roles and tracking type.
struct ExerciseEditorView: View {
    let exercise: Exercise?
    let onSave: (Exercise) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var draft: ExerciseDraft

    init(exercise: Exercise?, initialName: String, onSave: @escaping (Exercise) -> Void) {
        self.exercise = exercise
        self.onSave = onSave
        _draft = State(initialValue: exercise.map(ExerciseDraft.init(exercise:)) ?? ExerciseDraft(name: initialName))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name).accessibilityIdentifier("exerciseName")
                    Picker("Category", selection: $draft.category) {
                        ForEach(ExerciseCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("Tracking", selection: $draft.trackingType) {
                        ForEach(TrackingType.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if draft.trackingType == .bodyweightReps {
                        LabeledContent("Bodyweight factor") {
                            DoubleField(label: "1.0", value: $draft.bwFactor)
                        }
                    }
                    Toggle("Straight-arm", isOn: $draft.straightArm)
                    Toggle("Eccentric-heavy", isOn: $draft.eccentricHeavy)
                }
                Section("Equipment (none = bodyweight)") {
                    ForEach(EquipmentCatalog.all, id: \.self) { e in
                        Toggle(EquipmentCatalog.title(e), isOn: Binding(
                            get: { draft.equipment.contains(e) },
                            set: { if $0 { draft.equipment.insert(e) } else { draft.equipment.remove(e) } }))
                    }
                }
                Section("Muscles") {
                    ForEach(muscles) { m in
                        Picker(m.name, selection: Binding(
                            get: { draft.roles[m.id] },
                            set: { draft.roles[m.id] = $0 })) {
                            Text("–").tag(MuscleRole?.none)
                            Text("Primary").tag(MuscleRole?.some(.primary))
                            Text("Secondary").tag(MuscleRole?.some(.secondary))
                        }
                    }
                }
                Section("Instructions (one step per line)") {
                    TextEditor(text: $draft.instructions).frame(minHeight: 100)
                }
                if let message = draft.validationMessage {
                    Section { Text(message).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(exercise == nil ? "New exercise" : "Edit exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(draft.validationMessage != nil)
                }
            }
        }
    }

    private func save() {
        guard let userId = app.auth.userId,
              let saved = try? draft.save(into: exercise, userId: userId, in: context) else { return }
        onSave(saved)
        dismiss()
    }
}
```

- [ ] **Step 6: Build and run every unit test**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 116 tests in 28 suites passed` (the new views compile under strict concurrency).

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Features/Library ios/Eddy/Features/Shared ios/EddyTests/LibraryTests.swift
git commit -m "feat(ios): exercise library with search, filters, detail and custom exercises"
```

---

### Task 21: Hevy import (preview → map → commit → sync)

**Files:**
- Create: `ios/Eddy/Features/Import/HevyImportModel.swift`, `ios/Eddy/Features/Import/HevyImportView.swift`
- Test: `ios/EddyTests/HevyImportModelTests.swift`

**Interfaces:**
- Consumes: `HevyImportAPI`, `HevyPreview`, `HevyUnmatched`, `HevySuggestion`, `HevyCommitBody`, `HevyCommitResult`, `APIError` (Task 9); `AppModel` (Task 19); `ExercisePickerView`, `ExerciseEditorView` (Task 20).
- Produces:
  - `@MainActor @Observable final class HevyImportModel { enum Phase: Equatable { idle, uploading, preview(HevyPreview), committing, done(HevyCommitResult), failed(String) }; private(set) var phase; var mappings: [String: String]; init(api: any HevyImportAPI, sync: @escaping () async throws -> Void); var preview: HevyPreview?; var unmappedNames: [String]; var canCommit: Bool; func loadPreview(csv: Data) async; func map(_ hevyName: String, to exerciseId: String?); func commit() async; func reset() }`.
  - The preview pre-selects each name's best suggestion. `commit()` syncs **before** the commit, so custom exercises created while mapping exist on the server (M1a rejects unknown `exercise_id`s with 400). It sends only the unmatched names' mappings, then syncs again to pull the imported workouts. Server error messages are shown as-is; being offline gets a plain-language message.
  - `HevyImportView` (Settings → Import from Hevy). It uses `.fileImporter` (CSV or plain text) with security-scoped access. Each unmatched name has a menu of suggestions (with scores), "Search library…" and "Create custom exercise…".

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/HevyImportModelTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

final class FakeHevyAPI: HevyImportAPI {
    let log: Locked<[String]>
    let preview: HevyPreview
    init(log: Locked<[String]>, preview: HevyPreview) {
        self.log = log
        self.preview = preview
    }
    func hevyPreview(csv: Data) async throws -> HevyPreview {
        log.mutate { $0.append("preview \(csv.count)") }
        return preview
    }
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult {
        log.mutate { $0.append("commit \(body.mappings.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))") }
        return HevyCommitResult(importedWorkouts: 12, skippedDuplicates: 3)
    }
}

struct FailingHevyAPI: HevyImportAPI {
    func hevyPreview(csv: Data) async throws -> HevyPreview {
        throw APIError.server(status: 400, code: "bad_request", message: "Not a Hevy export")
    }
    func hevyCommit(_ body: HevyCommitBody) async throws -> HevyCommitResult { throw APIError.transport("offline") }
}

@MainActor
struct HevyImportModelTests {
    let preview = HevyPreview(importId: "imp1", workouts: 12, sets: 300, unmatched: [
        HevyUnmatched(hevyName: "Chest Fly (Band)", suggestions: [
            HevySuggestion(exerciseId: "band-fly", name: "Band Fly", score: 0.72),
            HevySuggestion(exerciseId: "cable-fly", name: "Cable Fly", score: 0.81),
        ]),
        HevyUnmatched(hevyName: "Weird Thing", suggestions: []),
    ])

    @Test func previewPrefillsBestSuggestion() async {
        let log = Locked<[String]>([])
        let model = HevyImportModel(api: FakeHevyAPI(log: log, preview: preview)) {}
        await model.loadPreview(csv: Data("csv".utf8))
        #expect(model.preview == preview)
        #expect(model.mappings == ["Chest Fly (Band)": "cable-fly"])
        #expect(model.unmappedNames == ["Weird Thing"])
        #expect(!model.canCommit)
    }

    @Test func commitSyncsBeforeAndAfter() async {
        let log = Locked<[String]>([])
        let model = HevyImportModel(api: FakeHevyAPI(log: log, preview: preview)) { log.mutate { $0.append("sync") } }
        await model.loadPreview(csv: Data("csv".utf8))
        model.map("Weird Thing", to: "custom-1")
        #expect(model.canCommit)
        await model.commit()
        #expect(model.phase == .done(HevyCommitResult(importedWorkouts: 12, skippedDuplicates: 3)))
        #expect(log.value == ["preview 3", "sync", "commit Chest Fly (Band)=cable-fly,Weird Thing=custom-1", "sync"])
    }

    @Test func surfacesServerMessage() async {
        let model = HevyImportModel(api: FailingHevyAPI()) {}
        await model.loadPreview(csv: Data())
        #expect(model.phase == .failed("Not a Hevy export"))
        model.reset()
        #expect(model.phase == .idle)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/HevyImportModelTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'HevyImportModel' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the model**

Create `ios/Eddy/Features/Import/HevyImportModel.swift`:

```swift
import Foundation
import Observation

/// Drives the Hevy CSV import: preview → map unmatched names → commit → sync.
@MainActor
@Observable
final class HevyImportModel {
    enum Phase: Equatable {
        case idle
        case uploading
        case preview(HevyPreview)
        case committing
        case done(HevyCommitResult)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// hevy_name → exercise_id chosen by the user (pre-filled with the best suggestion).
    var mappings: [String: String] = [:]
    private let api: any HevyImportAPI
    private let sync: () async throws -> Void

    /// - Parameter sync: runs a full sync. Called before commit (so custom exercises created
    ///   during mapping exist on the server) and after commit (to pull the imported workouts).
    init(api: any HevyImportAPI, sync: @escaping () async throws -> Void) {
        self.api = api
        self.sync = sync
    }

    var preview: HevyPreview? {
        if case .preview(let p) = phase { return p }
        return nil
    }

    var unmappedNames: [String] {
        (preview?.unmatched ?? []).map(\.hevyName).filter { mappings[$0] == nil }
    }

    var canCommit: Bool { preview != nil && unmappedNames.isEmpty }

    func loadPreview(csv: Data) async {
        phase = .uploading
        do {
            let p = try await api.hevyPreview(csv: csv)
            mappings = [:]
            for u in p.unmatched {
                if let best = u.suggestions.max(by: { $0.score < $1.score }) { mappings[u.hevyName] = best.exerciseId }
            }
            phase = .preview(p)
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    func map(_ hevyName: String, to exerciseId: String?) {
        mappings[hevyName] = exerciseId
    }

    func commit() async {
        guard let p = preview, canCommit else { return }
        phase = .committing
        do {
            try await sync()
            let names = Set(p.unmatched.map(\.hevyName))
            let result = try await api.hevyCommit(HevyCommitBody(importId: p.importId,
                                                                 mappings: mappings.filter { names.contains($0.key) }))
            try await sync()
            phase = .done(result)
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    func reset() {
        phase = .idle
        mappings = [:]
    }

    private static func message(_ error: Error) -> String {
        switch error as? APIError {
        case .server(_, _, let message): message
        case .transport: "You're offline. Connect to the internet to import."
        case .unauthorized: "Please sign in again."
        default: String(describing: error)
        }
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/HevyImportModelTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 3 tests in 1 suite passed`.

- [ ] **Step 5: Add the screen**

Create `ios/Eddy/Features/Import/HevyImportView.swift`:

```swift
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Import from Hevy.
struct HevyImportView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @State private var model: HevyImportModel?
    @State private var choosingFile = false
    @State private var searchingFor: String?
    @State private var creatingFor: String?

    var body: some View {
        Group {
            if let model { content(model) } else { ProgressView() }
        }
        .navigationTitle("Import from Hevy")
        .task {
            if model == nil {
                let app = app
                model = HevyImportModel(api: app.api) { try await app.syncEngine?.sync() }
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result, let model else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            Task { await model.loadPreview(csv: data) }
        }
        .sheet(item: Binding(get: { searchingFor.map(IdentifiedName.init) }, set: { searchingFor = $0?.name })) { item in
            ExercisePickerView { e in model?.map(item.name, to: e.id) }
        }
        .sheet(item: Binding(get: { creatingFor.map(IdentifiedName.init) }, set: { creatingFor = $0?.name })) { item in
            ExerciseEditorView(exercise: nil, initialName: item.name) { e in model?.map(item.name, to: e.id) }
        }
    }

    struct IdentifiedName: Identifiable {
        let name: String
        var id: String { name }
    }

    @ViewBuilder
    private func content(_ model: HevyImportModel) -> some View {
        switch model.phase {
        case .idle:
            ContentUnavailableView {
                Label("Import your Hevy history", systemImage: "square.and.arrow.down")
            } description: {
                Text("In Hevy: Profile → Settings → Export & Import Data → Export workouts. Then choose the CSV here.")
            } actions: {
                Button("Choose CSV file") { choosingFile = true }.buttonStyle(.borderedProminent)
            }
        case .uploading:
            ProgressView("Reading your export…")
        case .preview(let preview):
            List {
                Section {
                    LabeledContent("Workouts", value: "\(preview.workouts)")
                    LabeledContent("Sets", value: "\(preview.sets)")
                }
                if !preview.unmatched.isEmpty {
                    Section {
                        ForEach(preview.unmatched, id: \.hevyName) { u in
                            mappingRow(model, u)
                        }
                    } header: {
                        Text("Match these exercises")
                    } footer: {
                        Text("Your choices are remembered for future imports.")
                    }
                }
                Section {
                    Button("Import \(preview.workouts) workouts") { Task { await model.commit() } }
                        .disabled(!model.canCommit)
                    Button("Choose a different file") { choosingFile = true }
                }
            }
        case .committing:
            ProgressView("Importing and syncing…")
        case .done(let result):
            ContentUnavailableView {
                Label("Import complete", systemImage: "checkmark.circle")
            } description: {
                Text("\(result.importedWorkouts) workouts imported, \(result.skippedDuplicates) already present.")
            } actions: {
                Button("Import another file") { model.reset(); choosingFile = true }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Import failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { model.reset() }
            }
        }
    }

    private func mappingRow(_ model: HevyImportModel, _ u: HevyUnmatched) -> some View {
        let selected = model.mappings[u.hevyName]
        let selectedName = selected.flatMap { id in
            u.suggestions.first { $0.exerciseId == id }?.name ?? (try? Exercise.find(id: id, in: context))?.name
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(u.hevyName).font(.headline)
            Menu {
                ForEach(u.suggestions, id: \.exerciseId) { s in
                    Button("\(s.name) (\(Int((s.score * 100).rounded()))%)") { model.map(u.hevyName, to: s.exerciseId) }
                }
                Divider()
                Button("Search library…") { searchingFor = u.hevyName }
                Button("Create custom exercise…") { creatingFor = u.hevyName }
            } label: {
                HStack {
                    Text(selectedName ?? "Choose an exercise").foregroundStyle(selected == nil ? .red : .accentColor)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }
        }
    }
}
```

- [ ] **Step 6: Build and run every unit test**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 119 tests in 29 suites passed`.

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Features/Import ios/EddyTests/HevyImportModelTests.swift
git commit -m "feat(ios): Hevy CSV import with exercise mapping"
```

---

### Task 22: Settings (units, time zone, training status, rest, plates, bands, equipment profiles, sign out)

**Files:**
- Create: `ios/Eddy/Features/Settings/SettingsStore.swift`, `ios/Eddy/Features/Settings/SettingsView.swift`
- Test: `ios/EddyTests/SettingsStoreTests.swift`

**Interfaces:**
- Consumes: `UserSettings`, `EquipmentProfile` (Task 6); `EquipmentCatalog`, `PlateSpec`, `BandSpec` (Task 3); `LocalStore` (Task 8); `AppModel` (Task 19); `WeightField` (Task 20); `HevyImportView` (Task 21).
- Produces:
  - `@MainActor struct SettingsStore { let context; let userId: UUID; var clock; func settings() throws -> UserSettings; func update(_ edit: (UserSettings) -> Void) throws; func setPlates(_:) throws; func setBands(_:) throws; func profiles() throws -> [EquipmentProfile]; func addProfile(name:equipment:weekdays:) throws -> EquipmentProfile (@discardableResult); func updateProfile(_:name:equipment:weekdays:) throws; func deleteProfile(_:) throws; func addDefaultProfilesIfNone() throws }`. Every write touches and saves. Plates drop empty rows and sort heaviest first; bands drop unnamed rows and sort lightest first. A weekday is the default for **one** profile only, so choosing it removes it from the others.
  - Views: `SettingsView` (a sheet), `TimeZonePicker`, `PlatesView`, `BandsView`, `EquipmentProfilesView`, `EquipmentProfileEditor`, and `SettingsToolbarButton` (the gear button that Today and Train show).

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/SettingsStoreTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SettingsStoreTests {
    let userId = UUID(uuidString: "0192a000-0000-7000-8000-00000000000a")!

    @Test func updateTouchesSettings() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId, clock: { t0 })
        try store.update { $0.units = UnitSystem.imperial.rawValue; $0.defaultRestS = 90 }
        let s = try store.settings()
        #expect(s.unitSystem == .imperial)
        #expect(s.defaultRestS == 90)
        #expect(s.needsSync)
        #expect(s.updatedAt == t0)
    }

    @Test func platesAndBandsAreCleaned() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId)
        try store.setPlates([PlateSpec(kg: 5, count: 2), PlateSpec(kg: 0, count: 2), PlateSpec(kg: 20, count: 0), PlateSpec(kg: 25, count: 2)])
        #expect(try store.settings().plates == [PlateSpec(kg: 25, count: 2), PlateSpec(kg: 5, count: 2)])
        try store.setBands([BandSpec(color: " green ", kg: 30), BandSpec(color: "", kg: 5), BandSpec(color: "red", kg: 10)])
        #expect(try store.settings().bands == [BandSpec(color: "red", kg: 10), BandSpec(color: "green", kg: 30)])
    }

    @Test func profileCRUDAndExclusiveWeekdays() throws {
        let context = try makeContext()
        let store = SettingsStore(context: context, userId: userId)
        try store.addDefaultProfilesIfNone()
        try store.addDefaultProfilesIfNone()                   // idempotent
        let profiles = try store.profiles()
        #expect(profiles.map(\.name) == ["Gym", "Home", "Nothing"])
        let gym = profiles[0], home = profiles[1]
        #expect(gym.defaultWeekdays == [1, 2, 3, 4, 5])
        #expect(profiles[2].equipment == [])                   // "Nothing" = bodyweight only

        try store.updateProfile(home, name: "Home", equipment: home.equipment, weekdays: [5, 6, 7])
        #expect(home.defaultWeekdays == [5, 6, 7])
        #expect(gym.defaultWeekdays == [1, 2, 3, 4])            // Friday moved to Home
        #expect(gym.needsSync)

        try store.deleteProfile(home)
        #expect(try store.profiles().map(\.name) == ["Gym", "Nothing"])
        #expect(home.isDeleted)
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/SettingsStoreTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'SettingsStore' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the store**

Create `ios/Eddy/Features/Settings/SettingsStore.swift`:

```swift
import Foundation
import SwiftData

/// Settings and equipment-profile writes. Every write touches the row and saves.
@MainActor
struct SettingsStore {
    let context: ModelContext
    let userId: UUID
    var clock: () -> Date = { .now }

    func settings() throws -> UserSettings {
        try UserSettings.current(userId: userId, in: context)
    }

    func update(_ edit: (UserSettings) -> Void) throws {
        let s = try settings()
        edit(s)
        s.touch(at: clock())
        try context.save()
    }

    // MARK: Plates and bands

    /// Replaces the plate inventory, dropping empty rows and sorting heaviest first.
    func setPlates(_ plates: [PlateSpec]) throws {
        try update { $0.plates = plates.filter { $0.kg > 0 && $0.count > 0 }.sorted { $0.kg > $1.kg } }
    }

    /// Replaces the bands, dropping unnamed rows and sorting lightest first.
    func setBands(_ bands: [BandSpec]) throws {
        try update {
            $0.bands = bands
                .map { BandSpec(color: $0.color.trimmingCharacters(in: .whitespaces), kg: $0.kg) }
                .filter { !$0.color.isEmpty && $0.kg > 0 }
                .sorted { $0.kg < $1.kg }
        }
    }

    // MARK: Equipment profiles

    func profiles() throws -> [EquipmentProfile] {
        try context.fetch(FetchDescriptor<EquipmentProfile>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
    }

    @discardableResult
    func addProfile(name: String, equipment: [String], weekdays: [Int] = []) throws -> EquipmentProfile {
        let sort = (try profiles().map(\.sort).max() ?? -1) + 1
        let p = EquipmentProfile(name: name, equipment: equipment.sorted(), defaultWeekdays: weekdays.sorted(),
                                 sort: sort, createdAt: clock(), updatedAt: clock())
        context.insert(p)
        try context.save()
        return p
    }

    /// Updates a profile. A weekday can be the default for only one profile, so the chosen
    /// weekdays are removed from every other profile.
    func updateProfile(_ p: EquipmentProfile, name: String, equipment: [String], weekdays: [Int]) throws {
        let days = Set(weekdays)
        for other in try profiles() where other.id != p.id && !days.isDisjoint(with: other.defaultWeekdays) {
            other.defaultWeekdays = other.defaultWeekdays.filter { !days.contains($0) }
            other.touch(at: clock())
        }
        p.name = name
        p.equipment = equipment.sorted()
        p.defaultWeekdays = days.sorted()
        p.touch(at: clock())
        try context.save()
    }

    func deleteProfile(_ p: EquipmentProfile) throws {
        p.markDeleted(at: clock())
        try context.save()
    }

    /// Creates Gym, Home and Nothing when the user has no profiles.
    func addDefaultProfilesIfNone() throws {
        guard try profiles().isEmpty else { return }
        let gym = EquipmentCatalog.all.filter { $0 != "other" }
        try addProfile(name: "Gym", equipment: gym, weekdays: [1, 2, 3, 4, 5])
        try addProfile(name: "Home", equipment: ["bands", "dumbbell", "pull_up_bar"], weekdays: [6, 7])
        try addProfile(name: "Nothing", equipment: [])
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/SettingsStoreTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 3 tests in 1 suite passed`.

- [ ] **Step 5: Add the screens**

Create `ios/Eddy/Features/Settings/SettingsView.swift`:

```swift
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            if let userId = app.auth.userId, let settings = try? UserSettings.current(userId: userId, in: context) {
                form(SettingsStore(context: context, userId: userId), settings)
            } else {
                ProgressView()
            }
        }
    }

    private func form(_ store: SettingsStore, _ s: UserSettings) -> some View {
        Form {
            Section("Units and profile") {
                Picker("Units", selection: bind(store, s, \.units)) {
                    Text("Metric (kg)").tag(UnitSystem.metric.rawValue)
                    Text("Imperial (lb)").tag(UnitSystem.imperial.rawValue)
                }
                .accessibilityIdentifier("unitsPicker")
                NavigationLink {
                    TimeZonePicker(selection: bind(store, s, \.timezone))
                } label: {
                    LabeledContent("Time zone", value: s.timezone)
                }
                Picker("Training status", selection: bind(store, s, \.trainingStatus)) {
                    Text("Trained").tag("trained")
                    Text("Untrained").tag("untrained")
                }
            }
            Section("Workout") {
                Stepper(value: bind(store, s, \.defaultRestS), in: 0...600, step: 15) {
                    LabeledContent("Default rest", value: UnitFormatter.duration(Double(s.defaultRestS)))
                }
                NavigationLink("Bar and plates") { PlatesView(store: store, settings: s, formatter: s.formatter) }
                NavigationLink("Bands") { BandsView(store: store, settings: s, formatter: s.formatter) }
                NavigationLink("Equipment profiles") { EquipmentProfilesView(store: store) }
            }
            Section("Data") {
                NavigationLink("Import from Hevy") { HevyImportView() }
                Button("Sync now") { Task { await app.syncNow() } }
                LabeledContent("Pending changes", value: "\(LocalStore.pendingChanges(context))")
            }
            Section {
                Button("Sign out", role: .destructive) { confirmSignOut = true }
            }
        }
        .navigationTitle("Settings")
        .toolbar { Button("Done") { dismiss() } }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task {
                    await app.signOut()
                    dismiss()
                }
            }
        } message: {
            Text("Eddy syncs first. Anything that can't be synced is removed from this iPhone.")
        }
    }

    /// Binding that writes through SettingsStore (touch + save) on every change.
    private func bind<T>(_ store: SettingsStore, _ s: UserSettings, _ kp: ReferenceWritableKeyPath<UserSettings, T>) -> Binding<T> {
        Binding(get: { s[keyPath: kp] }, set: { v in try? store.update { $0[keyPath: kp] = v } })
    }
}

struct TimeZonePicker: View {
    @Binding var selection: String
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = TimeZone.knownTimeZoneIdentifiers.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        List(ids, id: \.self) { id in
            Button {
                selection = id
                dismiss()
            } label: {
                HStack { Text(id); Spacer(); if id == selection { Image(systemName: "checkmark") } }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Time zone")
    }
}

struct PlatesView: View {
    let store: SettingsStore
    let settings: UserSettings
    let formatter: UnitFormatter
    @State private var plates: [PlateSpec]
    @State private var barKg: Double?

    init(store: SettingsStore, settings: UserSettings, formatter: UnitFormatter) {
        self.store = store
        self.settings = settings
        self.formatter = formatter
        _plates = State(initialValue: settings.plates)
        _barKg = State(initialValue: settings.barKg)
    }

    var body: some View {
        Form {
            Section("Bar") {
                LabeledContent("Bar (\(formatter.weightUnit))") {
                    WeightField(label: formatter.weightUnit, kg: $barKg, formatter: formatter)
                }
            }
            Section {
                ForEach(plates.indices, id: \.self) { i in
                    HStack {
                        WeightField(label: formatter.weightUnit, kg: Binding(get: { plates[i].kg }, set: { plates[i].kg = $0 ?? 0 }),
                                    formatter: formatter)
                        Text(formatter.weightUnit).foregroundStyle(.secondary)
                        Stepper("× \(plates[i].count)", value: $plates[i].count, in: 0...20)
                    }
                }
                .onDelete { plates.remove(atOffsets: $0) }
                Button("Add plate", systemImage: "plus") { plates.append(PlateSpec(kg: 0, count: 2)) }
            } header: {
                Text("Plates per side")
            }
        }
        .navigationTitle("Bar and plates")
        .onDisappear {
            try? store.setPlates(plates)
            if let barKg, barKg > 0 { try? store.update { $0.barKg = barKg } }
        }
    }
}

struct BandsView: View {
    let store: SettingsStore
    let settings: UserSettings
    let formatter: UnitFormatter
    @State private var bands: [BandSpec]

    init(store: SettingsStore, settings: UserSettings, formatter: UnitFormatter) {
        self.store = store
        self.settings = settings
        self.formatter = formatter
        _bands = State(initialValue: settings.bands)
    }

    var body: some View {
        Form {
            Section {
                ForEach(bands.indices, id: \.self) { i in
                    HStack {
                        TextField("Colour", text: $bands[i].color)
                        WeightField(label: formatter.weightUnit, kg: Binding(get: { bands[i].kg }, set: { bands[i].kg = $0 ?? 0 }),
                                    formatter: formatter)
                        Text(formatter.weightUnit).foregroundStyle(.secondary)
                    }
                }
                .onDelete { bands.remove(atOffsets: $0) }
                Button("Add band", systemImage: "plus") { bands.append(BandSpec(color: "", kg: 0)) }
            } header: {
                Text("Assistance per band")
            } footer: {
                Text("Used by the assist picker on bodyweight sets.")
            }
        }
        .navigationTitle("Bands")
        .onDisappear { try? store.setBands(bands) }
    }
}

struct EquipmentProfilesView: View {
    let store: SettingsStore
    @Query(filter: #Predicate<EquipmentProfile> { $0.deletedAt == nil }, sort: \EquipmentProfile.sort)
    private var profiles: [EquipmentProfile]
    @State private var editing: EquipmentProfile?
    @State private var creating = false

    var body: some View {
        List {
            ForEach(profiles) { p in
                Button {
                    editing = p
                } label: {
                    VStack(alignment: .leading) {
                        Text(p.name).font(.headline)
                        Text(EquipmentCatalog.describe(p.equipment)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .onDelete { idx in for i in idx { try? store.deleteProfile(profiles[i]) } }
            if profiles.isEmpty {
                Button("Add Gym, Home and Nothing") { try? store.addDefaultProfilesIfNone() }
            }
        }
        .navigationTitle("Equipment profiles")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") } }
        .sheet(item: $editing) { p in EquipmentProfileEditor(store: store, profile: p) }
        .sheet(isPresented: $creating) { EquipmentProfileEditor(store: store, profile: nil) }
    }
}

struct EquipmentProfileEditor: View {
    let store: SettingsStore
    let profile: EquipmentProfile?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var equipment: Set<String>
    @State private var weekdays: Set<Int>
    private static let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    init(store: SettingsStore, profile: EquipmentProfile?) {
        self.store = store
        self.profile = profile
        _name = State(initialValue: profile?.name ?? "")
        _equipment = State(initialValue: Set(profile?.equipment ?? []))
        _weekdays = State(initialValue: Set(profile?.defaultWeekdays ?? []))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Section("Default on") {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(Self.dayNames[d - 1], isOn: Binding(get: { weekdays.contains(d) },
                                                                  set: { if $0 { weekdays.insert(d) } else { weekdays.remove(d) } }))
                    }
                }
                Section("Equipment (bodyweight is always available)") {
                    ForEach(EquipmentCatalog.all, id: \.self) { e in
                        Toggle(EquipmentCatalog.title(e), isOn: Binding(get: { equipment.contains(e) },
                                                            set: { if $0 { equipment.insert(e) } else { equipment.remove(e) } }))
                    }
                }
            }
            .navigationTitle(profile == nil ? "New profile" : "Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let profile {
                            try? store.updateProfile(profile, name: name, equipment: Array(equipment), weekdays: Array(weekdays))
                        } else if let p = try? store.addProfile(name: name, equipment: Array(equipment)) {
                            try? store.updateProfile(p, name: name, equipment: Array(equipment), weekdays: Array(weekdays))
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Toolbar button that opens Settings; shown on Today and Train.
struct SettingsToolbarButton: View {
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("openSettings")
            .sheet(isPresented: $showing) { SettingsView() }
    }
}
```

- [ ] **Step 6: Build and run every unit test**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 122 tests in 30 suites passed`.

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Features/Settings ios/EddyTests/SettingsStoreTests.swift
git commit -m "feat(ios): settings for units, plates, bands, equipment profiles and sign-out"
```

---

### Task 23: Routine and folder store

**Files:**
- Create: `ios/Eddy/Features/Train/RoutineStore.swift`
- Test: `ios/EddyTests/RoutineStoreTests.swift`

**Interfaces:**
- Consumes: `Routine`, `RoutineFolder` (Task 7); `TemplateDoc` (Task 4).
- Produces: `@MainActor struct RoutineStore { let context; var clock; func folders() throws -> [RoutineFolder]; func routines(in folderId: UUID?) throws -> [Routine]; func createFolder(name:) throws -> RoutineFolder; func renameFolder(_:to:) throws; func deleteFolder(_:) throws (routines move to "no folder"); func moveFolders(from:to:) throws; func createRoutine(name:folderId:notes:doc:) throws -> Routine; func deleteRoutine(_:) throws; func duplicate(_:) throws -> Routine; func move(_:toFolder:) throws; func moveRoutines(in:from:to:) throws }`. It returns non-deleted rows only; every write touches and saves; deletes are tombstones. Task 24 adds `save(_ draft: RoutineDraft, into:)` once `RoutineDraft` exists.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/RoutineStoreTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct RoutineStoreTests {
    @Test func foldersAndRoutinesCRUD() throws {
        let context = try makeContext()
        let store = RoutineStore(context: context)
        let push = try store.createFolder(name: " Push ")
        let pull = try store.createFolder(name: "Pull")
        #expect(push.name == "Push")
        #expect(push.sort == 0)
        #expect(pull.sort == 1)

        let a = try store.createRoutine(name: "Push A", folderId: push.id)
        let b = try store.createRoutine(name: "Push B", folderId: push.id)
        let loose = try store.createRoutine(name: "Mobility", folderId: nil)
        #expect(try store.routines(in: push.id).map(\.name) == ["Push A", "Push B"])
        #expect(try store.routines(in: nil).map(\.name) == ["Mobility"])

        try store.moveRoutines(in: push.id, from: [1], to: 0)
        #expect(try store.routines(in: push.id).map(\.name) == ["Push B", "Push A"])

        try store.move(loose, toFolder: pull.id)
        #expect(try store.routines(in: pull.id).map(\.id) == [loose.id])

        try store.deleteFolder(push)
        #expect(push.isDeleted)
        #expect(try store.folders().map(\.name) == ["Pull"])
        #expect(Set(try store.routines(in: nil).map(\.id)) == [a.id, b.id])
        #expect(a.needsSync && b.needsSync && push.needsSync)
    }

    @Test func deleteIsTombstoneAndDuplicateCopiesDoc() throws {
        let context = try makeContext()
        let store = RoutineStore(context: context)
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [TemplateItem(exerciseId: "pushups", sets: [TemplateSet(repsMin: 10)])])])
        let r = try store.createRoutine(name: "A", folderId: nil, doc: doc)
        let copy = try store.duplicate(r)
        #expect(copy.name == "A copy")
        #expect(copy.doc == doc)
        try store.deleteRoutine(r)
        #expect(r.isDeleted)
        #expect(try context.fetch(FetchDescriptor<Routine>()).count == 2)   // rows are never removed
        #expect(try store.routines(in: nil).map(\.name) == ["A copy"])
    }

    @Test func reorderFolders() throws {
        let context = try makeContext()
        let store = RoutineStore(context: context)
        for n in ["A", "B", "C"] { try store.createFolder(name: n) }
        try store.moveFolders(from: [2], to: 0)
        #expect(try store.folders().map(\.name) == ["C", "A", "B"])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/RoutineStoreTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'RoutineStore' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement (without the draft-based save, which Task 24 adds)**

Create `ios/Eddy/Features/Train/RoutineStore.swift`:

```swift
import Foundation
import SwiftData

/// Routine and folder CRUD. Every write touches the row (marks it for sync) and saves.
@MainActor
struct RoutineStore {
    let context: ModelContext
    var clock: () -> Date = { .now }

    // MARK: Reads

    func folders() throws -> [RoutineFolder] {
        try context.fetch(FetchDescriptor<RoutineFolder>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
    }

    /// Routines in a folder (`nil` = not in any folder), in display order.
    func routines(in folderId: UUID?) throws -> [Routine] {
        let all = try context.fetch(FetchDescriptor<Routine>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
        return all.filter { $0.folderId == folderId }
    }

    // MARK: Folders

    @discardableResult
    func createFolder(name: String) throws -> RoutineFolder {
        let sort = (try folders().map(\.sort).max() ?? -1) + 1
        let f = RoutineFolder(name: name.trimmingCharacters(in: .whitespaces), sort: sort,
                              createdAt: clock(), updatedAt: clock())
        context.insert(f)
        try context.save()
        return f
    }

    func renameFolder(_ folder: RoutineFolder, to name: String) throws {
        folder.name = name.trimmingCharacters(in: .whitespaces)
        folder.touch(at: clock())
        try context.save()
    }

    /// Tombstones the folder; its routines move to "no folder".
    func deleteFolder(_ folder: RoutineFolder) throws {
        for r in try routines(in: folder.id) {
            r.folderId = nil
            r.touch(at: clock())
        }
        folder.markDeleted(at: clock())
        try context.save()
    }

    func moveFolders(from source: IndexSet, to destination: Int) throws {
        var list = try folders()
        list.move(fromOffsets: source, toOffset: destination)
        for (i, f) in list.enumerated() where f.sort != i {
            f.sort = i
            f.touch(at: clock())
        }
        try context.save()
    }

    // MARK: Routines

    @discardableResult
    func createRoutine(name: String, folderId: UUID?, notes: String? = nil, doc: TemplateDoc = .empty) throws -> Routine {
        try doc.validate()
        let sort = (try routines(in: folderId).map(\.sort).max() ?? -1) + 1
        let r = Routine(folderId: folderId, name: name.trimmingCharacters(in: .whitespaces), notes: notes,
                        doc: doc, sort: sort, createdAt: clock(), updatedAt: clock())
        context.insert(r)
        try context.save()
        return r
    }

    func deleteRoutine(_ routine: Routine) throws {
        routine.markDeleted(at: clock())
        try context.save()
    }

    @discardableResult
    func duplicate(_ routine: Routine) throws -> Routine {
        try createRoutine(name: "\(routine.name) copy", folderId: routine.folderId, notes: routine.notes, doc: routine.doc)
    }

    func move(_ routine: Routine, toFolder folderId: UUID?) throws {
        routine.folderId = folderId
        routine.sort = (try routines(in: folderId).map(\.sort).max() ?? -1) + 1
        routine.touch(at: clock())
        try context.save()
    }

    /// Reorders routines within one folder like `List.onMove`.
    func moveRoutines(in folderId: UUID?, from source: IndexSet, to destination: Int) throws {
        var list = try routines(in: folderId)
        list.move(fromOffsets: source, toOffset: destination)
        for (i, r) in list.enumerated() where r.sort != i {
            r.sort = i
            r.touch(at: clock())
        }
        try context.save()
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/RoutineStoreTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 3 tests in 1 suite passed`.

- [ ] **Step 5: Commit**

```bash
git add ios/Eddy/Features/Train/RoutineStore.swift ios/EddyTests/RoutineStoreTests.swift
git commit -m "feat(ios): routine and folder store with reorder and tombstones"
```

---

### Task 24: Routine editor (TemplateDoc builder) and the Train tab

**Files:**
- Create: `ios/Eddy/Features/Train/RoutineDraft.swift`, `ios/Eddy/Features/Train/TrainView.swift`, `ios/Eddy/Features/Train/RoutineEditorView.swift`
- Modify: `ios/Eddy/Features/Train/RoutineStore.swift` (add `save(_:into:)`)
- Test: `ios/EddyTests/RoutineDraftTests.swift`

**Interfaces:**
- Consumes: `RoutineStore` (Task 23); `TemplateDoc`, `TemplateBlock`, `TemplateItem`, `TemplateSet` (Task 4); `ExercisePickerView`, `ExerciseLibraryView`, `WeightField`, `IntField`, `DoubleField` (Task 20); `SettingsToolbarButton` (Task 22); `AppModel.startWorkout(routine:)`, `startEmptyWorkout()` (Task 19).
- Produces:
  - `struct RoutineDraft: Equatable { struct Entry: Identifiable { id; block: TemplateBlock.Kind; item: TemplateItem }; enum DraftError { emptyName }; name; notes; folderId; guided; entries; init(); init(routine:); mutating func addExercise(_:tracking:restS:block: = .main); addSet(to:); removeSet(_:from:) (keeps ≥ 1); removeEntry(at:); moveEntries(from:to:); toggleSupersetWithNext(_:); func buildDoc() throws -> TemplateDoc }`. The defaults are 3 × 8–12 @ RIR 2 for rep-based tracking, 3 × 30 s for holds, 1 × 10 min for duration and 1 × 20 min for distance + duration. Superset labels are "A", "B", …, and a superset left with one member is dissolved. Entries stay grouped as warm-up → main → cool-down.
  - `extension TemplateBlock.Kind { var order: Int; var title: String }`.
  - `RoutineStore.save(_ draft: RoutineDraft, into routine: Routine?) throws -> Routine` (`@discardableResult`).
  - Views: `TrainView` (start empty, library link, routines grouped by folder with reorder, swipe-delete, a context menu for edit/duplicate/move/delete, folder create/rename/delete), `RoutineDetailView(routineId:)` (with a **Start routine** button, identifier `startRoutine`), `RoutineEditorView(routine:initialFolderId:)`, `TemplateSetEditor`. Routine rows have the identifier `routine-<name>`.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/RoutineDraftTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct RoutineDraftTests {
    @Test func addExerciseUsesTrackingDefaults() throws {
        var d = RoutineDraft()
        d.name = "Upper"
        d.addExercise("bench", tracking: .weightReps, restS: 120)
        d.addExercise("plank", tracking: .hold, restS: nil)
        #expect(d.entries[0].item.sets.count == 3)
        #expect(d.entries[0].item.sets[0] == TemplateSet(type: .normal, repsMin: 8, repsMax: 12, rirTarget: 2))
        #expect(d.entries[0].item.restS == 120)
        #expect(d.entries[1].item.sets[0].holdS == 30)
        let doc = try d.buildDoc()
        #expect(doc.blocks.map(\.kind) == [.main])
        #expect(doc.blocks[0].items.map(\.exerciseId) == ["bench", "plank"])
    }

    @Test func supersetToggleAndDissolve() {
        var d = RoutineDraft()
        d.addExercise("a", tracking: .weightReps, restS: nil)
        d.addExercise("b", tracking: .weightReps, restS: nil)
        d.addExercise("c", tracking: .weightReps, restS: nil)
        d.toggleSupersetWithNext(0)
        #expect(d.entries.map(\.item.superset) == ["A", "A", nil])
        d.toggleSupersetWithNext(1)
        #expect(d.entries.map(\.item.superset) == ["A", "A", "A"])
        d.toggleSupersetWithNext(1)          // unlink b–c: c leaves, a–b stay
        #expect(d.entries.map(\.item.superset) == ["A", "A", nil])
        d.removeEntry(at: 1)                  // a alone in its superset → dissolved
        #expect(d.entries.map(\.item.superset) == [nil, nil])
    }

    @Test func setEditingKeepsAtLeastOne() {
        var d = RoutineDraft()
        d.addExercise("a", tracking: .duration, restS: nil)
        #expect(d.entries[0].item.sets.count == 1)
        d.removeSet(0, from: 0)
        #expect(d.entries[0].item.sets.count == 1)
        d.entries[0].item.sets[0].rirTarget = 1
        d.addSet(to: 0)
        #expect(d.entries[0].item.sets[1].rirTarget == 1)
    }

    @Test func blocksAreGroupedInOrder() throws {
        var d = RoutineDraft()
        d.name = "Full"
        d.addExercise("main1", tracking: .weightReps, restS: nil)
        d.addExercise("warm", tracking: .duration, restS: nil, block: .warmup)
        d.addExercise("cool", tracking: .hold, restS: nil, block: .cooldown)
        #expect(d.entries.map(\.item.exerciseId) == ["warm", "main1", "cool"])
        let doc = try d.buildDoc()
        #expect(doc.blocks.map(\.kind) == [.warmup, .main, .cooldown])
    }

    @Test func emptyNameIsRejectedAndEmptyRoutineIsValid() throws {
        var d = RoutineDraft()
        #expect(throws: RoutineDraft.DraftError.emptyName) { try d.buildDoc() }
        d.name = "Later"
        #expect(try d.buildDoc() == TemplateDoc.empty)
    }

    @Test func savesThroughStoreAndReloads() throws {
        let context = try makeContext()
        var d = RoutineDraft()
        d.name = "Legs"
        d.addExercise("squat", tracking: .weightReps, restS: 180)
        let r = try RoutineStore(context: context).save(d, into: nil)
        let reloaded = RoutineDraft(routine: r)
        #expect(reloaded.name == "Legs")
        #expect(reloaded.entries.map(\.item) == d.entries.map(\.item))
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/RoutineDraftTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'RoutineDraft' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the draft and the store's save**

Create `ios/Eddy/Features/Train/RoutineDraft.swift`:

```swift
import Foundation

/// Editable copy of a routine. Builds a TemplateDoc that passes the server's zod schema.
struct RoutineDraft: Equatable {
    struct Entry: Equatable, Identifiable {
        var id = UUID()
        var block: TemplateBlock.Kind
        var item: TemplateItem
    }

    enum DraftError: Error, Equatable {
        case emptyName
    }

    var name = ""
    var notes = ""
    var folderId: UUID?
    var guided: Bool?
    var entries: [Entry] = []

    init() {}

    init(routine: Routine) {
        name = routine.name
        notes = routine.notes ?? ""
        folderId = routine.folderId
        let doc = routine.doc
        guided = doc.guided
        entries = doc.blocks.flatMap { b in b.items.map { Entry(block: b.kind, item: $0) } }
    }

    /// Default sets by tracking type: 3 × 8–12 @ RIR 2 for reps, 3 × 30 s holds, 1 × 10 min duration.
    mutating func addExercise(_ exerciseId: String, tracking: TrackingType, restS: Int?, block: TemplateBlock.Kind = .main) {
        let set: TemplateSet
        let count: Int
        switch tracking {
        case .weightReps, .bodyweightReps, .repsPerSide:
            set = TemplateSet(type: .normal, repsMin: 8, repsMax: 12, rirTarget: 2); count = 3
        case .hold, .holdPerSide:
            set = TemplateSet(type: .normal, holdS: 30); count = 3
        case .duration:
            set = TemplateSet(type: .normal, durationS: 600); count = 1
        case .distanceDuration:
            set = TemplateSet(type: .normal, durationS: 1200); count = 1
        }
        let item = TemplateItem(exerciseId: exerciseId, restS: restS, sets: Array(repeating: set, count: count))
        let insertAt = entries.lastIndex(where: { $0.block.order <= block.order }).map { $0 + 1 } ?? 0
        entries.insert(Entry(block: block, item: item), at: insertAt)
    }

    /// Adds a set copying the last one.
    mutating func addSet(to entryIndex: Int) {
        let last = entries[entryIndex].item.sets.last ?? TemplateSet()
        entries[entryIndex].item.sets.append(last)
    }

    /// Removes a set; an item always keeps at least one set (schema: sets.min(1)).
    mutating func removeSet(_ setIndex: Int, from entryIndex: Int) {
        guard entries[entryIndex].item.sets.count > 1 else { return }
        entries[entryIndex].item.sets.remove(at: setIndex)
    }

    mutating func removeEntry(at index: Int) {
        let removed = entries.remove(at: index)
        if let label = removed.item.superset { dissolveIfAlone(label) }
    }

    mutating func moveEntries(from source: IndexSet, to destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
    }

    /// Toggles a superset between this entry and the next one.
    mutating func toggleSupersetWithNext(_ index: Int) {
        guard index + 1 < entries.count else { return }
        if let label = entries[index].item.superset, entries[index + 1].item.superset == label {
            entries[index + 1].item.superset = nil
            dissolveIfAlone(label)
            return
        }
        let label = entries[index].item.superset ?? entries[index + 1].item.superset ?? nextLabel()
        entries[index].item.superset = label
        entries[index + 1].item.superset = label
    }

    func buildDoc() throws -> TemplateDoc {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw DraftError.emptyName }
        var blocks: [TemplateBlock] = []
        for kind in TemplateBlock.Kind.allCases {
            let items = entries.filter { $0.block == kind }.map(\.item)
            if !items.isEmpty { blocks.append(TemplateBlock(kind: kind, items: items)) }
        }
        if blocks.isEmpty { blocks = [TemplateBlock(kind: .main, items: [])] }
        let doc = TemplateDoc(guided: guided, blocks: blocks)
        try doc.validate()
        return doc
    }

    private mutating func dissolveIfAlone(_ label: String) {
        let members = entries.indices.filter { entries[$0].item.superset == label }
        if members.count == 1 { entries[members[0]].item.superset = nil }
    }

    private func nextLabel() -> String {
        let used = Set(entries.compactMap(\.item.superset))
        return "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init).first { !used.contains($0) } ?? UUIDv7.string()
    }
}

extension TemplateBlock.Kind {
    var order: Int {
        switch self {
        case .warmup: 0
        case .main: 1
        case .cooldown: 2
        }
    }
    var title: String { self == .warmup ? "Warm-up" : rawValue.capitalized }
}
```

Replace the whole of `ios/Eddy/Features/Train/RoutineStore.swift` with:

```swift
import Foundation
import SwiftData

/// Routine and folder CRUD. Every write touches the row (marks it for sync) and saves.
@MainActor
struct RoutineStore {
    let context: ModelContext
    var clock: () -> Date = { .now }

    // MARK: Reads

    func folders() throws -> [RoutineFolder] {
        try context.fetch(FetchDescriptor<RoutineFolder>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
    }

    /// Routines in a folder (`nil` = not in any folder), in display order.
    func routines(in folderId: UUID?) throws -> [Routine] {
        let all = try context.fetch(FetchDescriptor<Routine>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.sort), SortDescriptor(\.name)]))
        return all.filter { $0.folderId == folderId }
    }

    // MARK: Folders

    @discardableResult
    func createFolder(name: String) throws -> RoutineFolder {
        let sort = (try folders().map(\.sort).max() ?? -1) + 1
        let f = RoutineFolder(name: name.trimmingCharacters(in: .whitespaces), sort: sort,
                              createdAt: clock(), updatedAt: clock())
        context.insert(f)
        try context.save()
        return f
    }

    func renameFolder(_ folder: RoutineFolder, to name: String) throws {
        folder.name = name.trimmingCharacters(in: .whitespaces)
        folder.touch(at: clock())
        try context.save()
    }

    /// Tombstones the folder; its routines move to "no folder".
    func deleteFolder(_ folder: RoutineFolder) throws {
        for r in try routines(in: folder.id) {
            r.folderId = nil
            r.touch(at: clock())
        }
        folder.markDeleted(at: clock())
        try context.save()
    }

    func moveFolders(from source: IndexSet, to destination: Int) throws {
        var list = try folders()
        list.move(fromOffsets: source, toOffset: destination)
        for (i, f) in list.enumerated() where f.sort != i {
            f.sort = i
            f.touch(at: clock())
        }
        try context.save()
    }

    // MARK: Routines

    @discardableResult
    func createRoutine(name: String, folderId: UUID?, notes: String? = nil, doc: TemplateDoc = .empty) throws -> Routine {
        try doc.validate()
        let sort = (try routines(in: folderId).map(\.sort).max() ?? -1) + 1
        let r = Routine(folderId: folderId, name: name.trimmingCharacters(in: .whitespaces), notes: notes,
                        doc: doc, sort: sort, createdAt: clock(), updatedAt: clock())
        context.insert(r)
        try context.save()
        return r
    }

    /// Writes a draft to an existing routine or creates a new one.
    @discardableResult
    func save(_ draft: RoutineDraft, into routine: Routine?) throws -> Routine {
        let doc = try draft.buildDoc()
        guard let routine else {
            return try createRoutine(name: draft.name, folderId: draft.folderId,
                                     notes: draft.notes.isEmpty ? nil : draft.notes, doc: doc)
        }
        if routine.folderId != draft.folderId {
            routine.sort = (try routines(in: draft.folderId).map(\.sort).max() ?? -1) + 1
        }
        routine.name = draft.name.trimmingCharacters(in: .whitespaces)
        routine.notes = draft.notes.isEmpty ? nil : draft.notes
        routine.folderId = draft.folderId
        routine.doc = doc
        routine.touch(at: clock())
        try context.save()
        return routine
    }

    func deleteRoutine(_ routine: Routine) throws {
        routine.markDeleted(at: clock())
        try context.save()
    }

    @discardableResult
    func duplicate(_ routine: Routine) throws -> Routine {
        try createRoutine(name: "\(routine.name) copy", folderId: routine.folderId, notes: routine.notes, doc: routine.doc)
    }

    func move(_ routine: Routine, toFolder folderId: UUID?) throws {
        routine.folderId = folderId
        routine.sort = (try routines(in: folderId).map(\.sort).max() ?? -1) + 1
        routine.touch(at: clock())
        try context.save()
    }

    /// Reorders routines within one folder like `List.onMove`.
    func moveRoutines(in folderId: UUID?, from source: IndexSet, to destination: Int) throws {
        var list = try routines(in: folderId)
        list.move(fromOffsets: source, toOffset: destination)
        for (i, r) in list.enumerated() where r.sort != i {
            r.sort = i
            r.touch(at: clock())
        }
        try context.save()
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `ios/scripts/test.sh EddyTests/RoutineDraftTests EddyTests/RoutineStoreTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 9 tests in 2 suites passed`.

- [ ] **Step 5: Add the Train tab and the routine editor**

Create `ios/Eddy/Features/Train/TrainView.swift`:

```swift
import SwiftData
import SwiftUI

/// Routines grouped by folder, the exercise library and "start empty workout".
struct TrainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<RoutineFolder> { $0.deletedAt == nil }, sort: \RoutineFolder.sort)
    private var folders: [RoutineFolder]
    @Query(filter: #Predicate<Routine> { $0.deletedAt == nil }, sort: \Routine.sort)
    private var routines: [Routine]

    @State private var editingRoutine: EditTarget?
    @State private var folderPrompt: FolderPrompt?
    @State private var folderName = ""

    struct EditTarget: Identifiable {
        let id = UUID()
        var routine: Routine?
        var folderId: UUID?
    }

    struct FolderPrompt: Identifiable {
        let id = UUID()
        var folder: RoutineFolder?
    }

    private var store: RoutineStore { RoutineStore(context: context) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        app.startEmptyWorkout()
                    } label: {
                        Label("Start empty workout", systemImage: "plus.circle.fill")
                    }
                    NavigationLink {
                        ExerciseLibraryView()
                    } label: {
                        Label("Exercise library", systemImage: "books.vertical")
                    }
                }
                routineSection(title: "My routines", folderId: nil)
                ForEach(folders) { folder in
                    routineSection(title: folder.name, folderId: folder.id)
                        .contextMenu {
                            Button("Rename folder") { folderName = folder.name; folderPrompt = FolderPrompt(folder: folder) }
                            Button("Delete folder", role: .destructive) { try? store.deleteFolder(folder) }
                        }
                }
            }
            .navigationTitle("Train")
            .navigationDestination(for: UUID.self) { id in RoutineDetailView(routineId: id) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New routine", systemImage: "list.bullet.rectangle") { editingRoutine = EditTarget() }
                        Button("New folder", systemImage: "folder.badge.plus") { folderName = ""; folderPrompt = FolderPrompt() }
                    } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("trainAddMenu")
                }
                ToolbarItem(placement: .topBarTrailing) { SettingsToolbarButton() }
            }
            .sheet(item: $editingRoutine) { target in
                RoutineEditorView(routine: target.routine, initialFolderId: target.folderId)
            }
            .alert(folderPrompt?.folder == nil ? "New folder" : "Rename folder",
                   isPresented: Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } })) {
                TextField("Name", text: $folderName)
                Button("Save") {
                    let name = folderName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    if let folder = folderPrompt?.folder { try? store.renameFolder(folder, to: name) }
                    else { _ = try? store.createFolder(name: name) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func routineSection(title: String, folderId: UUID?) -> some View {
        let items = routines.filter { $0.folderId == folderId }
        Section {
            ForEach(items) { r in
                NavigationLink(value: r.id) {
                    VStack(alignment: .leading) {
                        Text(r.name).font(.headline)
                        Text(summary(of: r)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .accessibilityIdentifier("routine-\(r.name)")
                .contextMenu {
                    Button("Edit") { editingRoutine = EditTarget(routine: r) }
                    Button("Duplicate") { _ = try? store.duplicate(r) }
                    Menu("Move to folder") {
                        Button("No folder") { try? store.move(r, toFolder: nil) }
                        ForEach(folders) { f in Button(f.name) { try? store.move(r, toFolder: f.id) } }
                    }
                    Button("Delete", role: .destructive) { try? store.deleteRoutine(r) }
                }
            }
            .onMove { from, to in try? store.moveRoutines(in: folderId, from: from, to: to) }
            .onDelete { idx in for i in idx { try? store.deleteRoutine(items[i]) } }
            Button("New routine", systemImage: "plus") { editingRoutine = EditTarget(folderId: folderId) }
                .font(.subheadline)
        } header: {
            Text(title)
        }
    }

    private func summary(of routine: Routine) -> String {
        let names = routine.doc.allItems.map { item in
            (try? Exercise.find(id: item.exerciseId, in: context))?.name ?? item.exerciseId
        }
        return names.isEmpty ? "No exercises" : names.joined(separator: ", ")
    }
}

/// Routine preview with Start and Edit.
struct RoutineDetailView: View {
    let routineId: UUID
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @State private var editing = false

    var body: some View {
        let routine = try? Routine.find(id: routineId, in: context)
        List {
            if let routine {
                Section {
                    Button {
                        app.startWorkout(routine: routine)
                    } label: {
                        Label("Start routine", systemImage: "play.fill").font(.headline)
                    }
                    .accessibilityIdentifier("startRoutine")
                    if let notes = routine.notes { Text(notes).foregroundStyle(.secondary) }
                }
                ForEach(routine.doc.blocks, id: \.kind) { block in
                    Section(block.kind.title) {
                        ForEach(block.items) { item in
                            let ex = try? Exercise.find(id: item.exerciseId, in: context)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(ex?.name ?? item.exerciseId).font(.headline)
                                    if let s = item.superset { Text("Superset \(s)").font(.caption).foregroundStyle(.tint) }
                                }
                                Text(Self.describe(item)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(routine?.name ?? "Routine")
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) { RoutineEditorView(routine: routine, initialFolderId: routine?.folderId) }
    }

    /// "3 × 8–12 @2 · rest 2:00"
    static func describe(_ item: TemplateItem) -> String {
        let working = item.sets.filter { $0.type != .warmup }
        var parts: [String] = []
        if let first = working.first {
            var reps = ""
            if let lo = first.repsMin, let hi = first.repsMax { reps = lo == hi ? "\(lo)" : "\(lo)–\(hi)" }
            else if let r = first.repsMin ?? first.repsMax { reps = "\(r)" }
            else if let h = first.holdS { reps = UnitFormatter.duration(h) }
            parts.append("\(working.count) × \(reps)" + (first.rirTarget.map { " @\($0)" } ?? ""))
        }
        if let rest = item.restS { parts.append("rest \(UnitFormatter.duration(Double(rest)))") }
        return parts.joined(separator: " · ")
    }
}
```

Create `ios/Eddy/Features/Train/RoutineEditorView.swift`:

```swift
import SwiftData
import SwiftUI

/// Create or edit a routine: exercises, sets (type, rep range, load, RIR target), rest, supersets.
struct RoutineEditorView: View {
    let routine: Routine?
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<RoutineFolder> { $0.deletedAt == nil }, sort: \RoutineFolder.sort)
    private var folders: [RoutineFolder]

    @State private var draft: RoutineDraft
    @State private var picking = false
    @State private var error: String?

    init(routine: Routine?, initialFolderId: UUID?) {
        self.routine = routine
        var d = routine.map(RoutineDraft.init(routine:)) ?? RoutineDraft()
        if routine == nil { d.folderId = initialFolderId }
        _draft = State(initialValue: d)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Routine name", text: $draft.name)
                        .accessibilityIdentifier("routineName")
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                    Picker("Folder", selection: $draft.folderId) {
                        Text("None").tag(UUID?.none)
                        ForEach(folders) { f in Text(f.name).tag(Optional(f.id)) }
                    }
                }
                ForEach(Array(draft.entries.enumerated()), id: \.element.id) { index, entry in
                    entrySection(index: index, entry: entry)
                }
                Section {
                    Button("Add exercise", systemImage: "plus") { picking = true }
                        .accessibilityIdentifier("routineAddExercise")
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle(routine == nil ? "New routine" : "Edit routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("routineSave")
                }
            }
            .sheet(isPresented: $picking) {
                ExercisePickerView { exercise in
                    draft.addExercise(exercise.id, tracking: exercise.tracking, restS: app.settings?.defaultRestS)
                }
            }
        }
    }

    @ViewBuilder
    private func entrySection(index: Int, entry: RoutineDraft.Entry) -> some View {
        let exercise = try? Exercise.find(id: entry.item.exerciseId, in: context)
        let tracking = exercise?.tracking ?? .weightReps
        Section {
            ForEach(Array(entry.item.sets.enumerated()), id: \.offset) { setIndex, _ in
                TemplateSetEditor(set: $draft.entries[index].item.sets[setIndex], tracking: tracking,
                                  formatter: app.formatter, index: setIndex)
                    .swipeActions {
                        Button("Delete", role: .destructive) { draft.removeSet(setIndex, from: index) }
                    }
            }
            Button("Add set", systemImage: "plus") { draft.addSet(to: index) }.font(.subheadline)
            Stepper(value: Binding(get: { draft.entries[index].item.restS ?? app.settings?.defaultRestS ?? 120 },
                                   set: { draft.entries[index].item.restS = $0 }),
                    in: 0...600, step: 15) {
                Text("Rest \(UnitFormatter.duration(Double(draft.entries[index].item.restS ?? app.settings?.defaultRestS ?? 120)))")
            }
            TextField("Notes", text: Binding(get: { draft.entries[index].item.notes ?? "" },
                                             set: { draft.entries[index].item.notes = $0.isEmpty ? nil : $0 }))
        } header: {
            HStack {
                Text(exercise?.name ?? entry.item.exerciseId)
                if let s = entry.item.superset { Text("· Superset \(s)").foregroundStyle(.tint) }
                Spacer()
                Menu {
                    Picker("Block", selection: $draft.entries[index].block) {
                        ForEach(TemplateBlock.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if index + 1 < draft.entries.count {
                        Button(entry.item.superset != nil && draft.entries[index + 1].item.superset == entry.item.superset
                               ? "Unlink superset" : "Superset with next") {
                            draft.toggleSupersetWithNext(index)
                        }
                    }
                    if index > 0 { Button("Move up") { draft.moveEntries(from: [index], to: index - 1) } }
                    if index + 1 < draft.entries.count { Button("Move down") { draft.moveEntries(from: [index], to: index + 2) } }
                    Button("Remove exercise", role: .destructive) { draft.removeEntry(at: index) }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }

    private func save() {
        do {
            try RoutineStore(context: context).save(draft, into: routine)
            dismiss()
        } catch {
            self.error = "Could not save: \(error)"
        }
    }
}

/// One template set row: type, rep range or hold, load, RIR target.
struct TemplateSetEditor: View {
    @Binding var set: TemplateSet
    let tracking: TrackingType
    let formatter: UnitFormatter
    let index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu {
                    ForEach(SetType.allCases, id: \.self) { t in Button(t.title) { set.type = t } }
                } label: {
                    Text(set.type == .normal ? "Set \(index + 1)" : set.type.title).font(.subheadline.bold())
                }
                Spacer()
                Menu {
                    Button("No target") { set.rirTarget = nil }
                    ForEach(0...5, id: \.self) { r in Button(r == 5 ? "RIR 5+" : "RIR \(r)") { set.rirTarget = r } }
                } label: {
                    Text(set.rirTarget.map { "RIR \($0 == 5 ? "5+" : String($0))" } ?? "RIR –").font(.subheadline)
                }
            }
            HStack {
                if tracking.usesReps {
                    IntField(label: "min", value: $set.repsMin)
                    Text("–")
                    IntField(label: "max", value: $set.repsMax)
                    Text("reps").foregroundStyle(.secondary)
                }
                if tracking.usesHold {
                    DoubleField(label: "sec", value: $set.holdS)
                    Text("s hold").foregroundStyle(.secondary)
                }
                if tracking == .duration || tracking == .distanceDuration {
                    DoubleField(label: "sec", value: $set.durationS)
                    Text("s").foregroundStyle(.secondary)
                }
                if tracking == .weightReps {
                    WeightField(label: formatter.weightUnit, kg: $set.weightKg, formatter: formatter)
                    Text(formatter.weightUnit).foregroundStyle(.secondary)
                }
                if tracking == .bodyweightReps {
                    WeightField(label: "+\(formatter.weightUnit)", kg: $set.addedKg, formatter: formatter)
                    Text("added").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
        }
    }
}
```

- [ ] **Step 6: Build and run every unit test**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 131 tests in 32 suites passed`.

- [ ] **Step 7: Commit**

```bash
git add ios/Eddy/Features/Train ios/EddyTests/RoutineDraftTests.swift
git commit -m "feat(ios): routine editor with supersets, rep ranges, RIR targets and rest; Train tab"
```

---

### Task 25: Live workout screen (set rows, rest bar, plate calculator, warm-ups, swap, summary)

**Files:**
- Create: `ios/Eddy/Features/Workout/LiveWorkoutView.swift`, `ios/Eddy/Features/Workout/SetRowView.swift`, `ios/Eddy/Features/Workout/WorkoutToolsViews.swift`
- Test: `ios/EddyTests/LiveWorkoutViewTests.swift`

**Interfaces:**
- Consumes: `WorkoutSession` (Task 16); `PreviousPerformance`, `SetSnapshot` (Task 13); `WorkoutSummary` (Task 14); `PlateCalculator`, `WarmupGenerator` (Task 15); `RestTimerController` (Task 17); `SubstitutesService` (Task 18); `AppModel` (Task 19); `ExercisePickerView`, `NumericField`, `WeightField` (Task 20).
- Produces:
  - `LiveWorkoutView(session:)`. It shows one section per exercise (name, superset badge, notes, a menu for notes / swap / plate calculator / warm-up sets / rest time / superset / remove) and one `SetRowView` per set, plus Add set, Add exercise and Reorder exercises. It loads previous performance per exercise, starts the rest timer after a tick (`session.restSeconds(after:defaultRestS:)`), confirms Finish (unticked sets are discarded) and Discard, and swaps to `WorkoutSummaryView` after Finish. `static func typeIndex(of:in:) -> Int`, `static func label(for:in:) -> String`.
  - `RestTimerBar(timer:)` (countdown, −15 s / +15 s / Skip; identifiers `restTimer`, `skipRest`), `ReorderExercisesView(session:)`.
  - `SetRowView(set:label:tracking:previous:formatter:bands:idSuffix:session:onCompleted:)`. It has a type / side / max-test menu, the previous set (tap to copy), inputs by tracking type (weight × reps; bodyweight + added or − assist with the band picker; hold seconds; per-side reps; duration; distance + duration), a RIR menu 0–5+ and a done tick (an empty tick takes the previous values). Identifiers are `weight-<ex>-<set>`, `reps-…`, `complete-…`, `previous-…`, `rir-…`, `setType-…`.
  - `PlateCalculatorView(initialKg:settings:formatter:)`, `WarmupSheet(session:wex:previous:settings:formatter:)`, `SwapExerciseView(exerciseId:profileId:onPick:)`, `WorkoutSummaryView(summary:formatter:onDone:)` (identifiers `summarySets`, `pr-<exerciseId>`, `summaryDone`).

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/LiveWorkoutViewTests.swift`:

```swift
import Foundation
import Testing
@testable import Eddy

@MainActor
struct LiveWorkoutViewTests {
    func sets(_ types: [SetType]) -> [WorkoutSet] {
        let wex = UUID()
        return types.enumerated().map { WorkoutSet(workoutExerciseId: wex, sort: $0.offset, type: $0.element) }
    }

    @Test func labelsNumberNormalSetsAndLetterTheRest() {
        let s = sets([.warmup, .normal, .drop, .normal, .failure])
        #expect(s.map { LiveWorkoutView.label(for: $0, in: s) } == ["W", "1", "D", "2", "F"])
    }

    @Test func typeIndexSeparatesWarmupsFromWorkingSets() {
        let s = sets([.warmup, .warmup, .normal, .drop])
        #expect(s.map { LiveWorkoutView.typeIndex(of: $0, in: s) } == [0, 1, 0, 1])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/LiveWorkoutViewTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'LiveWorkoutView' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the set row and the tool sheets**

Create `ios/Eddy/Features/Workout/SetRowView.swift`:

```swift
import SwiftUI

/// One set: type menu, previous performance, inputs by tracking type, RIR, done tick.
struct SetRowView: View {
    let set: WorkoutSet
    let label: String
    let tracking: TrackingType
    let previous: SetSnapshot?
    let formatter: UnitFormatter
    let bands: [BandSpec]
    /// "<exerciseIndex>-<setIndex>", used for accessibility identifiers in UI tests.
    let idSuffix: String
    let session: WorkoutSession
    let onCompleted: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            typeMenu
            previousText
            inputs
            rirMenu
            doneButton
        }
        .font(.subheadline)
        .listRowBackground(set.isCompleted ? Color.green.opacity(0.15) : nil)
    }

    // MARK: Pieces

    private var typeMenu: some View {
        Menu {
            Picker("Type", selection: Binding(get: { set.setType }, set: { t in edit { $0.setType = t } })) {
                ForEach(SetType.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Side", selection: Binding(get: { set.setSide }, set: { side in edit { $0.setSide = side } })) {
                Text("Both").tag(SetSide?.none)
                Text("Left").tag(SetSide?.some(.left))
                Text("Right").tag(SetSide?.some(.right))
            }
            Toggle("Max test", isOn: Binding(get: { set.isMaxTest }, set: { v in edit { $0.isMaxTest = v } }))
        } label: {
            Text(label + (set.setSide.map { $0 == .left ? "L" : "R" } ?? ""))
                .font(.subheadline.bold())
                .frame(width: 30, height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityIdentifier("setType-\(idSuffix)")
    }

    private var previousText: some View {
        Button {
            guard let p = previous else { return }
            edit {
                $0.weightKg = p.weightKg; $0.addedKg = p.addedKg; $0.assistKg = p.assistKg; $0.reps = p.reps
                $0.holdS = p.holdS; $0.durationS = p.durationS; $0.distanceM = p.distanceM
            }
        } label: {
            Text(previous.map { PreviousPerformance.describe($0, tracking: tracking, formatter: formatter) } ?? "–")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(width: 76, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("previous-\(idSuffix)")
    }

    @ViewBuilder
    private var inputs: some View {
        switch tracking {
        case .weightReps:
            weightInput(\.weightKg, id: "weight")
            repsInput
        case .bodyweightReps:
            bodyweightLoad
            repsInput
        case .repsPerSide:
            weightInput(\.weightKg, id: "weight")
            repsInput
        case .hold, .holdPerSide:
            secondsInput(\.holdS, id: "hold", placeholder: "sec")
        case .duration:
            secondsInput(\.durationS, id: "duration", placeholder: "sec")
        case .distanceDuration:
            NumericField(placeholder: formatter.system == .metric ? "km" : "mi",
                         initial: set.distanceM.map { UnitFormatter.trim($0 / distanceUnit, maxFractionDigits: 2) } ?? "") { text in
                edit { $0.distanceM = NumericField.parse(text).map { $0 * distanceUnit } }
            }
            .accessibilityIdentifier("distance-\(idSuffix)")
            secondsInput(\.durationS, id: "duration", placeholder: "sec")
        }
    }

    private var distanceUnit: Double { formatter.system == .metric ? 1000 : 1609.344 }

    private func weightInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String) -> some View {
        NumericField(placeholder: previous?[keyPath: snapshotPath(kp)].map { formatter.inputString(kg: $0) } ?? formatter.weightUnit,
                     initial: formatter.inputString(kg: set[keyPath: kp])) { text in
            edit { $0[keyPath: kp] = NumericField.parse(text).map(formatter.kg(fromInput:)) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    private var repsInput: some View {
        let placeholder = previous?.reps.map(String.init)
            ?? set.targetRepsMax.map { max in set.targetRepsMin.map { "\($0)-\(max)" } ?? "\(max)" }
            ?? "reps"
        return NumericField(placeholder: placeholder, initial: set.reps.map(String.init) ?? "", keyboard: .numberPad) { text in
            edit { $0.reps = NumericField.parse(text).map { Int($0) } }
        }
        .accessibilityIdentifier("reps-\(idSuffix)")
    }

    private func secondsInput(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>, id: String, placeholder: String) -> some View {
        NumericField(placeholder: placeholder, initial: set[keyPath: kp].map { UnitFormatter.trim($0) } ?? "", keyboard: .numberPad) { text in
            edit { $0[keyPath: kp] = NumericField.parse(text) }
        }
        .accessibilityIdentifier("\(id)-\(idSuffix)")
    }

    /// Bodyweight, +added weight, or −assist (band picker from Settings).
    @ViewBuilder
    private var bodyweightLoad: some View {
        Menu {
            Button("Bodyweight") { edit { $0.addedKg = nil; $0.assistKg = nil } }
            Button("Added weight") { edit { $0.addedKg = $0.addedKg ?? 0; $0.assistKg = nil } }
            Section("Assist band") {
                ForEach(bands, id: \.self) { band in
                    Button("\(band.color.capitalized) (−\(formatter.format(kg: band.kg)))") {
                        edit { $0.assistKg = band.kg; $0.addedKg = nil }
                    }
                }
                Button("Custom assist") { edit { $0.assistKg = $0.assistKg ?? 0; $0.addedKg = nil } }
            }
        } label: {
            Text(set.addedKg != nil ? "+" : set.assistKg != nil ? "−" : "BW")
                .frame(width: 28, height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityIdentifier("bwLoad-\(idSuffix)")
        if set.addedKg != nil {
            weightInput(\.addedKg, id: "added")
        } else if set.assistKg != nil {
            weightInput(\.assistKg, id: "assist")
        }
    }

    private var rirMenu: some View {
        Menu {
            Button("Clear") { edit { $0.rir = nil } }
            ForEach(0...5, id: \.self) { r in
                Button(r == 5 ? "5+" : "\(r)") { edit { $0.rir = r } }
            }
        } label: {
            Text(set.rir.map { $0 >= 5 ? "5+" : "\($0)" } ?? (set.targetRir.map { "@\($0)" } ?? "RIR"))
                .foregroundStyle(set.rir == nil ? .secondary : .primary)
                .frame(width: 36, height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 6))
        }
        .accessibilityIdentifier("rir-\(idSuffix)")
    }

    private var doneButton: some View {
        Button {
            if set.isCompleted {
                try? session.uncomplete(set)
            } else {
                try? session.complete(set, fallback: previous)
                onCompleted()
            }
        } label: {
            Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(set.isCompleted ? .green : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("complete-\(idSuffix)")
    }

    // MARK: Helpers

    private func edit(_ change: (WorkoutSet) -> Void) {
        try? session.update(set, change)
    }

    private func snapshotPath(_ kp: ReferenceWritableKeyPath<WorkoutSet, Double?>) -> KeyPath<SetSnapshot, Double?> {
        if kp == \WorkoutSet.addedKg { return \.addedKg }
        if kp == \WorkoutSet.assistKg { return \.assistKg }
        return \.weightKg
    }
}
```

Create `ios/Eddy/Features/Workout/WorkoutToolsViews.swift`:

```swift
import SwiftData
import SwiftUI

/// Shows which plates to load per side for a target weight.
struct PlateCalculatorView: View {
    let settings: UserSettings?
    let formatter: UnitFormatter
    @State private var targetKg: Double?

    init(initialKg: Double?, settings: UserSettings?, formatter: UnitFormatter) {
        self.settings = settings
        self.formatter = formatter
        _targetKg = State(initialValue: initialKg)
    }

    var body: some View {
        let bar = settings?.barKg ?? 20
        let plates = settings?.plates ?? UserSettings.defaultPlates
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Target (\(formatter.weightUnit))") {
                        WeightField(label: formatter.weightUnit, kg: $targetKg, formatter: formatter)
                            .accessibilityIdentifier("plateTarget")
                    }
                    LabeledContent("Bar", value: formatter.format(kg: bar))
                }
                if let targetKg {
                    let load = PlateCalculator.load(targetKg: targetKg, barKg: bar, plates: plates)
                    Section("Each side") {
                        if load.perSide.isEmpty {
                            Text("Empty bar").foregroundStyle(.secondary)
                        } else {
                            Text(load.perSide.map { UnitFormatter.trim(formatter.displayWeight($0), maxFractionDigits: 2) }
                                .joined(separator: " + "))
                                .font(.title3.monospacedDigit())
                                .accessibilityIdentifier("platesPerSide")
                        }
                        LabeledContent("Total", value: formatter.format(kg: load.totalKg))
                        if !load.isExact {
                            Text(load.remainderKg > 0
                                 ? "\(formatter.format(kg: load.remainderKg)) short: not loadable with your plates."
                                 : "Target is below the bar.")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("Plate calculator")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Generates a warm-up ramp to the first working set and inserts it.
struct WarmupSheet: View {
    let session: WorkoutSession
    let wex: WorkoutExercise
    let previous: [SetSnapshot]
    let settings: UserSettings?
    let formatter: UnitFormatter
    @Environment(\.dismiss) private var dismiss
    @State private var workingKg: Double?

    init(session: WorkoutSession, wex: WorkoutExercise, previous: [SetSnapshot], settings: UserSettings?, formatter: UnitFormatter) {
        self.session = session
        self.wex = wex
        self.previous = previous
        self.settings = settings
        self.formatter = formatter
        let firstWorking = session.sets(for: wex).first { $0.setType != .warmup && $0.weightKg != nil }?.weightKg
        _workingKg = State(initialValue: firstWorking ?? previous.first { $0.type != .warmup }?.weightKg)
    }

    private var isBarbell: Bool {
        let equipment = session.exercise(for: wex)?.equipment ?? []
        return equipment.contains("barbell") || equipment.contains("ez_bar")
    }

    private var warmups: [WarmupSet] {
        guard let workingKg else { return [] }
        let plates = settings?.plates ?? UserSettings.defaultPlates
        return WarmupGenerator.generate(workingKg: workingKg, barKg: isBarbell ? (settings?.barKg ?? 20) : nil,
                                        incrementKg: isBarbell ? WarmupGenerator.barbellIncrement(plates: plates) : 2)
    }

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("Working weight (\(formatter.weightUnit))") {
                    WeightField(label: formatter.weightUnit, kg: $workingKg, formatter: formatter)
                }
                Section("Warm-up") {
                    if warmups.isEmpty { Text("Enter a working weight").foregroundStyle(.secondary) }
                    ForEach(Array(warmups.enumerated()), id: \.offset) { _, w in
                        Text("\(formatter.format(kg: w.weightKg)) × \(w.reps)")
                    }
                }
            }
            .navigationTitle("Warm-up sets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        try? session.insertWarmups(warmups, into: wex)
                        dismiss()
                    }
                    .disabled(warmups.isEmpty)
                }
            }
        }
    }
}

/// Substitutes from the server (or local muscle matching offline), plus the full library.
struct SwapExerciseView: View {
    let exerciseId: String
    let profileId: UUID?
    let onPick: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var items: [SubstituteDTO] = []
    @State private var offline = false
    @State private var loading = true
    @State private var browsing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if loading { ProgressView() }
                    ForEach(items, id: \.exerciseId) { s in
                        Button {
                            onPick(s.exerciseId)
                            dismiss()
                        } label: {
                            HStack {
                                Text(s.name)
                                Spacer()
                                Text("\(Int((s.score * 100).rounded()))%").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !loading && items.isEmpty { Text("No substitutes found").foregroundStyle(.secondary) }
                } header: {
                    Text(offline ? "Similar exercises (offline)" : "Substitutes")
                }
                Section {
                    Button("Browse library", systemImage: "books.vertical") { browsing = true }
                }
            }
            .navigationTitle("Swap exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                let service = SubstitutesService(api: app.isUITesting ? nil : app.api, context: context)
                let result = await service.substitutes(for: exerciseId, profileId: profileId)
                items = result.items
                offline = result.offline
                loading = false
            }
            .sheet(isPresented: $browsing) {
                ExercisePickerView { e in
                    onPick(e.id)
                    dismiss()
                }
            }
        }
    }
}

/// Shown after Finish.
struct WorkoutSummaryView: View {
    let summary: WorkoutSummary
    let formatter: UnitFormatter
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Duration", value: UnitFormatter.duration(summary.durationS))
                    LabeledContent("Exercises", value: "\(summary.exerciseCount)")
                    HStack {
                        Text("Sets")
                        Spacer()
                        Text("\(summary.completedSets)").foregroundStyle(.secondary).accessibilityIdentifier("summarySets")
                    }
                    LabeledContent("Volume", value: formatter.format(kg: summary.volumeKg))
                }
                if !summary.prs.isEmpty {
                    Section("Personal records") {
                        ForEach(summary.prs, id: \.exerciseId) { pr in
                            HStack {
                                Label(pr.exerciseName, systemImage: "trophy.fill")
                                Spacer()
                                Text("e1RM \(formatter.format(kg: pr.e1rmKg))")
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("pr-\(pr.exerciseId)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Workout complete")
            .toolbar {
                Button("Done", action: onDone).bold().accessibilityIdentifier("summaryDone")
            }
        }
    }
}
```

- [ ] **Step 4: Implement the live workout screen**

Create `ios/Eddy/Features/Workout/LiveWorkoutView.swift`:

```swift
import SwiftData
import SwiftUI

/// Full-screen live workout: a card per exercise, a row per set, rest timer bar, tools.
struct LiveWorkoutView: View {
    let session: WorkoutSession
    @Environment(AppModel.self) private var app

    @State private var previous: [String: [SetSnapshot]] = [:]
    @State private var summary: WorkoutSummary?
    @State private var addingExercise = false
    @State private var reordering = false
    @State private var swapTarget: WorkoutExercise?
    @State private var plateTarget: PlateTarget?
    @State private var warmupTarget: WorkoutExercise?
    @State private var notesTarget: WorkoutExercise?
    @State private var notesText = ""
    @State private var confirmFinish = false
    @State private var confirmDiscard = false

    struct PlateTarget: Identifiable {
        let id = UUID()
        var kg: Double?
    }

    var body: some View {
        if let summary {
            WorkoutSummaryView(summary: summary, formatter: app.formatter) { app.closeFinishedWorkout() }
        } else {
            workoutBody
        }
    }

    private var workoutBody: some View {
        let exercises = session.exercises
        return NavigationStack {
            List {
                Section {
                    HStack {
                        Label { Text(session.workout.startedAt, style: .timer).monospacedDigit() } icon: { Image(systemName: "stopwatch") }
                        Spacer()
                        Text("\(completedCount(exercises)) sets").foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(exercises.enumerated()), id: \.element.id) { exIndex, wex in
                    exerciseSection(wex, exIndex: exIndex)
                }
                Section {
                    Button("Add exercise", systemImage: "plus") { addingExercise = true }
                        .accessibilityIdentifier("addExercise")
                    if exercises.count > 1 {
                        Button("Reorder exercises", systemImage: "arrow.up.arrow.down") { reordering = true }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(session.workout.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Discard workout", systemImage: "trash", role: .destructive) { confirmDiscard = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityIdentifier("workoutMenu")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Finish") { confirmFinish = true }
                        .bold()
                        .accessibilityIdentifier("finishWorkout")
                }
            }
            .safeAreaInset(edge: .bottom) { RestTimerBar(timer: app.restTimer) }
            .task(id: exercises.map(\.exerciseId)) { loadPrevious(exercises) }
            .alert("Finish workout?", isPresented: $confirmFinish) {
                Button("Finish") { summary = app.finishActiveWorkout() }
                    .accessibilityIdentifier("confirmFinish")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Sets you haven't ticked will be discarded.")
            }
            .alert("Discard workout?", isPresented: $confirmDiscard) {
                Button("Discard", role: .destructive) { app.discardActiveWorkout() }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Notes", isPresented: Binding(get: { notesTarget != nil }, set: { if !$0 { notesTarget = nil } })) {
                TextField("Notes", text: $notesText)
                Button("Save") { if let t = notesTarget { try? session.setNotes(notesText, for: t) } }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $addingExercise) {
                ExercisePickerView { e in
                    _ = try? session.addExercise(e.id, restS: app.settings?.defaultRestS ?? 120)
                }
            }
            .sheet(item: $swapTarget) { wex in
                SwapExerciseView(exerciseId: wex.exerciseId, profileId: session.workout.equipmentProfileId) { newId in
                    try? session.swapExercise(wex, to: newId)
                }
            }
            .sheet(item: $plateTarget) { target in
                PlateCalculatorView(initialKg: target.kg, settings: app.settings, formatter: app.formatter)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $warmupTarget) { wex in
                WarmupSheet(session: session, wex: wex, previous: previous[wex.exerciseId] ?? [],
                            settings: app.settings, formatter: app.formatter)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $reordering) { ReorderExercisesView(session: session) }
        }
    }

    @ViewBuilder
    private func exerciseSection(_ wex: WorkoutExercise, exIndex: Int) -> some View {
        let exercise = session.exercise(for: wex)
        let tracking = exercise?.tracking ?? .weightReps
        let sets = session.sets(for: wex)
        let prev = previous[wex.exerciseId] ?? []
        Section {
            if let notes = wex.notes { Text(notes).font(.footnote).foregroundStyle(.secondary) }
            ForEach(Array(sets.enumerated()), id: \.element.id) { setIndex, set in
                let typeIndex = Self.typeIndex(of: set, in: sets)
                SetRowView(set: set, label: Self.label(for: set, in: sets), tracking: tracking,
                           previous: PreviousPerformance.match(previous: prev, type: set.setType, index: typeIndex),
                           formatter: app.formatter, bands: app.settings?.bands ?? UserSettings.defaultBands,
                           idSuffix: "\(exIndex)-\(setIndex)", session: session) {
                    if let rest = session.restSeconds(after: wex, defaultRestS: app.settings?.defaultRestS ?? 120) {
                        app.restTimer.start(seconds: rest, detail: "\(exercise?.name ?? "") · set \(setIndex + 1) of \(sets.count)")
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { try? session.removeSet(set) }
                }
            }
            Button("Add set", systemImage: "plus") { _ = try? session.addSet(to: wex) }
                .font(.subheadline)
                .accessibilityIdentifier("addSet-\(exIndex)")
        } header: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise?.name ?? wex.exerciseId).font(.headline).textCase(nil)
                        .accessibilityIdentifier("exerciseName-\(exIndex)")
                    if let s = wex.superset { Text("Superset \(s)").font(.caption).foregroundStyle(.tint).textCase(nil) }
                }
                Spacer()
                Menu {
                    Button("Notes", systemImage: "note.text") { notesText = wex.notes ?? ""; notesTarget = wex }
                    Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath") { swapTarget = wex }
                    if tracking == .weightReps {
                        Button("Plate calculator", systemImage: "circle.grid.2x1") {
                            plateTarget = PlateTarget(kg: sets.last(where: { $0.weightKg != nil })?.weightKg ?? prev.last?.weightKg)
                        }
                        Button("Warm-up sets", systemImage: "flame") { warmupTarget = wex }
                    }
                    Menu("Rest timer") {
                        ForEach([0, 30, 60, 90, 120, 150, 180, 240, 300], id: \.self) { s in
                            Button(s == 0 ? "Off" : UnitFormatter.duration(Double(s))) { try? session.setRest(s, for: wex) }
                        }
                    }
                    if wex.superset != nil {
                        Button("Remove from superset") { try? session.removeFromSuperset(wex) }
                    } else {
                        Button("Superset with next") { try? session.supersetWithNext(wex) }
                    }
                    Button("Remove exercise", systemImage: "trash", role: .destructive) { try? session.removeExercise(wex) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityIdentifier("exerciseMenu-\(exIndex)")
            }
        }
    }

    private func loadPrevious(_ exercises: [WorkoutExercise]) {
        for wex in exercises where previous[wex.exerciseId] == nil {
            previous[wex.exerciseId] = (try? PreviousPerformance.lastSets(
                exerciseId: wex.exerciseId, excludingWorkoutId: session.workout.id, in: session.context)) ?? []
        }
    }

    private func completedCount(_ exercises: [WorkoutExercise]) -> Int {
        exercises.reduce(0) { $0 + session.sets(for: $1).filter(\.isCompleted).count }
    }

    /// Position of the set among sets of the same kind (warm-ups vs everything else).
    static func typeIndex(of set: WorkoutSet, in sets: [WorkoutSet]) -> Int {
        let isWarmup = set.setType == .warmup
        return sets.filter { ($0.setType == .warmup) == isWarmup }.firstIndex { $0.id == set.id } ?? 0
    }

    /// "1", "2"… for working sets; "W", "D", "F", "N" for the other types.
    static func label(for set: WorkoutSet, in sets: [WorkoutSet]) -> String {
        guard set.setType == .normal else { return set.setType.shortLabel }
        let normals = sets.filter { $0.setType == .normal }
        return "\((normals.firstIndex { $0.id == set.id } ?? 0) + 1)"
    }
}

/// Bottom bar with the running rest countdown.
struct RestTimerBar: View {
    let timer: RestTimerController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if timer.state.isRunning(at: context.date) {
                HStack(spacing: 16) {
                    ProgressView(value: timer.state.progress(at: context.date))
                        .progressViewStyle(.circular)
                    Text(UnitFormatter.duration(timer.state.remaining(at: context.date)))
                        .font(.title2.bold()).monospacedDigit()
                        .accessibilityIdentifier("restRemaining")
                    Spacer()
                    Button("−15") { timer.adjust(by: -15) }.buttonStyle(.bordered)
                    Button("+15") { timer.adjust(by: 15) }.buttonStyle(.bordered)
                    Button("Skip") { timer.skip() }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("skipRest")
                }
                .padding()
                .background(.regularMaterial)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("restTimer")
            }
        }
    }
}

/// Drag-to-reorder list of the workout's exercises.
struct ReorderExercisesView: View {
    let session: WorkoutSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(session.exercises) { wex in
                    Text(session.exercise(for: wex)?.name ?? wex.exerciseId)
                }
                .onMove { from, to in try? session.moveExercises(from: from, to: to) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 133 tests in 33 suites passed`.

- [ ] **Step 6: Commit**

```bash
git add ios/Eddy/Features/Workout ios/EddyTests/LiveWorkoutViewTests.swift
git commit -m "feat(ios): live workout screen with set rows, rest bar and workout tools"
```

---

### Task 26: App shell (sign-in gate, tabs, Today, History, placeholders, sync triggers)

**Files:**
- Create: `ios/Eddy/App/RootView.swift`, `ios/Eddy/App/SignInView.swift`, `ios/Eddy/Features/Today/TodayView.swift`, `ios/Eddy/Features/History/HistoryView.swift`, `ios/Eddy/Features/Body/BodyView.swift`, `ios/Eddy/Features/Fuel/FuelView.swift`
- Modify: `ios/Eddy/App/EddyApp.swift` (real entry point)
- Test: `ios/EddyTests/ShellQueryTests.swift`

**Interfaces:**
- Consumes: `AppModel` (Task 19); `LiveWorkoutView` (Task 25); `TrainView` (Task 24); `SettingsToolbarButton` (Task 22); `PreviousPerformance.describe` (Task 13).
- Produces:
  - `RootView`. It shows `SignInView` when signed out, otherwise `MainTabView` (Today, Train, Body, History, Fuel). The live workout is a full-screen cover while `app.activeSession != nil`. It runs `app.refresh()` when the user id changes (sign-in and launch) and when the scene becomes active (spec §6 "on app open and foreground"). Workout finish already triggers a sync in `AppModel`.
  - `SignInView` with `SignInWithAppleButton` (requests `.email`) and, in `#if DEBUG`, a **Dev sign-in** button (identifier `devSignIn`) that calls `app.auth.devSignIn()`.
  - `TodayView` (M1 placeholder: "Start empty workout" with identifier `startEmptyWorkout`, the five most recent finished workouts via `static var recent: FetchDescriptor<Workout>`, and the last sync error), `WorkoutRow`, `HistoryView` (all finished workouts, newest first), `WorkoutDetailView(workoutId:)` (read-only sets; delete tombstones the workout, its exercises and sets, then syncs), `BodyView` and `FuelView` placeholders.
  - `EddyApp` creates one `AppModel` and injects it with `.environment(app)` and `.modelContainer(app.container)`.

- [ ] **Step 1: Write the failing test**

Create `ios/EddyTests/ShellQueryTests.swift`:

```swift
import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct ShellQueryTests {
    @Test func todayShowsFiveMostRecentFinishedWorkouts() throws {
        let context = try makeContext()
        for i in 0..<7 {
            context.insert(Workout(name: "W\(i)", startedAt: t0.addingTimeInterval(Double(i) * 3600),
                                   endedAt: t0.addingTimeInterval(Double(i) * 3600 + 60)))
        }
        context.insert(Workout(name: "Live", startedAt: t0.addingTimeInterval(99_999)))
        let deleted = Workout(name: "Deleted", startedAt: t0.addingTimeInterval(88_888), endedAt: t0.addingTimeInterval(88_900))
        deleted.deletedAt = t0
        context.insert(deleted)
        try context.save()
        #expect(try context.fetch(TodayView.recent).map(\.name) == ["W6", "W5", "W4", "W3", "W2"])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `ios/scripts/test.sh EddyTests/ShellQueryTests`
Expected: `** TEST FAILED **` with compile errors such as `error: cannot find 'TodayView' in scope` (the code under test does not exist yet).

- [ ] **Step 3: Implement the tabs**

Create `ios/Eddy/Features/Today/TodayView.swift`:

```swift
import SwiftData
import SwiftUI

/// M1 placeholder for Today: start a workout and see recent ones. Planned workouts arrive in M4.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Query(TodayView.recent) private var recent: [Workout]

    static var recent: FetchDescriptor<Workout> {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.deletedAt == nil },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        return d
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        app.startEmptyWorkout()
                    } label: {
                        Label("Start empty workout", systemImage: "plus.circle.fill").font(.headline)
                    }
                    .accessibilityIdentifier("startEmptyWorkout")
                } footer: {
                    Text("Today's planned workout will appear here once Claude is connected.")
                }
                Section("Recent workouts") {
                    if recent.isEmpty {
                        Text("No workouts yet").foregroundStyle(.secondary)
                    }
                    ForEach(recent) { w in
                        NavigationLink(value: w.id) { WorkoutRow(workout: w) }
                    }
                }
                if let error = app.lastSyncError {
                    Section { Text("Sync: \(error)").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Today")
            .navigationDestination(for: UUID.self) { id in WorkoutDetailView(workoutId: id) }
            .toolbar { SettingsToolbarButton() }
            .refreshable { await app.syncNow() }
        }
    }
}

/// One line in a workout list: name, date, duration.
struct WorkoutRow: View {
    let workout: Workout
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.name).font(.headline)
            HStack {
                Text(workout.startedAt, format: .dateTime.weekday().day().month().hour().minute())
                if let end = workout.endedAt {
                    Text("· \(UnitFormatter.duration(end.timeIntervalSince(workout.startedAt)))")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
```

Create `ios/Eddy/Features/History/HistoryView.swift`:

```swift
import SwiftData
import SwiftUI

/// M1: a simple list of finished workouts. Calendar, charts and PRs arrive in M2.
struct HistoryView: View {
    @Query(filter: #Predicate<Workout> { $0.endedAt != nil && $0.deletedAt == nil },
           sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]

    var body: some View {
        NavigationStack {
            List(workouts) { w in
                NavigationLink(value: w.id) { WorkoutRow(workout: w) }
            }
            .overlay {
                if workouts.isEmpty {
                    ContentUnavailableView("No workouts", systemImage: "clock",
                                           description: Text("Finished workouts and Hevy imports show up here."))
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { id in WorkoutDetailView(workoutId: id) }
        }
    }
}

/// Read-only view of a finished workout, with delete.
struct WorkoutDetailView: View {
    let workoutId: UUID
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let workout = try? Workout.find(id: workoutId, in: context)
        let exercises = (try? WorkoutExercise.forWorkout(workoutId, in: context)) ?? []
        List {
            if let workout {
                Section {
                    WorkoutRow(workout: workout)
                    if let notes = workout.notes { Text(notes) }
                }
            }
            ForEach(exercises) { wex in
                let ex = try? Exercise.find(id: wex.exerciseId, in: context)
                Section(ex?.name ?? wex.exerciseId) {
                    ForEach(Array(((try? WorkoutSet.forExercise(wex.id, in: context)) ?? []).enumerated()), id: \.element.id) { i, s in
                        HStack {
                            Text(s.setType == .normal ? "\(i + 1)" : s.setType.shortLabel)
                                .frame(width: 24).foregroundStyle(.secondary)
                            Text(PreviousPerformance.describe(SetSnapshot(s), tracking: ex?.tracking ?? .weightReps,
                                                              formatter: app.formatter))
                        }
                    }
                }
            }
            Section {
                Button("Delete workout", role: .destructive) {
                    deleteWorkout(exercises: exercises)
                    dismiss()
                }
            }
        }
        .navigationTitle(workout?.name ?? "Workout")
    }

    private func deleteWorkout(exercises: [WorkoutExercise]) {
        guard let workout = try? Workout.find(id: workoutId, in: context) else { return }
        let now = Date.now
        for wex in exercises {
            for s in (try? WorkoutSet.forExercise(wex.id, in: context)) ?? [] { s.markDeleted(at: now) }
            wex.markDeleted(at: now)
        }
        workout.markDeleted(at: now)
        try? context.save()
        Task { await app.syncNow() }
    }
}
```

Create `ios/Eddy/Features/Body/BodyView.swift`:

```swift
import SwiftUI

/// Placeholder until M2 (measurements), M3 (recovery heatmap) and M5 (skills).
struct BodyView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Body", systemImage: "figure.arms.open",
                                   description: Text("Recovery heatmap, skills and measurements are coming."))
                .navigationTitle("Body")
        }
    }
}
```

Create `ios/Eddy/Features/Fuel/FuelView.swift`:

```swift
import SwiftUI

/// Placeholder until M9 (protein tracking).
struct FuelView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Fuel", systemImage: "fork.knife",
                                   description: Text("Protein tracking is coming."))
                .navigationTitle("Fuel")
        }
    }
}
```

- [ ] **Step 4: Implement the shell and the real entry point**

Create `ios/Eddy/App/SignInView.swift`:

```swift
import AuthenticationServices
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var working = false

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Eddy").font(.largeTitle.bold())
            Text("Log every session. Offline first. Claude plans the rest.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email]
            } onCompletion: { result in
                Task {
                    working = true
                    await app.auth.handleAppleSignIn(result)
                    working = false
                }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 50)
            #if DEBUG
            Button("Dev sign-in") {
                Task {
                    working = true
                    await app.auth.devSignIn()
                    working = false
                }
            }
            .accessibilityIdentifier("devSignIn")
            #endif
            if working { ProgressView() }
            if let error = app.auth.lastError {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }
}
```

Create `ios/Eddy/App/RootView.swift`:

```swift
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if app.auth.userId == nil {
                SignInView()
            } else {
                MainTabView()
                    .fullScreenCover(isPresented: Binding(get: { app.activeSession != nil }, set: { _ in })) {
                        if let session = app.activeSession {
                            LiveWorkoutView(session: session)
                                .environment(app)
                        }
                    }
            }
        }
        .task(id: app.auth.userId) { await app.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await app.refresh() } }
        }
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            Tab("Today", systemImage: "sun.max") { TodayView() }
            Tab("Train", systemImage: "dumbbell") { TrainView() }
            Tab("Body", systemImage: "figure.arms.open") { BodyView() }
            Tab("History", systemImage: "clock.arrow.circlepath") { HistoryView() }
            Tab("Fuel", systemImage: "fork.knife") { FuelView() }
        }
    }
}
```

Replace the whole of `ios/Eddy/App/EddyApp.swift` with:

```swift
import SwiftData
import SwiftUI

@main
struct EddyApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .modelContainer(app.container)
        }
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `ios/scripts/test.sh EddyTests`
Expected: `** TEST SUCCEEDED **` and `✔ Test run with 134 tests in 34 suites passed`.

- [ ] **Step 6: Commit**

```bash
git add ios/Eddy/App ios/Eddy/Features/Today ios/Eddy/Features/History ios/Eddy/Features/Body ios/Eddy/Features/Fuel ios/EddyTests/ShellQueryTests.swift
git commit -m "feat(ios): app shell with sign-in gate, tabs, Today and History"
```

---

### Task 27: Live-workout happy path XCUITest and end-to-end check

**Files:**
- Modify: `ios/EddyUITests/LiveWorkoutUITests.swift` (replace the launch smoke test)

**Interfaces:**
- Consumes: the `-eddy-ui-testing` launch mode and `UITestSeeder` fixtures (Task 19), plus the accessibility identifiers from Tasks 24–26.
- Produces: `LiveWorkoutUITests.testLogRoutineWorkoutEndToEnd`. The test opens Train → Push Day → Start routine, checks the previous set "60 kg × 8" inline, logs 62.5 × 8 on set 1 and ticks it, sees the rest timer start and skips it, then taps Finish → Finish. The summary must show 1 set (the unticked set 2 was dropped) and a PR for the bench, and History must list "Push Day".

- [ ] **Step 1: Write the UI test**

Replace the whole of `ios/EddyUITests/LiveWorkoutUITests.swift` with:

```swift
import XCTest

/// Happy path: start a routine, log a set, rest, finish, see it in History.
/// Runs with `-eddy-ui-testing`: in-memory store, signed-in stub user, seeded fixtures, no network.
@MainActor
final class LiveWorkoutUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testLogRoutineWorkoutEndToEnd() {
        let app = XCUIApplication()
        app.launchArguments = ["-eddy-ui-testing"]
        app.launch()

        // Train → Push Day → Start routine
        app.tabBars.buttons["Train"].tap()
        let routine = app.buttons["routine-Push Day"]
        XCTAssertTrue(routine.waitForExistence(timeout: 10))
        routine.tap()
        app.buttons["startRoutine"].tap()

        // Live workout shows the exercise and the previous performance inline
        XCTAssertTrue(app.staticTexts["exerciseName-0"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["exerciseName-0"].label, "Bench Press (UI Test)")
        XCTAssertTrue(app.buttons["previous-0-0"].label.contains("60 kg × 8"))

        // Log 62.5 × 8 on set 1
        let weight = app.textFields["weight-0-0"]
        weight.tap()
        weight.typeText("62.5")
        let reps = app.textFields["reps-0-0"]
        reps.tap()
        reps.typeText("8")
        app.buttons["complete-0-0"].tap()

        // Rest timer starts automatically; skip it
        let skip = app.buttons["skipRest"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertFalse(skip.waitForExistence(timeout: 2))

        // Finish → summary with one set and a PR
        app.buttons["finishWorkout"].tap()
        let confirm = app.alerts.buttons["Finish"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["summaryDone"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["summarySets"].label, "1")          // the unticked set 2 was dropped
        XCTAssertTrue(app.staticTexts["pr-ui-bench-press"].exists)          // 62.5 × 8 beats last week's 60 × 8
        app.buttons["summaryDone"].tap()

        // History lists the finished workout
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Push Day"].waitForExistence(timeout: 5))
    }
}
```

- [ ] **Step 2: Run it**

Run: `ios/scripts/test.sh EddyUITests`
Expected: `** TEST SUCCEEDED **` and `Test Case '-[EddyUITests.LiveWorkoutUITests testLogRoutineWorkoutEndToEnd]' passed`.

If a query fails, open `$TMPDIR/eddy-test.log` and search for the failing line. The alert button is queried with `.firstMatch` because "Finish" matches more than one element while the alert is up.

- [ ] **Step 3: Run the whole suite with the contracts §10 command**

Run: `xcodegen generate --spec ios/project.yml && xcodebuild test -project ios/Eddy.xcodeproj -scheme Eddy -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' 2>&1 | grep -E "Test run with|Executed|\*\* TEST"`
Expected: `✔ Test run with 134 tests in 34 suites passed`, `Executed 1 test, with 0 failures`, `** TEST SUCCEEDED **`.

- [ ] **Step 4: Manual check against the local backend (optional; needs M1a)**

In one terminal run `pnpm --filter backend dev` (with `DEV_AUTH=1` in `backend/.dev.vars`). Then open `ios/Eddy.xcodeproj` in Xcode and run the `Eddy` scheme on iPhone 17 Pro. Tap **Dev sign-in**, then:
1. The library lists about 900 exercises.
2. Start an empty workout, add Bench Press, log two sets and finish.
3. Check the data landed:

   Run: `pnpm -C backend exec wrangler d1 execute eddy --local --command "SELECT count(*) AS n FROM sets"`
   Expected: `n` ≥ 2.
4. Settings → Import from Hevy with a Hevy CSV: map any unmatched names and import. History then lists the imported workouts.

- [ ] **Step 5: Commit**

```bash
git add ios/EddyUITests/LiveWorkoutUITests.swift
git commit -m "test(ios): live-workout happy path XCUITest"
```

---

## Self-review (run against the spec after writing the plan)

**1. Spec coverage** (spec §14 milestone 1, iOS half; §6; §10):

| Requirement | Task |
|---|---|
| XcodeGen project: app, Live Activity widget, unit + UI test targets, xcconfig, entitlements, `EddyAPIBaseURL`, `NSSupportsLiveActivities` | 1 |
| UUIDv7 client IDs; ISO-8601 ms timestamps; metric storage with kg ↔ lb display | 2 |
| JSONValue rows; `SyncRecord` + registry; every M1 SwiftData model with `toRow`/`apply` | 3, 5–8 |
| TemplateDoc Codable mirror (contracts §8) | 4 |
| APIClient with token refresh on 401; Keychain session | 9 |
| SyncEngine: push ≤ 500, pull while `has_more`, cursor `eddy.sync.cursor`, rejected rows kept, live workout held back | 10 |
| Sign in with Apple + Debug dev sign-in | 11, 26 |
| Reference data bundled for first launch, then `/v1/reference?since=` deltas | 12 |
| Live workout: previous performance inline | 13, 25 |
| Finish summary with PRs | 14, 25 |
| Plate calculator (bar + plate inventory from settings); warm-up generator | 15, 25 |
| Start from routine or empty; every tracking type (bodyweight added/assist with band picker, holds, per-side, duration, distance); RIR 0–5+; set types; supersets; notes; add/reorder/swap; crash-safe; finish triggers sync | 16, 19, 25 |
| Rest timer auto-start, per-exercise default, Live Activity + local notification | 17, 25 |
| Swap via `/v1/exercises/:id/substitutes`, local muscle matching offline | 18, 25 |
| Exercise library: search, filter by muscle/equipment/category, detail with images and instructions, custom exercises with muscle roles and tracking type | 20 |
| Hevy import: file → preview → map unmatched (suggestions, search, create custom) → commit → sync | 21 |
| Settings: units, time zone, training status, default rest, bar and plates, bands, equipment profiles CRUD, sign out | 22 |
| Routines and folders: CRUD, reorder, move, duplicate; routine editor with supersets, rep ranges, RIR targets, rest | 23, 24 |
| Tab shell: Today placeholder (start empty + recent), Train, Body placeholder, History list, Fuel placeholder; sync on open and foreground | 26 |
| XCUITest live-workout happy path with a launch argument that skips auth and seeds data | 19, 27 |

Gaps (intentionally outside this plan, owned by later milestones or not requested): the HealthKit write on finish (spec §10 "saved to HealthKit") is M6; the `BGAppRefresh` sync trigger (spec §6) is not built in M1 (sync runs on open, foreground and finish); per-exercise history on the detail screen and charts are M2; Settings rows for muscle overrides, GTG, Health, API keys and acknowledgements arrive with M3, M8, M6, M4 and M2 respectively; Today's planned workout is M4.

**2. Placeholder scan:** searched the plan for "TBD", "TODO", "implement later", "fill in", "appropriate", "similar to Task" and "handle edge cases". None appear in steps. The only placeholders are product placeholders by design (the Body and Fuel screens, the Today "planned workout" footer) and the stub `reference.json` that is created only when M1a's generated file is absent.

**3. Type consistency:** every code block was compiled in plan order, by replaying this document task by task in an empty directory. Names shared across tasks were checked by the compiler: `SyncRecord.syncId`, `fetchDirty(in:)`, `touch(at:)`, `markDeleted(at:)`, `Row.json(_:as:)`, `WorkoutSession.restSeconds(after:defaultRestS:)`, `WorkoutSession.complete(_:fallback:)`, `PreviousPerformance.match(previous:type:index:)`, `RestTimerController.start(seconds:detail:)`, `AppModel.finishActiveWorkout()`/`closeFinishedWorkout()`, `RoutineStore.save(_:into:)`, `SettingsToolbarButton`, and the accessibility identifiers used by the XCUITest (`routine-Push Day`, `startRoutine`, `exerciseName-0`, `previous-0-0`, `weight-0-0`, `reps-0-0`, `complete-0-0`, `skipRest`, `finishWorkout`, `summarySets`, `pr-ui-bench-press`, `summaryDone`).

**4. Review Focus:** the five items at the top each have a test in the owning task (Tasks 2, 5, 7, 9, 10, 16, 18). Other risky inputs that are covered too: lb input round trip (Task 2 `roundTripThroughInputIsStable`), limited plate inventories where greedy fails (Task 15), `0/1` booleans and JSON-string columns from D1 (Task 3), legacy scalar `equipment` (Task 5), a rejected row (Task 10), a tombstone pulled from the server (Task 10), tables from later milestones in a pull (Task 10), and a failed Hevy preview with a server message (Task 21).

**Replay result:** 134 unit tests in 34 suites pass after Task 27, plus `LiveWorkoutUITests.testLogRoutineWorkoutEndToEnd`. Each task's "verify it fails" step fails with the stated error, and each "verify it passes" step passes with the stated count.

### Open risks for the executor

- **Equipment vocabulary across plans.** This plan follows M1a (`pull_up_bar`, `[]` = bodyweight). The M4 and M7 plans describe equipment as free-exercise-db strings (`"body only"`, `"pull-up bar"`). Reconcile those plans with M1a before they are executed.
- **Later plans that edit these files.** The M2 plan inserts a row into `ExerciseDetailView.swift` "after the instructions section". The M8 plan inserts into `SettingsView.swift` "after the equipment-profiles section" (here, Equipment profiles is a `NavigationLink` inside the "Workout" section). Both anchors exist, but they were written without this plan.
- **Pull throughput.** `apply(row:in:)` fetches by id per row on the main actor. A multi-year Hevy import (tens of thousands of sets) pulls in 1,000-row pages and can stall the UI for a few seconds per page. If that shows up, add a per-table batch apply (one `#Predicate { ids.contains($0.id) }` fetch per page).
- **Store reset loses unsynced rows** (deviation 5). That is acceptable in development only. Add `VersionedSchema` + `SchemaMigrationPlan` before the first TestFlight build.
- **Live Activity and notification** behaviour is covered only through the `RestAlertPresenting` fake; verify them by hand on a simulator or device (lock screen and Dynamic Island).
- **Two plans edit `00-contracts.md`.** Task 5 here edits §10, and M1a Task 20 adds §12. The sections differ, but rebase carefully if both are in flight.
