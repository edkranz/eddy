import Foundation
import Testing
@testable import Eddy

/// Live PR detection: a ticked set against the exercise's earlier workouts and the other sets ticked in this one.
struct LivePRDetectorTests {
    let day1 = Date(timeIntervalSince1970: 1_790_000_000)
    let day8 = Date(timeIntervalSince1970: 1_790_000_000 + 7 * 86_400)
    let today = Date(timeIntervalSince1970: 1_790_000_000 + 14 * 86_400)

    private func set(_ id: String, _ workout: String = "live", _ at: Date? = nil, _ type: String = "normal",
                     kg: Double? = nil, added: Double? = nil, assist: Double? = nil, reps: Int? = nil, hold: Double? = nil,
                     rir: Int? = 2) -> ProgressSetInput {
        ProgressSetInput(setId: id, workoutId: workout, startedAt: at ?? today, type: type, weightKg: kg, addedKg: added,
                         assistKg: assist, reps: reps, holdS: hold, rir: rir)
    }

    private func baseline(_ history: [ProgressSetInput], tracking: String = TrackingTypes.weightReps, bwFactor: Double? = nil,
                          bodyweights: [BodyweightPoint] = []) -> PRBaseline {
        PRBaseline(trackingType: tracking, bwFactor: bwFactor, bodyweights: bodyweights, history: history)
    }

    private func kinds(_ s: ProgressSetInput, others: [ProgressSetInput] = [], _ b: PRBaseline) -> [AchievementKind] {
        LivePRDetector.evaluate(s, others: others, baseline: b).map(\.kind)
    }

    /// Last week: 3 × 100 kg × 5.
    private var benchHistory: PRBaseline {
        baseline((0..<3).map { set("h\($0)", "w1", day1, kg: 100, reps: 5) })
    }

    // MARK: Set records

    @Test func aHeavierSetIsAWeightE1RMRepAndVolumeRecord() {
        let found = LivePRDetector.evaluate(set("c1", kg: 105, reps: 5), others: [], baseline: benchHistory)
        #expect(found.map(\.kind) == [.heaviestWeight, .bestE1RM, .mostRepsAtWeight, .bestVolumeSet])
        #expect(found[0].value == 105)
        #expect(found[0].previous == 100)
    }

    @Test func equallingTheBestIsNotARecord() {
        #expect(kinds(set("c1", kg: 100, reps: 5), benchHistory).isEmpty)
    }

    @Test func eachRecordAlone() {
        // More reps at the same load: reps, e1RM and set volume, not weight.
        #expect(kinds(set("c1", kg: 100, reps: 6), benchHistory) == [.bestE1RM, .mostRepsAtWeight, .bestVolumeSet])
        // A higher RIR on the same set: only the e1RM (100 × (1 + 9/30) = 130 > 123.3).
        #expect(kinds(set("c1", kg: 100, reps: 5, rir: 4), benchHistory) == [.bestE1RM])
        // Lighter but many more reps: a rep record at that load and set volume; the e1RM (90 × 1.4 = 126) also beats it.
        #expect(kinds(set("c1", kg: 90, reps: 10), benchHistory) == [.bestE1RM, .mostRepsAtWeight, .bestVolumeSet])
        // Lighter, few reps: nothing.
        #expect(kinds(set("c1", kg: 80, reps: 5), benchHistory).isEmpty)
    }

    @Test func repRecordsCountHeavierLoadsToo() {
        // 8 reps at 80 kg was beaten by 9 reps at 90 kg earlier, so 8 at 80 is no record; 10 at 80 is.
        let b = baseline([set("h1", "w1", day1, kg: 90, reps: 9), set("h2", "w1", day1, kg: 80, reps: 6)])
        #expect(!kinds(set("c1", kg: 80, reps: 8), b).contains(.mostRepsAtWeight))
        #expect(kinds(set("c1", kg: 80, reps: 10), b).contains(.mostRepsAtWeight))
        #expect(b.bestReps(atOrAbove: 85) == 9)
        #expect(b.bestReps(atOrAbove: 95) == 0)
    }

    @Test func warmUpsNeverCount() {
        #expect(kinds(set("c1", "live", nil, "warmup", kg: 140, reps: 5), benchHistory).isEmpty)
        // Warm-ups in history are not the bar either: 3 × 140 warm-ups, then the working 100 × 5.
        let b = baseline([set("h0", "w1", day1, "warmup", kg: 140, reps: 5), set("h1", "w1", day1, kg: 100, reps: 5)])
        #expect(kinds(set("c1", kg: 105, reps: 5), b).contains(.heaviestWeight))
    }

    @Test func aFirstTimeExerciseSetsNothing() {
        #expect(kinds(set("c1", kg: 100, reps: 5), baseline([])).isEmpty)
        // Only warm-ups before: still the first working session.
        #expect(kinds(set("c1", kg: 100, reps: 5), baseline([set("h0", "w1", day1, "warmup", kg: 40, reps: 10)])).isEmpty)
    }

    @Test func setsAlreadyTickedTodayRaiseTheBar() {
        let first = set("c1", kg: 105, reps: 5)
        // The same again: equal to today's 105 × 5, so nothing new.
        #expect(kinds(set("c2", kg: 105, reps: 5), others: [first], benchHistory).isEmpty)
        // One more rep: e1RM, reps and volume, but not weight.
        #expect(kinds(set("c2", kg: 105, reps: 6), others: [first], benchHistory)
                == [.bestE1RM, .mostRepsAtWeight, .bestVolumeSet])
        // The set itself in `others` is ignored (a re-tick).
        #expect(kinds(first, others: [first], benchHistory).contains(.heaviestWeight))
    }

    @Test func holdsCompareSeconds() {
        let b = baseline([set("h1", "w1", day1, hold: 30)], tracking: TrackingTypes.hold)
        #expect(kinds(set("c1", hold: 30), b).isEmpty)
        #expect(kinds(set("c1", hold: 31), b) == [.longestHold])
    }

    // MARK: Bodyweight

    @Test func bodyweightExercisesUseAddedLoadForWeightAndBodyweightForE1RM() {
        let weights = [BodyweightPoint(at: day1, kg: 80)]
        let b = baseline([set("h1", "w1", day1, added: 10, reps: 5)], tracking: TrackingTypes.bodyweightReps, bwFactor: 1,
                         bodyweights: weights)
        let found = LivePRDetector.evaluate(set("c1", added: 12.5, reps: 5), others: [], baseline: b)
        #expect(found.map(\.kind).starts(with: [.heaviestWeight, .bestE1RM]))
        #expect(found[0].value == 12.5)   // the added load, not 92.5
        // Plain bodyweight reps against an added-load history: no weight record, a rep record at bodyweight.
        #expect(kinds(set("c2", reps: 12), b).contains(.mostRepsAtWeight))
        #expect(!kinds(set("c2", reps: 12), b).contains(.heaviestWeight))
    }

    @Test func plainBodyweightRepsWithoutABodyweightAreRepRecordsOnly() {
        let b = baseline([set("h1", "w1", day1, reps: 10), set("h2", "w1", day1, reps: 8)],
                         tracking: TrackingTypes.bodyweightReps, bwFactor: 0.64)
        #expect(kinds(set("c1", reps: 10), b).isEmpty)
        #expect(kinds(set("c1", reps: 11), b) == [.mostRepsAtWeight])
        // Assisted: a lighter load, so more reps there is a rep record at that load.
        #expect(kinds(set("c1", assist: 20, reps: 11), b).contains(.mostRepsAtWeight))
        #expect(kinds(set("c1", assist: 20, reps: 9), b).isEmpty)
    }

    // MARK: Workout totals

    @Test func sessionVolumeFiresOnTheSetThatPassesTheBestWorkout() {
        // Best workout: 3 × 100 × 5 = 1500 kg. Today: 100 × 5 twice (1000), then a third 100 × 5 (1500, equal), a fourth.
        let b = benchHistory
        let done = (1...3).map { set("c\($0)", kg: 100, reps: 5) }
        #expect(!kinds(done[1], others: [done[0]], b).contains(.sessionVolume))
        #expect(!kinds(done[2], others: Array(done[0..<2]), b).contains(.sessionVolume))   // 1500 = 1500
        let fourth = LivePRDetector.evaluate(set("c4", kg: 60, reps: 5), others: done, baseline: b)
        #expect(fourth.map(\.kind) == [.sessionVolume])
        #expect(fourth[0].value == 1800)
        #expect(fourth[0].previous == 1500)
        // Already past it: the next set is not another workout record.
        #expect(!kinds(set("c5", kg: 60, reps: 5), others: done + [set("c4", kg: 60, reps: 5)], b).contains(.sessionVolume))
    }

    @Test func sessionVolumeIgnoresWarmUps() {
        let b = benchHistory
        let warmups = (1...5).map { set("w\($0)", "live", nil, "warmup", kg: 60, reps: 10) }   // 3000 kg of warm-ups
        #expect(!kinds(set("c1", kg: 80, reps: 5), others: warmups, b).contains(.sessionVolume))
    }

    @Test func bodyweightSessionRepsFireOnce() {
        // Best workout: 15 + 12 = 27 push-ups (no bodyweight logged, so no volume record).
        let b = baseline([set("h1", "w1", day1, reps: 15), set("h2", "w1", day1, reps: 12)],
                         tracking: TrackingTypes.bodyweightReps, bwFactor: 0.64)
        #expect(b.bestSessionVolume == nil)
        let done = [set("c1", reps: 14), set("c2", reps: 12)]   // 26
        let third = LivePRDetector.evaluate(set("c3", reps: 2), others: done, baseline: b)
        #expect(third.map(\.kind) == [.sessionReps])
        #expect(third[0].value == 28)
        #expect(!kinds(set("c4", reps: 5), others: done + [set("c3", reps: 2)], b).contains(.sessionReps))
    }

    @Test func weightedExercisesHaveNoSessionRepRecord() {
        #expect(benchHistory.bestSessionReps == nil)
    }

    @Test func finishRecapTotals() {
        let current = (1...4).map { set("c\($0)", kg: 100, reps: 5) }
        #expect(LivePRDetector.sessionRecords(current: current, baseline: benchHistory).map(\.kind) == [.sessionVolume])
        #expect(LivePRDetector.sessionRecords(current: Array(current.prefix(3)), baseline: benchHistory).isEmpty)
        #expect(LivePRDetector.sessionRecords(current: current, baseline: baseline([])).isEmpty)
    }

    // MARK: Agreement with History

    /// A single set today is a record of a kind exactly when History's `PRDetector` lists it for that set.
    @Test(arguments: [TrackingTypes.weightReps, TrackingTypes.bodyweightReps])
    func agreesWithHistoryForOneSet(tracking: String) {
        var rng = SeededRandom(seed: tracking.count)
        let weights = [BodyweightPoint(at: day1, kg: 78), BodyweightPoint(at: day8, kg: 80)]
        let loads: [Double] = [0, 2.5, 10, 60, 62.5, 80, 100]
        for trial in 0..<300 {
            var history: [ProgressSetInput] = []
            for (w, day) in [day1, day8].enumerated() {
                for i in 0..<rng.int(1...4) {
                    let type = ["normal", "normal", "failure", "drop", "warmup"][rng.int(0...4)]
                    history.append(set("h\(w)-\(i)", "w\(w)", day, type, kg: tracking == TrackingTypes.weightReps ? loads[rng.int(1...6)] : nil,
                                       added: tracking == TrackingTypes.bodyweightReps ? loads[rng.int(0...3)] : nil,
                                       reps: rng.int(1...12), rir: rng.int(0...3)))
                }
            }
            let current = set("c\(trial)", "live", today, ["normal", "failure", "warmup"][rng.int(0...2)],
                              kg: tracking == TrackingTypes.weightReps ? loads[rng.int(1...6)] : nil,
                              added: tracking == TrackingTypes.bodyweightReps ? loads[rng.int(0...3)] : nil,
                              reps: rng.int(1...12), rir: rng.int(0...3))
            let history_ = PRDetector.detect(trackingType: tracking, bwFactor: 1, timeZoneId: "UTC", bodyweights: weights,
                                             history: history, current: [current]).map { AchievementKind($0.kind) }
            let live = LivePRDetector.evaluate(current, others: [], baseline: baseline(history, tracking: tracking, bwFactor: 1,
                                                                                         bodyweights: weights))
                .map(\.kind).filter { !$0.isSessionTotal }
            #expect(Set(live) == Set(history_), "trial \(trial): \(history) vs \(current)")
        }
    }
}

/// A small deterministic generator for the agreement test.
struct SeededRandom {
    private var state: UInt64
    init(seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
}

struct AchievementFormatterTests {
    let metric = UnitFormatter(system: .metric)

    private func a(_ kind: AchievementKind, _ value: Double, key: Double? = nil) -> Achievement {
        Achievement(kind: kind, value: value, weightKey: key, previous: nil)
    }

    @Test func theMostSignificantRecordLeadsAndTheImpliedRepRecordIsDropped() {
        let lines = AchievementFormatter.lines([a(.bestVolumeSet, 520), a(.mostRepsAtWeight, 8, key: 65), a(.bestE1RM, 80.93),
                                                a(.heaviestWeight, 65)],
                                               trackingType: TrackingTypes.weightReps, formatter: metric)
        #expect(lines?.headline == "Heaviest weight")
        #expect(lines?.details == ["e1RM 80.9 kg", "Set volume 520 kg"])
    }

    @Test func repRecordsKeepTheirLoadWithoutAWeightRecord() {
        let lines = AchievementFormatter.lines([a(.bestVolumeSet, 600), a(.mostRepsAtWeight, 10, key: 60)],
                                               trackingType: TrackingTypes.weightReps, formatter: metric)
        #expect(lines?.headline == "Most reps at 60 kg")
        #expect(lines?.details == ["Set volume 600 kg"])
        #expect(AchievementFormatter.lines([], trackingType: TrackingTypes.weightReps, formatter: metric) == nil)
    }

    @Test func phrasesForEveryKind() {
        let bw = TrackingTypes.bodyweightReps
        #expect(AchievementFormatter.phrase(a(.heaviestWeight, 10), trackingType: bw, formatter: metric) == "Heaviest added weight")
        #expect(AchievementFormatter.phrase(a(.mostRepsAtWeight, 12, key: 0), trackingType: bw, formatter: metric) == "Most reps at bodyweight")
        #expect(AchievementFormatter.phrase(a(.mostRepsAtWeight, 6, key: -20), trackingType: bw, formatter: metric) == "Most reps at BW −20 kg")
        #expect(AchievementFormatter.phrase(a(.longestHold, 75), trackingType: TrackingTypes.hold, formatter: metric) == "Longest hold 1:15")
        #expect(AchievementFormatter.phrase(a(.sessionVolume, 2450.4), trackingType: TrackingTypes.weightReps, formatter: metric)
                == "Workout volume 2450 kg")
        #expect(AchievementFormatter.phrase(a(.sessionReps, 62), trackingType: bw, formatter: metric) == "Workout reps 62")
        #expect(AchievementFormatter.phrase(a(.bestE1RM, 100), trackingType: TrackingTypes.weightReps,
                                            formatter: UnitFormatter(system: .imperial)) == "e1RM 220.5 lb")
        #expect(AchievementFormatter.recapLabel(a(.sessionVolume, 1800), formatter: metric) == "Most volume in a workout: 1800 kg")
        #expect(AchievementFormatter.recapLabel(a(.sessionReps, 28), formatter: metric) == "Most reps in a workout: 28 reps")
    }

    @Test func toastWords() {
        let toast = PRToast(id: 1, setId: UUID(), exerciseName: "Bench Press", setText: "65 kg × 8", headline: "Heaviest weight",
                            details: ["e1RM 80.9 kg"])
        #expect(toast.announcement == "Personal record. Bench Press, 65 kg × 8. Heaviest weight, e1RM 80.9 kg.")
        #expect(toast.notificationTitle == "New PR · Bench Press")
        #expect(toast.notificationBody == "65 kg × 8 · Heaviest weight · e1RM 80.9 kg")
    }

    @Test func kindsRankWeightThenE1RMThenRepsThenVolume() {
        #expect([AchievementKind.bestVolumeSet, .mostRepsAtWeight, .sessionVolume, .bestE1RM, .heaviestWeight].sorted()
                == [.heaviestWeight, .bestE1RM, .mostRepsAtWeight, .bestVolumeSet, .sessionVolume])
    }
}
