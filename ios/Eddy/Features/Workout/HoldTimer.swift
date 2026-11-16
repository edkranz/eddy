import Foundation

/// One timed side of a hold: the set it fills in and how long to hold (nil counts up until Stop).
struct HoldSegment: Equatable, Codable, Sendable {
    let setId: UUID
    let side: SetSide?
    let targetSeconds: TimeInterval?

    /// A target of 0 s or less counts up: it would end the hold at once and log nothing.
    init(setId: UUID, side: SetSide?, targetSeconds: TimeInterval?) {
        self.setId = setId
        self.side = side
        self.targetSeconds = targetSeconds.flatMap { $0 > 0 ? $0 : nil }
    }
}

/// A notification the hold schedules for while the app is in the background: the end of a side ("Switch sides") or
/// of the hold. The end of the countdown has none: the side's clock starts by itself.
struct HoldAlert: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case switchSides(SetSide?)
        case done
    }

    let at: Date
    let kind: Kind
}

/// Pure hold-timer state for timed sets (holds and durations). Time is passed in so tests are deterministic; like the
/// rest timer everything is kept as dates, so a hold that ran on while the app was in the background is caught up in
/// one `advance`. A Start counts down to get ready (Settings › Hold countdown), then holds. A single-side set holds its
/// side, switches sides for `switchSeconds`, then holds the other side.
struct HoldTimerState: Equatable, Codable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Getting ready: the first side starts at `endsAt`, `seconds` after the Start.
        case countdown(to: HoldSegment, endsAt: Date, seconds: TimeInterval)
        /// `endsAt` is nil when the hold has no target and counts up.
        case holding(HoldSegment, startedAt: Date, endsAt: Date?)
        case switching(to: HoldSegment, endsAt: Date)
    }

    enum Event: Equatable, Sendable {
        /// A side is over: `seconds` go into its set, which is then ticked. `atZero`: it ran to its target (the sound and
        /// haptic); otherwise it was stopped early.
        case recorded(setId: UUID, seconds: Int, atZero: Bool, at: Date)
        /// The hold is over and logged a set: the normal rest follows it.
        case finished(setId: UUID, at: Date)
    }

    /// The pause between the sides of a single-side hold.
    static let switchSeconds: TimeInterval = 5
    static let idle = HoldTimerState()

    private(set) var segments: [HoldSegment] = []
    private(set) var index = 0
    /// The current side's start; nil while counting down or switching.
    private(set) var startedAt: Date?
    private(set) var switchEndsAt: Date?
    /// The countdown before the first side: its end and length. Nil without one, and in a hold saved before there was
    /// one (an absent key decodes as nil).
    private(set) var countdownEndsAt: Date?
    private(set) var countdownSeconds: TimeInterval?
    /// The last set this hold logged (`.finished` names it).
    private(set) var lastRecorded: UUID?
    /// The rest that follows the hold (seconds; nil: none), for the background "Rest over" alert.
    private(set) var restAfter: TimeInterval?

    /// `countdown`: the seconds to get ready before the first side starts (0: it starts at once).
    mutating func start(_ segments: [HoldSegment], countdown: TimeInterval = 0, restAfter: TimeInterval? = nil, now: Date) {
        self = .idle
        guard !segments.isEmpty else { return }
        self.segments = segments
        self.restAfter = restAfter
        if countdown > 0 {
            countdownEndsAt = now.addingTimeInterval(countdown)
            countdownSeconds = countdown
        } else {
            startedAt = now
        }
    }

    var isActive: Bool { index < segments.count }

    var phase: Phase? {
        guard isActive else { return nil }
        let segment = segments[index]
        if let countdownEndsAt { return .countdown(to: segment, endsAt: countdownEndsAt, seconds: countdownSeconds ?? 0) }
        if let switchEndsAt { return .switching(to: segment, endsAt: switchEndsAt) }
        guard let startedAt else { return nil }
        return .holding(segment, startedAt: startedAt, endsAt: segment.targetSeconds.map { startedAt.addingTimeInterval($0) })
    }

    /// The set the hold is on (or counting down or switching to).
    var currentSetId: UUID? { isActive ? segments[index].setId : nil }

    /// When `advance` next has something to do; nil while idle or counting up.
    var nextBoundary: Date? {
        switch phase {
        case .countdown(_, let endsAt, _): endsAt
        case .holding(_, _, let endsAt): endsAt
        case .switching(_, let endsAt): endsAt
        case nil: nil
        }
    }

    /// Every boundary passed by `now`, in order: sides that reached zero are recorded, the countdown and switches start
    /// the next side.
    mutating func advance(to now: Date) -> [Event] {
        var events: [Event] = []
        while let boundary = nextBoundary, boundary <= now {
            switch phase {
            case .holding(let segment, _, _):
                events += record(segment, seconds: segment.targetSeconds ?? 0, atZero: true, at: boundary)
            case .countdown, .switching:
                begin(at: boundary)
            case nil:
                break
            }
        }
        return events
    }

    /// Stop: the side so far is recorded and the hold moves on (to the other side, or done). While counting down the
    /// hold goes unrecorded; while switching, the other side is dropped.
    mutating func stop(now: Date) -> [Event] {
        switch phase {
        case .holding(let segment, let startedAt, _):
            return record(segment, seconds: max(0, now.timeIntervalSince(startedAt)), atZero: false, at: now)
        case .countdown, .switching:
            return cancel(now: now)
        case nil:
            return []
        }
    }

    /// "Start now" while counting down or switching sides.
    mutating func startNext(now: Date) {
        switch phase {
        case .countdown, .switching: begin(at: now)
        case .holding, nil: break
        }
    }

    /// The longest a count-in may be made (as Settings › Hold countdown).
    static let maxCountdownSeconds: TimeInterval = 30
    /// How much one tap of −/+ moves the count-in.
    static let countdownStep: TimeInterval = 5

    /// Lengthens (or, negative, shortens) the running count-in by `seconds`, up to `maxCountdownSeconds` in all. A count-in
    /// shortened to nothing starts the hold. Does nothing outside the count-in.
    mutating func adjustCountdown(by seconds: TimeInterval, now: Date) {
        guard case .countdown(_, let endsAt, let total) = phase else { return }
        let delta = seconds > 0 ? min(seconds, max(0, Self.maxCountdownSeconds - total)) : seconds
        let newEnd = endsAt.addingTimeInterval(delta)
        if newEnd <= now {
            begin(at: now)
        } else {
            countdownEndsAt = newEnd
            countdownSeconds = max(0, total + delta)
        }
    }

    /// Drops what is left without recording it. A side already logged still gets its rest.
    mutating func cancel(now: Date) -> [Event] {
        let last = lastRecorded
        self = .idle
        return last.map { [.finished(setId: $0, at: now)] } ?? []
    }

    /// The background notifications for the rest of the hold, assuming it runs on untouched: each side's end with
    /// "Switch sides", then the last side's end. Nothing past a side that counts up.
    var plannedAlerts: [HoldAlert] {
        guard isActive else { return [] }
        var alerts: [HoldAlert] = []
        var end: Date
        switch phase {
        case .holding(_, _, let endsAt?): end = endsAt
        case .countdown(let segment, let endsAt, _), .switching(let segment, let endsAt):
            guard let target = segment.targetSeconds else { return [] }
            end = endsAt.addingTimeInterval(target)
        default: return []
        }
        for i in index..<segments.count {
            if i + 1 < segments.count {
                alerts.append(HoldAlert(at: end, kind: .switchSides(segments[i + 1].side)))
                guard let next = segments[i + 1].targetSeconds else { return alerts }
                end = end.addingTimeInterval(Self.switchSeconds + next)
            } else {
                alerts.append(HoldAlert(at: end, kind: .done))
            }
        }
        return alerts
    }

    /// When the rest after the hold ends, if the hold runs on untouched to its last side's end: the app may be asleep
    /// then, so the "Rest over" alert is scheduled ahead. Nil without a rest or while a side counts up.
    var plannedRestEnd: Date? {
        guard let restAfter, restAfter > 0, let last = plannedAlerts.last, last.kind == .done else { return nil }
        return last.at.addingTimeInterval(restAfter)
    }

    /// The current side starts.
    private mutating func begin(at date: Date) {
        countdownEndsAt = nil
        countdownSeconds = nil
        switchEndsAt = nil
        startedAt = date
    }

    private mutating func record(_ segment: HoldSegment, seconds: TimeInterval, atZero: Bool, at: Date) -> [Event] {
        var events: [Event] = [.recorded(setId: segment.setId, seconds: Int(seconds.rounded()), atZero: atZero, at: at)]
        lastRecorded = segment.setId
        index += 1
        startedAt = nil
        if isActive {
            switchEndsAt = at.addingTimeInterval(Self.switchSeconds)
        } else {
            events.append(.finished(setId: segment.setId, at: at))
            self = .idle
        }
        return events
    }
}

/// What a Start on a timed set covers. Pure.
@MainActor
enum HoldPlan {
    /// Holds and durations get the timer; distance runs do not.
    static func isTimed(_ tracking: TrackingType) -> Bool {
        tracking == .hold || tracking == .holdPerSide || tracking == .duration
    }

    /// The field a timed set's seconds go into.
    static func seconds(of set: WorkoutSet, tracking: TrackingType) -> Double? {
        tracking == .duration ? set.durationS : set.holdS
    }

    private static func seconds(of targets: SetTargets, tracking: TrackingType) -> Double? {
        tracking == .duration ? targets.durationS : targets.holdS
    }

    /// The set's side, then (a left row followed by its unticked right row) the right side. The target is the set's
    /// own seconds, else the plan's, else last time's (`SetAim`); the right side's falls back to the left side's.
    static func segments(for set: WorkoutSet, in sets: [WorkoutSet], tracking: TrackingType,
                         previous: SetSnapshot?) -> [HoldSegment] {
        // 0 s is no target: fall back to last time's, else count up.
        let positive: (Double?) -> Double? = { $0.flatMap { $0 > 0 ? $0 : nil } }
        let target = positive(seconds(of: set, tracking: tracking))
            ?? positive(seconds(of: set.targets, tracking: tracking))
            ?? positive(tracking == .duration ? previous?.durationS : previous?.holdS)
        var segments = [HoldSegment(setId: set.id, side: set.setSide, targetSeconds: target)]
        if set.setSide == .left, let i = sets.firstIndex(where: { $0.id == set.id }), i + 1 < sets.count {
            let next = sets[i + 1]
            if next.setSide == .right, !next.isCompleted {
                segments.append(HoldSegment(setId: next.id, side: .right,
                                            targetSeconds: positive(seconds(of: next, tracking: tracking))
                                                ?? positive(seconds(of: next.targets, tracking: tracking)) ?? target))
            }
        }
        return segments
    }
}
