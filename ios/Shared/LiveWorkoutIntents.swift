import AppIntents
import Foundation

/// What the Live Activity buttons ask the app to do (notifications spec §8.2, §9.6). `AppModel` implements it and
/// registers itself at launch. The intents run in the app's process (iOS launches the app in the background when
/// needed), so no App Group store is involved; in the widget extension no handler is registered and they do nothing.
@MainActor
protocol LiveWorkoutCommandHandling: AnyObject {
    func completeSet(workoutId: String, setId: String) async
    /// While resting: skip the rest. Otherwise skip the set (`setId`).
    func skip(workoutId: String, setId: String?) async
    /// The rest's tick: ends the rest; when the rest the activity showed (ending `restEndsAt`) is already over, logs
    /// `nextSetId` instead, as the Go tick would (iOS shows Go late, so the rest's tick is the one tapped).
    func endRest(workoutId: String, nextSetId: String?, restEndsAt: Date?) async
    func adjustRest(workoutId: String, seconds: Int) async
    func toggleRestPause(workoutId: String) async
    /// Stops the hold if it is still on `setId` in the phase tapped (`switching`), logging the time so far.
    func stopHold(workoutId: String, setId: String, switching: Bool) async
    func logGTGSet(programId: String) async
}

@MainActor
enum LiveWorkoutCommandRouter {
    static var handler: (any LiveWorkoutCommandHandling)?
}

struct CompleteSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Done set"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutId: String
    @Parameter(title: "Set") var setId: String

    init() {}

    init(workoutId: String, setId: String) {
        self.workoutId = workoutId
        self.setId = setId
    }

    func perform() async throws -> some IntentResult {
        await Self.run(workoutId: workoutId, setId: setId)
        return .result()
    }

    @MainActor private static func run(workoutId: String, setId: String) async {
        await LiveWorkoutCommandRouter.handler?.completeSet(workoutId: workoutId, setId: setId)
    }
}

struct SkipIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutId: String
    @Parameter(title: "Set") var setId: String?

    init() {}

    init(workoutId: String, setId: String?) {
        self.workoutId = workoutId
        self.setId = setId
    }

    func perform() async throws -> some IntentResult {
        await Self.run(workoutId: workoutId, setId: setId)
        return .result()
    }

    @MainActor private static func run(workoutId: String, setId: String?) async {
        await LiveWorkoutCommandRouter.handler?.skip(workoutId: workoutId, setId: setId)
    }
}

/// The tick while resting. Carries the set shown as next and the shown rest's end, so a tap on a rest that has run
/// out (still drawn at 0:00 until iOS marks the activity stale) logs that set. A rest-only `SkipIntent` from an
/// activity drawn by an earlier build still just ends the rest.
struct EndRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End rest"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutId: String
    @Parameter(title: "Next set") var nextSetId: String?
    @Parameter(title: "Rest ends") var restEndsAt: Date?

    init() {}

    init(workoutId: String, nextSetId: String?, restEndsAt: Date?) {
        self.workoutId = workoutId
        self.nextSetId = nextSetId
        self.restEndsAt = restEndsAt
    }

    func perform() async throws -> some IntentResult {
        await Self.run(workoutId: workoutId, nextSetId: nextSetId, restEndsAt: restEndsAt)
        return .result()
    }

    @MainActor private static func run(workoutId: String, nextSetId: String?, restEndsAt: Date?) async {
        await LiveWorkoutCommandRouter.handler?.endRest(workoutId: workoutId, nextSetId: nextSetId, restEndsAt: restEndsAt)
    }
}

struct AdjustRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Adjust rest"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutId: String
    @Parameter(title: "Seconds") var seconds: Int

    init() {}

    init(workoutId: String, seconds: Int) {
        self.workoutId = workoutId
        self.seconds = seconds
    }

    func perform() async throws -> some IntentResult {
        await Self.run(workoutId: workoutId, seconds: seconds)
        return .result()
    }

    @MainActor private static func run(workoutId: String, seconds: Int) async {
        await LiveWorkoutCommandRouter.handler?.adjustRest(workoutId: workoutId, seconds: seconds)
    }
}

struct ToggleRestPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume rest"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutId: String

    init() {}

    init(workoutId: String) {
        self.workoutId = workoutId
    }

    func perform() async throws -> some IntentResult {
        await Self.run(workoutId: workoutId)
        return .result()
    }

    @MainActor private static func run(workoutId: String) async {
        await LiveWorkoutCommandRouter.handler?.toggleRestPause(workoutId: workoutId)
    }
}

struct StopHoldIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop hold"
    static let isDiscoverable = false

    @Parameter(title: "Workout") var workoutId: String
    @Parameter(title: "Set") var setId: String
    /// Tapped while switching sides or counting down (the activity may be behind: the side may have started since).
    @Parameter(title: "Switching", default: false) var switching: Bool

    init() {}

    init(workoutId: String, setId: String, switching: Bool) {
        self.workoutId = workoutId
        self.setId = setId
        self.switching = switching
    }

    func perform() async throws -> some IntentResult {
        await Self.run(workoutId: workoutId, setId: setId, switching: switching)
        return .result()
    }

    @MainActor private static func run(workoutId: String, setId: String, switching: Bool) async {
        await LiveWorkoutCommandRouter.handler?.stopHold(workoutId: workoutId, setId: setId, switching: switching)
    }
}

/// "+5 Pull-ups" on the GTG day Live Activity: logs one set at the program's reps (no `prompt_at`).
struct LogGTGSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log GTG set"
    static let isDiscoverable = false

    @Parameter(title: "Program") var programId: String

    init() {}

    init(programId: String) {
        self.programId = programId
    }

    func perform() async throws -> some IntentResult {
        await Self.run(programId: programId)
        return .result()
    }

    @MainActor private static func run(programId: String) async {
        await LiveWorkoutCommandRouter.handler?.logGTGSet(programId: programId)
    }
}
