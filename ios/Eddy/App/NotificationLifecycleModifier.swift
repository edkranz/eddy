import SwiftData
import Combine
import SwiftUI
import UIKit

/// Keeps every notification and Live Activity in step with the data and the app lifecycle (notifications spec §7.3;
/// formerly M8's GTGLifecycleModifier). Triggers: sign-in and launch, app activation, program changes (editor saves and
/// rows pulled by sync, e.g. created by Claude over MCP), today's GTG sets, plans from today to +3 days, the settings
/// row (notifications, time zone), system time-zone and significant time changes, and a workout starting or finishing
/// (start: GTG suppressed until local midnight and the GTG day activity hidden; finish: restore).
struct NotificationLifecycleModifier: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<GTGProgram> { $0.deletedAt == nil }) private var programs: [GTGProgram]
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil && $0.deletedAt == nil }) private var openWorkouts: [Workout]
    @Query private var recentSets: [GTGSet]
    /// Plans from the day before yesterday on (`planSignature` reads from yesterday in the settings time zone).
    @Query private var plans: [PlannedWorkout]
    @Query private var settings: [UserSettings]
    /// The max-test intervals: the Saturday reminder follows which lifts are opted in (#16 - Max test reminders).
    @Query(filter: #Predicate<ExerciseSettings> { $0.deletedAt == nil && $0.maxTestIntervalDays != nil })
    private var maxTestSettings: [ExerciseSettings]
    /// The recent completed max tests (`LiftMaxTests.watchedSets`): a narrow fetch, as every save refetches it.
    @Query private var maxTestSets: [WorkoutSet]
    @Query(filter: #Predicate<WorkoutExercise> { $0.excludeFromTrends == true && $0.deletedAt == nil })
    private var excludedExercises: [WorkoutExercise]
    /// `settingsSignature` of the last settings rows seen, so a body re-run decodes and re-encodes nothing.
    @State private var settingsMemo = SettingsSignatureMemo()

    init() {
        _maxTestSets = Query(filter: LiftMaxTests.watchedSets(now: .now))
        let since = Date.now.addingTimeInterval(-36 * 3600)
        _recentSets = Query(filter: #Predicate<GTGSet> { $0.at >= since })
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let firstPlanDate = DayKey.string(calendar.date(byAdding: .day, value: -2, to: today) ?? today,
                                                         timeZone: calendar.timeZone)
        _plans = Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil && $0.date >= firstPlanDate })
    }

    /// Changes with anything a plan's reminder, plan-ready or GTG hold depends on.
    private var planSignature: [String] {
        Self.planSignature(of: plans, today: DayKey.string(.now, timeZone: app.timeZone))
    }

    static func planSignature(of plans: [PlannedWorkout], today: String) -> [String] {
        // Reminders look 3 days ahead; GTG holds from yesterday to as far as the longest prompt horizon reaches; the
        // weekend max-test reminder reads plans to the coming Sunday (#16 - Max test reminders).
        let first = TodayPlanner.addDays(today, -1)
        let holdDays = GTGHoldPlanner.Settings(horizonHours: NotificationPrefs.Range.horizonH.upperBound).lookaheadDays
        let last = TodayPlanner.addDays(today, max(WorkoutReminderScheduler.lookaheadDays, holdDays,
                                                   NotificationScheduler.weekendLookaheadDays))
        return plans.filter { $0.date >= first && $0.date <= last }.map {
            "\($0.id.wireString)|\($0.date)|\($0.status)|\($0.startTime ?? "-")|\($0.remindBeforeMin ?? -1)|\($0.updatedAt.timeIntervalSince1970)"
        }
    }

    private var settingsSignature: [String] { settingsMemo.signature(settings) }

    /// Changes with the max-test sets and the exercises left out of trends: the weekend reminder's lifts follow them. A
    /// set edited in a finished workout or pulled by sync moves its `updatedAt` or `completedAt`.
    static func maxTestSignature(sets: [WorkoutSet], excluded: [WorkoutExercise]) -> [String] {
        sets.map { "\($0.id.wireString)|\($0.workoutExerciseId.wireString)|\($0.setType.rawValue)|\($0.completedAt?.timeIntervalSince1970 ?? 0)|\($0.updatedAt.timeIntervalSince1970)" }
            + excluded.map { "x|\($0.id.wireString)" }
    }

    /// The time zone and the whole prefs object, keys sorted (so a re-encoded but equal object compares equal). Not
    /// `Data.hashValue`: Foundation hashes only a `Data`'s length and first 80 bytes, and the prefs run to ~600.
    static func settingsSignature(_ settings: [UserSettings]) -> [String] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return settings.map {
            let canonical = (try? JSONDecoder().decode(JSONValue.self, from: $0.notifications)).flatMap { try? encoder.encode($0) }
                ?? $0.notifications
            return "\($0.timezone)|" + String(decoding: canonical, as: UTF8.self)
        }
    }

    /// Recomputes `settingsSignature` only when a row's time zone or raw prefs bytes changed (comparing ~600 bytes,
    /// not decoding and re-encoding the JSON on every body run). Any content change still changes the signature.
    @MainActor
    final class SettingsSignatureMemo {
        private var input: [String] = []
        private var raw: [Data] = []
        private var output: [String] = []

        func signature(_ settings: [UserSettings]) -> [String] {
            let input = settings.map(\.timezone)
            let raw = settings.map(\.notifications)
            if input != self.input || raw != self.raw {
                self.input = input
                self.raw = raw
                output = NotificationLifecycleModifier.settingsSignature(settings)
            }
            return output
        }
    }

    func body(content: Content) -> some View {
        content
            .task(id: app.auth.userId) {
                guard !app.isUITesting, app.auth.userId != nil else { return }
                await app.permissions.refresh()
                // Refreshes (and may start) the GTG day activity when done (`onRescheduled`).
                await app.notifications.rescheduleAll(reason: "sign-in", requestPermissionIfNeeded: true, startsGTGActivity: true)
            }
            .task {
                guard !app.isUITesting else { return }
                await app.permissions.observeLiveActivityEnablement()
            }
            .onChange(of: scenePhase) { _, phase in
                guard !app.isUITesting, phase == .active, app.auth.userId != nil else { return }
                Task {
                    await app.permissions.refresh()
                    app.workoutActivity.reconcile(liveWorkoutId: app.activeSession?.workout.id.wireString)
                    app.refreshWorkoutActivity()
                    // Like the workout activity: adopt today's GTG activity again, end yesterday's. The reschedule then
                    // refreshes it (`onRescheduled`). A recompute in the last minute stands: at launch the sign-in
                    // trigger has just run one, and a system sheet, Control Center or the permission prompt make the
                    // app inactive and active again (data changes reschedule on their own; only time passing is left).
                    app.gtgDayActivity.reconcile(today: DayKey.string(.now, timeZone: app.timeZone))
                    await app.notifications.rescheduleAll(reason: "activation", requestPermissionIfNeeded: true,
                                                          startsGTGActivity: true,
                                                          skipIfRanWithin: NotificationCoordinator.activationWindow)
                }
            }
            .onChange(of: programs.map(\.scheduleSignature)) {
                reschedule("programs")
            }
            // Any set logged, edited, deleted or pulled by sync moves the adaptive schedule (§9.8): reschedule the
            // prompts, clear stale ones and refresh the GTG day activity.
            .onChange(of: recentSets.map { "\($0.id.wireString)|\($0.deletedAt != nil)|\($0.at.timeIntervalSince1970)|\($0.status)" }) {
                reschedule("gtg sets")
            }
            .onChange(of: planSignature) {
                reschedule("plans")
            }
            .onChange(of: maxTestSettings.map { "\($0.exerciseId)|\($0.maxTestIntervalDays ?? 0)" }) {
                reschedule("max tests")
            }
            .onChange(of: Self.maxTestSignature(sets: maxTestSets, excluded: excludedExercises)) {
                reschedule("max test sets")
            }
            .onChange(of: settingsSignature) {
                reschedule("settings")
            }
            // Foundation may post these off the main thread; the handler is main-actor code.
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)) { _ in
                reschedule("time zone")
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)
                .receive(on: DispatchQueue.main)) { _ in
                reschedule("time change")
            }
            .onChange(of: openWorkouts.map(\.id)) { oldIDs, newIDs in
                // Finish → apply is_max_test sets to GTG programs (the user confirms the reps on Today or the
                // GTG screen), then restore prompts; start → suppress them for the rest of the local day.
                var maxChanged = false
                for finished in Set(oldIDs).subtracting(newIDs) {
                    if let updates = try? GTGMaxTests.applyWorkoutMaxTests(workoutId: finished, in: context),
                       !updates.isEmpty {
                        maxChanged = true
                    }
                }
                guard !app.isUITesting else { return }
                Task {
                    // Refreshes the GTG day activity when done; a finished workout may start it again.
                    await app.notifications.rescheduleAll(reason: "workout", startsGTGActivity: scenePhase == .active)
                    if maxChanged { app.requestSync() }
                }
            }
    }

    private func reschedule(_ reason: String) {
        guard !app.isUITesting, app.auth.userId != nil else { return }
        Task {
            // `onRescheduled` refreshes the GTG day activity; concurrent triggers (a log's set and its sync) coalesce.
            await app.notifications.rescheduleAll(reason: reason, requestPermissionIfNeeded: scenePhase == .active)
        }
    }
}
