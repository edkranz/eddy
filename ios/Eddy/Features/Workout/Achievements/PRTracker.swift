import Foundation
import SwiftData
import UIKit
import UserNotifications

/// What the tracker asks of the app: settings, foreground state and the feedback when a toast appears.
@MainActor
struct PRTrackerEnvironment {
    /// Settings › Notifications › Live workout › "Personal records".
    var isEnabled: () -> Bool = { true }
    /// The app is in the foreground (a toast), or not (a lock-screen tick: a notification).
    var isAppActive: () -> Bool = { true }
    /// A notification may be sent: the master switch, "Deliver on this iPhone" and iOS permission.
    var canNotify: () -> Bool = { false }
    /// Eddy's sounds are on, so the notification uses `pr_hit` rather than the system sound.
    var eddySound: () -> Bool = { false }
    var formatter: () -> UnitFormatter = { UnitFormatter(system: .metric) }
    /// Sound, haptic and VoiceOver announcement for a toast that just appeared.
    var celebrate: (PRToast) -> Void = { _ in }
}

/// Live PR detection for the workout on screen (`WorkoutSession.onSetCompletionChanged`). Each exercise's earlier
/// workouts are read once per workout, on a background context, into a `PRBaseline`; a tick then compares one set
/// with that baseline and the exercise's other ticked sets (`LivePRDetector`). A record shows a toast (`toast`, drawn
/// by `PRToastOverlay`), or a notification when the set was ticked from the lock screen. Unticking retracts it quietly;
/// a record already celebrated in this workout is not celebrated again.
@MainActor
@Observable
final class PRTracker {
    /// Toast ids, increasing.
    @ObservationIgnored private var sequence = 0
    /// The toast on screen; nil when none (no timer runs then).
    private(set) var toast: PRToast?
    /// Toasts waiting for the one on screen to go.
    @ObservationIgnored private var queued: [PRToast] = []
    @ObservationIgnored private var workoutId: UUID?
    @ObservationIgnored private var baselines: [String: Task<PRBaseline?, Never>] = [:]
    /// The best value celebrated per record (`celebrationKey`) in this workout.
    @ObservationIgnored private var celebrated: [String: Double] = [:]
    @ObservationIgnored private var inFlight: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private let loadBaseline: @MainActor (_ exerciseId: String, _ workoutId: UUID) async -> PRBaseline?
    @ObservationIgnored private let center: any NotificationCenterClient
    @ObservationIgnored var environment = PRTrackerEnvironment()
    /// History loads started (tests check one per exercise per workout).
    @ObservationIgnored private(set) var loadCount = 0

    init(center: any NotificationCenterClient,
         loadBaseline: @escaping @MainActor (_ exerciseId: String, _ workoutId: UUID) async -> PRBaseline?) {
        self.center = center
        self.loadBaseline = loadBaseline
    }

    /// Reads from `container` on a background context.
    convenience init(container: ModelContainer, center: any NotificationCenterClient) {
        self.init(center: center) { exerciseId, workoutId in
            await PRTracker.baseline(exerciseId: exerciseId, excludingWorkoutId: workoutId, container: container)
        }
    }

    // MARK: Workout

    /// A live workout started or resumed: a different workout starts afresh. Starts loading every exercise's history.
    func begin(_ session: WorkoutSession) {
        if workoutId != session.workout.id {
            reset()
            workoutId = session.workout.id
        }
        prepare(session.exercises.map(\.exerciseId))
    }

    /// The workout finished, was discarded or the account changed.
    func end() {
        reset()
        workoutId = nil
    }

    /// Loads the history of exercises not loaded yet (an exercise added mid-workout is loaded on its first tick).
    func prepare(_ exerciseIds: [String]) {
        guard let workoutId else { return }
        for id in exerciseIds where baselines[id] == nil {
            loadCount += 1
            let load = loadBaseline
            baselines[id] = Task { await load(id, workoutId) }
        }
    }

    private func reset() {
        for task in inFlight.values { task.cancel() }
        inFlight = [:]
        baselines = [:]
        celebrated = [:]
        queued = []
        toast = nil
    }

    // MARK: Ticks

    /// A set was ticked or unticked (in the app or from the Live Activity).
    func setCompletionChanged(_ set: WorkoutSet, in session: WorkoutSession) {
        guard session.workout.id == workoutId else { return }
        guard set.isCompleted else {
            retract(set.id)
            return
        }
        guard set.setType != .warmup, environment.isEnabled(),
              let wex = session.exercises.first(where: { $0.id == set.workoutExerciseId }) else { return }
        let exerciseId = wex.exerciseId
        prepare([exerciseId])
        guard let pending = baselines[exerciseId] else { return }
        sequence += 1
        let key = sequence
        let setId = set.id
        let wexId = wex.id
        inFlight[key] = Task { [weak self, weak session] in
            let baseline = await pending.value
            guard let self else { return }
            defer { self.inFlight[key] = nil }
            guard !Task.isCancelled, let baseline, let session else { return }
            await self.evaluate(setId, wexId: wexId, exerciseId: exerciseId, baseline: baseline, in: session)
        }
    }

    /// Waits for the ticks being evaluated (a Live Activity intent returns only after its notification is added).
    func settle() async {
        for task in Array(inFlight.values) { await task.value }
    }

    private func evaluate(_ setId: UUID, wexId: UUID, exerciseId: String, baseline: PRBaseline,
                          in session: WorkoutSession) async {
        // The set may have been unticked or removed, or the workout finished, while the history loaded: it is looked
        // up again rather than read from a row that may be gone.
        guard session.workout.id == workoutId, session.workout.endedAt == nil else { return }
        let wexes = session.exercises.filter { $0.exerciseId == exerciseId }
        guard let wex = wexes.first(where: { $0.id == wexId }),
              let set = session.sets(for: wex).first(where: { $0.id == setId }), set.isCompleted else { return }
        let others = wexes.flatMap { session.sets(for: $0) }.filter { $0.isCompleted && $0.id != setId }
        var found = LivePRDetector.evaluate(Self.input(set, in: session), others: others.map { Self.input($0, in: session) },
                                            baseline: baseline)
        // A load never lifted before is always also the most reps at that load: the weight record says it (and an
        // untick, re-tick at a lighter new load would otherwise celebrate it alone).
        if found.contains(where: { $0.kind == .heaviestWeight }) { found.removeAll { $0.kind == .mostRepsAtWeight } }
        let fresh = found.filter { a in
            let key = Self.celebrationKey(a, exerciseId: exerciseId)
            guard let done = celebrated[key] else { return true }
            return !a.kind.isSessionTotal && a.value > done
        }
        guard !fresh.isEmpty else { return }
        for a in fresh { celebrated[Self.celebrationKey(a, exerciseId: exerciseId)] = a.value }

        let exercise = session.exercise(for: wex)
        let tracking = exercise?.tracking ?? .weightReps
        let formatter = environment.formatter()
        guard let lines = AchievementFormatter.lines(fresh, trackingType: tracking.rawValue, formatter: formatter) else { return }
        sequence += 1
        let toast = PRToast(id: sequence, setId: set.id, exerciseName: exercise?.name ?? exerciseId,
                            setText: PreviousPerformance.describe(SetSnapshot(set), tracking: tracking, formatter: formatter,
                                                                  showRIR: false),
                            headline: lines.headline, details: lines.details)
        if environment.isAppActive() {
            present(toast)
        } else if environment.canNotify() {
            await center.add(Self.request(for: toast, eddySound: environment.eddySound()))
        }
    }

    /// A set's values as History reads them, dated by the workout's start (as History dates every set).
    static func input(_ set: WorkoutSet, in session: WorkoutSession) -> ProgressSetInput {
        ProgressSetInput(setId: set.id.uuidString, workoutId: session.workout.id.uuidString,
                         startedAt: session.workout.startedAt, type: set.type, weightKg: set.weightKg, addedKg: set.addedKg,
                         assistKg: set.assistKg, reps: set.reps, holdS: set.holdS, rir: set.rir)
    }

    /// One record per kind per exercise; rep records per load; workout totals once per workout.
    static func celebrationKey(_ a: Achievement, exerciseId: String) -> String {
        let load = a.kind == .mostRepsAtWeight ? "|\(PRMeasure.roundKey(a.weightKey ?? 0))" : ""
        return "\(exerciseId)|\(a.kind.rawValue)\(load)"
    }

    /// Untick: its toast goes (or never shows) and its notification is withdrawn. Nothing is announced.
    private func retract(_ setId: UUID) {
        queued.removeAll { $0.setId == setId }
        if toast?.setId == setId { showNext() }
        let id = NotificationIdentifiers.personalRecord + setId.wireString
        center.removeDelivered([id])
        center.removePending([id])
    }

    // MARK: Toasts

    private func present(_ toast: PRToast) {
        if self.toast == nil {
            show(toast)
        } else {
            queued.append(toast)
        }
    }

    private func show(_ toast: PRToast) {
        self.toast = toast
        environment.celebrate(toast)
    }

    private func showNext() {
        toast = nil
        if !queued.isEmpty { show(queued.removeFirst()) }
    }

    /// The toast's time is up, or it was tapped.
    func dismiss(_ id: Int) {
        guard toast?.id == id else { return }
        showNext()
    }

    // MARK: Notification

    static func request(for toast: PRToast, eddySound: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = toast.notificationTitle
        content.body = toast.notificationBody
        content.threadIdentifier = "pr"
        content.sound = eddySound ? EddySound.prHit.notificationSound : .default
        content.interruptionLevel = .active
        return UNNotificationRequest(identifier: NotificationIdentifiers.personalRecord + toast.setId.wireString,
                                     content: content, trigger: nil)
    }

    // MARK: History

    /// The exercise's earlier workouts (every finished one but `excludingWorkoutId`) as a baseline, read on a
    /// background context so the main thread only compares.
    nonisolated static func baseline(exerciseId: String, excludingWorkoutId: UUID,
                                     container: ModelContainer) async -> PRBaseline? {
        let excluded = excludingWorkoutId.uuidString
        return await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            guard let exercise = try? context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.id == exerciseId })).first
            else { return nil }
            let history = ((try? HistoryStore.progressSets(exerciseId: exerciseId, in: context)) ?? [])
                .filter { $0.workoutId != excluded }
            return PRBaseline(trackingType: exercise.trackingType, bwFactor: exercise.bwFactor,
                              bodyweights: (try? HistoryStore.bodyweights(in: context)) ?? [], history: history)
        }.value
    }
}
