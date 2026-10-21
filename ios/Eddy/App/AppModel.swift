import Foundation
import Observation
import SwiftData
import UIKit

/// Forwards APIClient's "session expired" callback to the AuthManager created after it.
@MainActor
final class SessionExpiryRelay {
    weak var auth: AuthManager?
    func fire() { auth?.sessionExpired() }
}

/// What a refresh does. In the foreground: upload pending photos, sync, fetch the reference delta and recovery, and
/// look for new plans. In the background (BGAppRefresh, a HealthKit delivery, a notification action, a launch in the
/// background): only the sync and the plan-ready check the notifications need; the rest waits for the app to open,
/// so a background wake costs one sync request instead of up to four requests and a photo upload.
enum RefreshScope: Equatable, Sendable {
    case full
    case background

    init(appIsInForeground: Bool) { self = appIsInForeground ? .full : .background }

    var includesForegroundWork: Bool { self == .full }
}

/// Owns the services and the live workout. Injected into the view tree with `.environment`.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let auth: AuthManager
    let api: APIClient
    let restTimer: RestTimerController
    /// A timed set's hold in the live workout (`AppModel+Hold`).
    let holdTimer: HoldTimerController
    /// Server-computed recovery state (M3), cached on disk for offline "as of" display.
    let trainingState: TrainingStateStore
    /// Server-computed skill progress (M5), one cached response per skill.
    let skillProgress: SkillProgressStore
    let isUITesting: Bool
    @ObservationIgnored let syncEngine: SyncEngine?
    @ObservationIgnored let reference: ReferenceLoader
    /// Apple Health import, export and observers (M6). Inert (unavailable) in UI-test runs.
    @ObservationIgnored private(set) var health: HealthSyncCoordinator!
    /// `.standard`, or a throwaway suite in UI-test runs.
    @ObservationIgnored let defaults: UserDefaults
    /// The rest-over alert; a hold schedules the rest that follows it here too (`AppModel+Hold`).
    @ObservationIgnored let presenter: any RestAlertPresenting
    /// M8: grease-the-groove notification schedule (one of the coordinator's schedulers).
    @ObservationIgnored let gtg: GTGNotificationService
    /// Notifications: every scheduled notification, the one permission flow and the app's notification delegate.
    @ObservationIgnored let notifications: NotificationCoordinator
    let permissions: NotificationPermissionService
    @ObservationIgnored var notificationDelegate: EddyNotificationDelegate?
    /// The workout and GTG day Live Activities (notifications spec §8.1, §9.6).
    @ObservationIgnored let workoutActivity = WorkoutActivityController()
    @ObservationIgnored let gtgDayActivity = GTGDayActivityController()
    /// Live PR detection and the PR toast (`AppModel+Achievements`).
    @ObservationIgnored let achievements: PRTracker
    /// Last time's sets per exercise for the Live Activity's "Last:" line (filled as the live workout loads them).
    @ObservationIgnored var activityPrevious: [String: [SetSnapshot]] = [:]
    /// How many times the workout activity's state was built (tests check a burst builds it once).
    @ObservationIgnored var workoutActivityBuilds = 0
    /// Background-task assertions (`AppModel+Background`); a no-op in UI-test mode, a fake in tests.
    @ObservationIgnored var backgroundTasks: any BackgroundTaskAsserting
    @ObservationIgnored var backgroundWork: [Int: BackgroundWork] = [:]
    @ObservationIgnored var nextBackgroundWorkKey = 0
    /// Where a notification tap asked to go; `RootView` consumes it.
    var pendingRoute: AppRoute?
    /// Settings › Account › Delete account is running: no refresh (sync, photo upload) starts (`AppModel+Account`).
    @ObservationIgnored var isDeletingAccount = false
    /// A deletion whose answer never came is being checked with the server: RootView shows none of the account until
    /// it is settled (`AppModel+Account`).
    var isConfirmingAccountDeletion = false
    /// The check in flight, so a launch's refreshes share one.
    @ObservationIgnored var accountDeletionCheck: Task<Void, Never>?
    /// GET /v1/me, the account check after an unconfirmed deletion (a test seam).
    @ObservationIgnored var checkAccount: @Sendable () async throws -> Void = {}

    /// The in-progress workout, shown full screen while non-nil and not minimised.
    var activeSession: WorkoutSession?
    /// The workout the user minimised (⌄): it keeps running behind the resume bar. Held by id, so a workout started
    /// later is never minimised.
    private(set) var minimisedWorkoutId: UUID?
    private(set) var isSyncing = false
    /// A short, readable reason the last sync failed (nil after a success).
    private(set) var lastSyncError: String?
    /// When a sync last succeeded; kept across launches.
    private(set) var lastSyncedAt: Date?
    nonisolated static let lastSyncedAtKey = "eddy.sync.lastSyncedAt"

    var context: ModelContext { container.mainContext }

    /// The settings row as values (`AppModel+Settings`): rebuilt when the row is saved or the account changes.
    var settingsSnapshot = SettingsSnapshot()
    /// How many times the snapshot was rebuilt (tests check reads do not fetch).
    @ObservationIgnored var settingsFetches = 0
    @ObservationIgnored var settingsObserver: (any NSObjectProtocol)?
    /// `gtgScheduleInput()`'s cache, and how many times it loaded (tests).
    @ObservationIgnored var gtgInputCache: GTGInputCache?
    @ObservationIgnored var gtgInputLoads = 0

    /// The app's one model. Created at launch by `EddyApp` (also when iOS launches the app in the background for a
    /// Live Activity button or a notification action), so the intents and the delegate can reach it.
    static let shared = AppModel()

    /// `defaults`, `gtgCenter` and `syncAPI` are test seams; the app passes none of them.
    init(uiTesting: Bool = AppConfig.isUITesting, defaults injectedDefaults: UserDefaults? = nil,
         gtgCenter: (any GTGNotificationCenter)? = nil, syncAPI: (any SyncAPI)? = nil) {
        let launch = Perf.signposter.beginInterval("launch", id: Perf.signposter.makeSignpostID())
        isUITesting = uiTesting
        let defaults: UserDefaults
        if let injectedDefaults {
            defaults = injectedDefaults
        } else if uiTesting {
            defaults = UserDefaults(suiteName: "eddy.uitesting")!
            defaults.removePersistentDomain(forName: "eddy.uitesting")
            // Screenshots in each theme: `-eddy-appearance book|light|dark|system`.
            if let appearance = EddyAppearance.launchOverride(ProcessInfo.processInfo.arguments) {
                defaults.set(appearance.rawValue, forKey: EddyAppearance.storageKey)
            }
        } else {
            defaults = .standard
        }
        self.defaults = defaults

        do {
            container = try EddySchema.makeContainer(inMemory: uiTesting, defaults: defaults)
        } catch {
            // Even a fresh on-disk store failed (disk full, file protection): run on a store in memory rather than
            // crash on every launch. Nothing is lost on disk; the next launch tries the real store again.
            container = (try? EddySchema.makeContainer(inMemory: true, defaults: defaults))
                ?? { fatalError("Could not open the Eddy store: \(error)") }()
        }
        let center: any NotificationCenterClient = gtgCenter
            ?? (uiTesting ? InMemoryNotificationCenterClient() : SystemNotificationCenterClient())
        let gtg = GTGNotificationService(container: container, center: center, defaults: defaults)
        let permissions = NotificationPermissionService(center: center, defaults: defaults, readsActivities: !uiTesting)
        gtg.permissions = permissions
        self.gtg = gtg
        self.permissions = permissions
        notifications = NotificationCoordinator(container: container, center: center, defaults: defaults, gtg: gtg,
                                                permissions: permissions)
        achievements = PRTracker(container: container, center: center)

        let tokens: any TokenStore = uiTesting
            ? InMemoryTokenStore(AuthTokens(accessToken: "ui", refreshToken: "ui", expiresIn: 3600,
                                            userId: UITestSeeder.userId.wireString))
            : KeychainTokenStore()
        let relay = SessionExpiryRelay()
        api = APIClient(baseURL: AppConfig.apiBaseURL(), tokens: tokens, onSessionExpired: { await relay.fire() })
        auth = AuthManager(api: api, tokens: tokens)
        relay.auth = auth
        let client = api
        // UI-test mode serves a seeded state: no network call for the heatmap.
        let fetchTrainingState: @Sendable () async throws -> Data
        if uiTesting {
            let demo = ProcessInfo.processInfo.arguments.contains(UITestSeeder.demoArgument)
            fetchTrainingState = { UITestSeeder.trainingStateJSON(demo: demo) }
        } else {
            fetchTrainingState = { try await client.sendData(Endpoints.trainingState()) }
        }
        trainingState = TrainingStateStore(
            fetch: fetchTrainingState,
            cacheURL: uiTesting
                ? FileManager.default.temporaryDirectory.appending(path: "eddy-uitesting/training-state.json")
                : TrainingStateStore.defaultCacheURL)
        if uiTesting { trainingState.clear() }
        skillProgress = uiTesting
            ? SkillProgressStore(fetch: { _ in throw URLError(.notConnectedToInternet) },
                                 cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "eddy-uitesting/skill-progress"))
            : SkillProgressStore.live(api: client)
        if uiTesting { skillProgress.clear() }

        backgroundTasks = uiTesting ? NoBackgroundTasks() : UIKitBackgroundTasks()
        if uiTesting { appIsInForeground = { true } }
        let systemPresenter = uiTesting ? nil : SystemRestAlertPresenter(center: center)
        let presenter: any RestAlertPresenting = systemPresenter ?? NoopRestAlertPresenter()
        self.presenter = presenter
        restTimer = RestTimerController(presenter: presenter, endAlert: uiTesting ? nil : SystemRestEndAlert())
        let holdPresenter = uiTesting ? nil : SystemHoldAlertPresenter(center: center)
        holdTimer = HoldTimerController(presenter: holdPresenter ?? NoopHoldAlertPresenter(),
                                        endAlert: uiTesting ? nil : SystemRestEndAlert())

        let context = container.mainContext
        if let syncAPI {
            syncEngine = SyncEngine(context: context, api: syncAPI, defaults: defaults)
        } else {
            syncEngine = uiTesting ? nil : SyncEngine(context: context, api: api, defaults: defaults)
        }
        lastSyncedAt = defaults.object(forKey: Self.lastSyncedAtKey) as? Date
        reference = ReferenceLoader(context: context, api: uiTesting ? nil : api, defaults: defaults)
        if uiTesting {
            checkAccount = { try await UITestAccountService().checkAccount() }
        } else {
            checkAccount = { try await client.checkAccount() }
        }
        // Settled by the first refresh (`resolvePendingAccountDeletion`).
        isConfirmingAccountDeletion = auth.userId != nil && defaults.bool(forKey: AccountDefaults.deletionPendingKey)

        if uiTesting {
            try? UITestSeeder.seed(context)
            if ProcessInfo.processInfo.arguments.contains(UITestSeeder.demoArgument) {
                try? UITestSeeder.seedDemo(context, reference: reference)
            }
        } else {
            _ = try? reference.loadBundledIfNeeded()
        }
        ensureSettingsRow()
        reloadSettings()
        observeSettings()
        activeSession = try? WorkoutSession.resume(in: context)

        health = HealthSyncCoordinator(
            service: uiTesting ? UITestHealthService.make() : HealthKitService.shared,
            context: context,
            defaults: defaults,
            // Pushes the import and pulls the server's rows, then refreshes recovery (calves turn orange after a run).
            syncNow: { [weak self] in await self?.refresh(afterLocalChange: true) }
        )
        // Observer queries must be registered at launch for HealthKit background delivery.
        Task { [weak self] in await self?.health.startBackgroundObservation() }
        // M8: before launch finishes, so actions tapped while the app was not running reach the delegate.
        if !uiTesting { installNotificationDelegate() }
        systemPresenter?.config = { [weak self] in self?.restAlertConfig() ?? RestAlertConfig() }
        holdPresenter?.config = { [weak self] in self?.restAlertConfig() ?? RestAlertConfig() }
        restTimer.onChange = { [weak self] in self?.refreshWorkoutActivity() }
        holdTimer.onChange = { [weak self] in self?.holdChanged() }
        holdTimer.onEvents = { [weak self] in self?.holdRecorded($0) }
        holdTimer.setExists = { [weak self] id in self?.activeSession.flatMap { Self.locate(id, in: $0) } != nil }
        permissions.onChange = { [weak self] in self?.notificationPermissionChanged() }
        notifications.onRescheduled = { [weak self] starts in self?.refreshGTGDayActivity(canStart: starts) }
        configureAchievements()
        if !uiTesting {
            notifications.isAppActive = { UIApplication.shared.applicationState == .active }
            // Spec §8.1 reconcile: adopt the live workout's activity after a relaunch, end the rest.
            workoutActivity.reconcile(liveWorkoutId: activeSession?.workout.id.wireString)
            gtgDayActivity.reconcile(today: DayKey.string(.now, timeZone: timeZone))
        } else {
            workoutActivity.isEnabled = { false }
            gtgDayActivity.isEnabled = { false }
        }
        if let activeSession { resumeLiveWorkout(activeSession) }
        Perf.signposter.endInterval("launch", launch)
    }

    // MARK: - Lifecycle

    @ObservationIgnored private var refreshInFlight: Task<Void, Never>?
    /// When a refresh last completed (successfully or not), for which account, and whether it was a full (foreground)
    /// one.
    @ObservationIgnored private(set) var lastRefresh: (at: Date, userId: UUID, full: Bool)?
    /// Refreshes run (tests check launch's triggers share one).
    @ObservationIgnored private(set) var refreshesRun = 0
    /// What the last refresh ran (tests check a background one skips the foreground-only work).
    @ObservationIgnored private(set) var lastRefreshScope: RefreshScope?
    /// False only while the app runs in the background (a BGAppRefresh, a HealthKit delivery, a notification action
    /// or a launch in the background): a refresh then does only what the background needs (`RefreshScope`).
    /// `.inactive` counts as foreground: a cold launch's first refresh runs before the scene turns active, and must
    /// not be trimmed and then repeated. UI tests (and unit tests, unless they set it) count as foreground.
    @ObservationIgnored var appIsInForeground: @MainActor () -> Bool = { UIApplication.shared.applicationState != .background }
    /// A plain refresh this soon after the last one stands down: launch calls it from sign-in, activation and the Health
    /// import within a second.
    static let refreshDebounce: TimeInterval = 10

    /// Called when signed in and whenever the app becomes active. A plain call joins a refresh in flight, or stands down
    /// when one finished within `refreshDebounce`; `force` (pull to refresh, Sync now) skips only the latter. A call
    /// `afterLocalChange` always runs: the sync engine queues its follow-up push. In the foreground, a background-scoped
    /// refresh (in flight or just finished) does not stand in for a full one. Nothing runs while the account is being
    /// deleted, and a deletion whose answer never came is settled first (`AppModel+Account`).
    func refresh(afterLocalChange: Bool = false, force: Bool = false) async {
        guard auth.userId != nil, !isDeletingAccount else { return }
        if accountDeletionPending {
            await resolvePendingAccountDeletion()
            guard auth.userId != nil else { return }
        }
        guard syncEngine != nil else { return }
        if !afterLocalChange {
            while let refreshInFlight {
                await refreshInFlight.value
                guard appIsInForeground(), lastRefresh?.full == false else { return }
            }
            if !force, let last = lastRefresh, last.userId == auth.userId, last.full || !appIsInForeground(),
               Date.now.timeIntervalSince(last.at) < Self.refreshDebounce { return }
            let task = Task { @MainActor in
                await self.performRefresh(afterLocalChange: false)
                // Same main-actor step as the end of the run: a caller resuming after this starts a new refresh
                // instead of joining a finished one.
                self.refreshInFlight = nil
            }
            refreshInFlight = task
            await task.value
        } else {
            await performRefresh(afterLocalChange: true)
        }
    }

    private func performRefresh(afterLocalChange: Bool) async {
        guard let userId = auth.userId, let syncEngine else { return }
        let scope = RefreshScope(appIsInForeground: appIsInForeground())
        let signpost = Perf.signposter.beginInterval("refresh", id: Perf.signposter.makeSignpostID(),
                                                     "\(scope == .full ? "full" : "background", privacy: .public)")
        defer { Perf.signposter.endInterval("refresh", signpost) }
        refreshesRun += 1
        lastRefreshScope = scope
        defer { lastRefresh = (.now, userId, scope == .full) }
        activeSession?.flushPendingEdits()   // typing waiting for its save goes into this run's store
        await claimStore(for: userId)
        ensureSettingsRow()
        isSyncing = true
        defer { isSyncing = false }
        Breadcrumbs.add(.sync, "Sync started (\(scope == .full ? "full" : "background"))")
        do {
            let report: SyncReport
            if scope.includesForegroundWork {
                // The reference delta does not depend on the sync: fetched alongside the photo upload and the sync.
                async let referenceRefreshed = reference.refresh()
                // Photos added offline upload here too, not only while the photos screen is open (before the sync,
                // which pushes their rows).
                photoUploadPasses += 1
                await PhotoUploader(api: PhotoAPI(transport: api)).uploadPending(in: context)
                report = try await syncEngine.sync(afterLocalChange: afterLocalChange)
                _ = try await referenceRefreshed
            } else {
                // In the background only the sync: a new photo's row is not pushed until its bytes are uploaded, and
                // the next foreground refresh uploads them and fetches the reference delta.
                report = try await syncEngine.sync(afterLocalChange: afterLocalChange)
            }
            lastSyncError = nil
            Breadcrumbs.add(.sync, "Sync done: pushed \(report.pushed), pulled \(report.pulled), rejected \(report.rejected.count)")
            lastSyncedAt = .now
            defaults.set(lastSyncedAt, forKey: Self.lastSyncedAtKey)
            applyPlanChanges()   // the pull may have brought the coach's change to the plan being worked
            // The server recomputes recovery from what was just pushed (a fetch in flight may predate the push);
            // fetched while the plan-ready check runs. Only the app shows it: the background leaves it to the next
            // foreground refresh.
            async let recovery: Void = refreshRecovery(scope, afterPush: report.pushed > 0)
            // Notifications §8.4: a Claude plan for today or tomorrow that just arrived (silent in the foreground).
            if !isUITesting { await notifications.detectPlanReady() }
            await recovery
        } catch {
            // Cancelled (the background time ran out): not a failure to report; the next refresh picks it up.
            if !Task.isCancelled { lastSyncError = SyncStatusText.message(for: error) }
            Breadcrumbs.add(.sync, "Sync failed: \(Task.isCancelled ? "cancelled" : lastSyncError ?? "")")
        }
    }

    /// The background time is up (BGAppRefresh or a background-task assertion expired): stop the network work in
    /// flight. A cancelled sync leaves its rows dirty, and the next sync sends them.
    func cancelNetworkWork() {
        refreshInFlight?.cancel()
        syncEngine?.cancel()
    }

    /// Photo upload passes and recovery fetches run by refreshes (tests check the background skips them).
    @ObservationIgnored private(set) var photoUploadPasses = 0
    @ObservationIgnored private(set) var recoveryRefreshes = 0

    private func refreshRecovery(_ scope: RefreshScope, afterPush: Bool) async {
        guard scope.includesForegroundWork else { return }
        recoveryRefreshes += 1
        await trainingState.refresh(afterPush: afterPush)
    }

    func syncNow() async {
        await refresh(force: true)
    }

    /// `syncNow`, but only waited for up to `timeout` seconds (best-effort: Start pulls the coach's edits first). On
    /// the timeout the sync carries on in the background, uncancelled, and this returns so the caller proceeds with
    /// what is on the phone. Offline fails fast inside the sync, which records its error as usual.
    func syncNow(timeout: TimeInterval) async {
        let race = SyncRace()
        Task { @MainActor in
            await self.refresh(force: true)
            race.finish()
        }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(timeout))
            race.finish()
        }
        await race.wait()
        timer.cancel()
    }

    /// Fire-and-forget sync after a local edit outside the live workout (History, Body). A sync already in
    /// flight gets a follow-up run, so the edit is pushed now rather than on the next foreground. It runs under a
    /// background-task assertion, so leaving the app right after the edit does not cut the push off.
    func requestSync() {
        pushInBackground(reason: "edit", reschedulesAfterPull: false)
    }

    // MARK: - Workouts

    /// The live workout is minimised: the tabs show with the resume bar above the tab bar.
    var isWorkoutMinimised: Bool {
        guard let activeSession else { return false }
        return activeSession.workout.id == minimisedWorkoutId
    }

    /// The live workout's full-screen cover is up.
    var showsLiveWorkout: Bool { activeSession != nil && !isWorkoutMinimised }

    /// ⌄ in the live workout's top bar: the cover goes, the workout, its rest and its Live Activity keep running.
    /// Typing that waits for its save is saved now (the screen that would save it on leaving the app is gone).
    func minimiseWorkout() {
        Breadcrumbs.add(.workout, "Workout minimised")
        activeSession?.flushPendingEdits()
        minimisedWorkoutId = activeSession?.workout.id
    }

    /// The resume bar, a second Start, or the rest-over notification: the live workout full screen again.
    func presentWorkout() {
        if minimisedWorkoutId != nil { Breadcrumbs.add(.workout, "Workout shown") }
        minimisedWorkoutId = nil
    }

    /// With a workout already running, shows it instead.
    func startEmptyWorkout() {
        guard activeSession == nil else { presentWorkout(); return }
        activeSession = try? WorkoutSession.startEmpty(profileId: todaysProfileId(), in: context)
        prepareRestTimer()
    }

    /// With a workout already running, shows it instead.
    func startWorkout(routine: Routine) {
        guard activeSession == nil else { presentWorkout(); return }
        activeSession = try? WorkoutSession.start(routine: routine, defaultRestS: defaultRestS,
                                                  profileId: todaysProfileId(), in: context)
        prepareRestTimer()
    }

    /// A bundled routine (Train → Mobility, Today's mobility suggestion): a live workout from its doc. Refused while
    /// another workout is in progress.
    func startWorkout(template: TemplateDoc, name: String) throws {
        guard activeSession == nil else { throw TodayActionError.workoutInProgress }
        activeSession = try WorkoutSession.start(template: template, name: name, defaultRestS: defaultRestS,
                                                 profileId: todaysProfileId(), in: context)
        prepareRestTimer()
    }

    /// Finishes the live workout and starts a sync. The live screen stays up to show the
    /// returned summary until `closeFinishedWorkout()`.
    func finishActiveWorkout() -> WorkoutSummary? {
        guard let session = activeSession else { return nil }
        Breadcrumbs.add(.workout, "Workout finished")
        restTimer.skip()
        holdTimer.discard()
        achievements.end()
        let summary = try? session.finish()
        finishWorkoutActivity(session, summary: summary)
        if summary != nil, let planId = session.workout.plannedWorkoutId {
            PlanStatusReconciler.markDone(planId: planId, in: context)
            try? context.save()
        }
        // If a sync is already running, its outbox predates the finish: queue a follow-up run. Under a background-task
        // assertion: the phone often goes back in the pocket right after Finish.
        pushInBackground(reason: "workout-finish", reschedulesAfterPull: false)
        return summary
    }

    func closeFinishedWorkout() {
        activeSession = nil
    }

    func discardActiveWorkout() {
        Breadcrumbs.add(.workout, "Workout discarded")
        restTimer.skip()
        holdTimer.discard()
        achievements.end()
        workoutActivity.endAll()
        let planId = activeSession?.workout.plannedWorkoutId
        try? activeSession?.discard()
        activeSession = nil
        // The discarded workout leaves no history, so its plan is planned again.
        if let planId, PlanStatusReconciler.release(planId: planId, in: context) {
            try? context.save()
            requestSync()
        }
    }

    /// A live workout just started: the rest timer's name, the explanation screen if permission is undecided (spec
    /// §5.3), the workout Live Activity, and hiding the GTG day activity.
    func prepareRestTimer() {
        restTimer.workoutName = activeSession?.workout.name ?? "Workout"
        guard let session = activeSession else { return }
        Breadcrumbs.add(.workout, "Workout started: \(session.workout.name)")
        attach(session)
        SoundEffects.shared.preload()   // the first logged set gets its sound without a load
        if !isUITesting { Task { await permissions.requestIfUndetermined(reason: .workout) } }
        gtgDayActivity.endAll()
    }

    /// Today's equipment profile: the synced pick (`user_settings.today_profile`) when it is for today's local date
    /// and the profile is live, else the profile whose default weekdays include today (ISO 1 = Monday). Same rule
    /// as the engine's `equipment_profile_today`.
    func todaysProfileId(now: Date = .now) -> UUID? {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = timeZone
        let weekday = cal.component(.weekday, from: now)          // 1 = Sunday
        let iso = weekday == 1 ? 7 : weekday - 1
        let profiles = (try? context.fetch(FetchDescriptor<EquipmentProfile>(
            predicate: #Predicate { $0.deletedAt == nil }, sortBy: [SortDescriptor(\.sort)]))) ?? []
        let today = DayKey.string(now, timeZone: timeZone)
        if let picked = settingsSnapshot.pickedProfileId(on: today), profiles.contains(where: { $0.id == picked }) {
            return picked
        }
        return profiles.first { $0.defaultWeekdays.contains(iso) }?.id
    }

    /// Saves the Today pick for today's local date (nil clears it) and syncs it.
    func pickTodaysProfile(_ id: UUID?, now: Date = .now) {
        guard let userId = auth.userId else { return }
        let date = DayKey.string(now, timeZone: timeZone)
        try? SettingsStore(context: context, userId: userId).setTodayProfile(id, date: date)
        requestSync()
    }

    // MARK: - Account

    /// Pushes what it can, then signs out and clears local user data and the sync cursor.
    func signOut() async {
        if let syncEngine {
            await PhotoUploader(api: PhotoAPI(transport: api)).uploadPending(in: context)
            _ = try? await syncEngine.sync()
        }
        await clearAccountFromDevice()
    }

    /// Settings › Account › Delete account, once the server has deleted the account: sign-out's wipe without its last
    /// sync (unsynced changes are discarded; the account is gone), plus the account's UserDefaults state and exported
    /// files (the pending-deletion mark among them). Returns to the sign-in screen, where signing in again (even with
    /// the same Apple ID) starts a new, empty account on a wiped iPhone.
    func finishAccountDeletion() async {
        cancelNetworkWork()
        await clearAccountFromDevice()
        AccountDefaults.forgetAccount(in: defaults)
        AccountDefaults.removeExportedFiles()
        auth.clearError()   // a sync cut off by the deletion must not say "Session expired"
        isDeletingAccount = false
        isConfirmingAccountDeletion = false
    }

    /// Everything of the signed-in account on this iPhone: rows, photos, sync cursor, Health import state, the live
    /// workout, notifications, Live Activities, cached server state and the Keychain tokens.
    private func clearAccountFromDevice() async {
        // No reschedule may add this account's notifications back between their removal and the wipe.
        notifications.holdsReschedules = true
        defer { notifications.holdsReschedules = false }
        await resetAccountState()
        try? LocalStore.wipeUserData(context)
        try? PhotoStore.shared.removeAll()
        defaults.removeObject(forKey: SyncEngine.cursorKey)
        defaults.removeObject(forKey: Self.lastSyncedAtKey)
        lastSyncedAt = nil
        HealthDefaults.forgetImportState(in: defaults)
        auth.signOut()
        reloadSettings()
        invalidateGTGScheduleInput()
    }

    /// Makes the local store belong to `userId` (`LocalStore.claim`: wipes rows, cursor, Health anchors and photos
    /// when another account owned it). On a wipe, the previous account's state outside the store goes too.
    /// Returns true when it wiped.
    @discardableResult
    func claimStore(for userId: UUID) async -> Bool {
        guard (try? LocalStore.claim(for: userId.wireString, defaults: defaults, context)) == true else { return false }
        reloadSettings()   // the wipe's batch delete names no rows in its save notification
        invalidateGTGScheduleInput()   // nor would the GTG cache notice it: the previous account's programs would show
        await resetAccountState()
        return true
    }

    /// Account state that lives outside the SwiftData rows: the live workout and rest timer, pending and delivered
    /// GTG prompts (their text names the previous account's exercises), and the cached server responses.
    /// Shared by sign-out and account switch so the two can never drift apart.
    private func resetAccountState() async {
        restTimer.skip()
        holdTimer.discard()
        activeSession = nil
        achievements.end()
        workoutActivity.endAll()
        gtgDayActivity.endAll()
        activityPrevious = [:]
        await notifications.removeAll()
        trainingState.clear()
        skillProgress.clear()
        PhotoDecoding.thumbnails.removeAll()   // decoded progress photos of the previous account
    }
}

/// The first of "the sync finished" and "the timeout passed" resumes the waiter; the other is a no-op.
@MainActor
private final class SyncRace {
    private var done = false
    private var waiter: CheckedContinuation<Void, Never>?

    func finish() {
        done = true
        waiter?.resume()
        waiter = nil
    }

    func wait() async {
        if done { return }
        await withCheckedContinuation { waiter = $0 }
    }
}
