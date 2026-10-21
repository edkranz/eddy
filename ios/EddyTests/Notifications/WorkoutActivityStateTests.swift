import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
@Suite struct WorkoutActivityStateTests {
    func session() throws -> WorkoutSession {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench Press", equipment: ["barbell"], trackingType: .weightReps,
                                muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "row", name: "Barbell Row", equipment: ["barbell"], trackingType: .weightReps,
                                muscles: [.init(muscleId: "lats", role: .primary)]))
        context.insert(Exercise(id: "split-squat", name: "Split Squat", trackingType: .repsPerSide,
                                muscles: [.init(muscleId: "quads", role: .primary)]))
        try context.save()
        let doc = TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [
            TemplateItem(exerciseId: "bench", sets: [TemplateSet(type: .warmup, repsMax: 5, weightKg: 40),
                                                     TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80),
                                                     TemplateSet(repsMin: 6, repsMax: 8, weightKg: 80)]),
            TemplateItem(exerciseId: "row", sets: [TemplateSet(repsMin: 8, repsMax: 8, weightKg: 60)]),
            TemplateItem(exerciseId: "split-squat", sets: [TemplateSet(repsMin: 10, repsMax: 12)]),
        ])])
        let s = try WorkoutSession.start(template: doc, name: "Push A", defaultRestS: 90, in: context, clock: { t0 })
        UserDefaults.standard.removeObject(forKey: WorkoutSession.skippedKey(s.workout.id))
        return s
    }

    @Test func readyShowsTheNextSetItsTargetAndWhatFollows() throws {
        let s = try session()
        let state = WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: UnitFormatter(system: .metric),
                                              restAdjustS: 15)
        #expect(state.phase == .ready)
        #expect(state.exerciseName == "Bench Press")
        #expect(state.setLabel == "Warm-up 1/1")
        #expect(state.target == "40 kg × 5")
        #expect(state.nextUp == "Next: Bench Press · 80 kg × 8")
        #expect(state.completedSets == 0)
        #expect(state.totalSets == 6)
        #expect(state.nextSetId == s.sets(for: s.exercises[0])[0].id.wireString)
    }

    @Test func completingAndSkippingMoveTheCursor() throws {
        let s = try session()
        let bench = s.sets(for: s.exercises[0])
        try s.complete(bench[0])
        s.skipSet(bench[1].id)
        let state = WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: UnitFormatter(system: .metric),
                                              restAdjustS: 15)
        #expect(state.setLabel == "Set 2/2")
        #expect(state.completedSets == 1)
        #expect(state.nextUp == "Next: Barbell Row · 60 kg × 8")
        // Skips survive a relaunch.
        #expect(WorkoutSession(workout: s.workout, context: s.context).skippedSetIds == [bench[1].id])
    }

    /// Review: the "Rest over" alert scheduled ahead of a running hold named the held set itself (still unticked), not
    /// the set after it.
    @Test func setsAssumedDoneMoveTheCursorPastThem() throws {
        let s = try session()
        let bench = s.sets(for: s.exercises[0])
        let state = WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: UnitFormatter(system: .metric),
                                              restAdjustS: 15, assumingDone: [bench[0].id])
        #expect(state.setLabel == "Set 1/2")
        #expect(state.completedSets == 0)
    }

    @Test func perSideSetsSayTheSide() throws {
        let s = try session()
        let split = s.sets(for: s.exercises[2])
        #expect(WorkoutActivityState.setLabel(split[0], in: split) == "Set 1/1 · Left")
        #expect(WorkoutActivityState.setLabel(split[1], in: split) == "Set 1/1 · Right")
    }

    @Test func targetsSayRepsAndThePrescribedEffortWhenRIRIsOn() throws {
        let s = try session()
        let bench = s.sets(for: s.exercises[0])
        bench[1].targetRir = 2
        bench[0].targetRir = 3
        let kg = UnitFormatter(system: .metric)
        #expect(WorkoutActivityState.target(bench[1], tracking: .weightReps, previous: nil, formatter: kg, showRIR: true)
                == "80 kg × 8 @ RIR 2")
        #expect(WorkoutActivityState.target(bench[1], tracking: .weightReps, previous: nil, formatter: kg) == "80 kg × 8")
        // Warm-ups never carry an effort target.
        #expect(WorkoutActivityState.target(bench[0], tracking: .weightReps, previous: nil, formatter: kg, showRIR: true)
                == "40 kg × 5")
        // Bodyweight reads as reps; added load keeps the load.
        let split = s.sets(for: s.exercises[2])
        #expect(WorkoutActivityState.target(split[0], tracking: .bodyweightReps, previous: nil, formatter: kg) == "12 reps")
        #expect(WorkoutActivityState.target(split[0], tracking: .bodyweightReps, previous: SetSnapshot(addedKg: 10, reps: 8),
                                            formatter: kg) == "+10 kg × 12")
    }

    @Test func loadedHoldsAndCarriesNameTheirWeight() {
        let kg = UnitFormatter(system: .metric)
        let wex = UUID()
        let hold = WorkoutSet(workoutExerciseId: wex, sort: 0)
        hold.targets = SetTargets(weightKg: 16, holdS: 30)
        #expect(WorkoutActivityState.target(hold, tracking: .holdPerSide, previous: nil, formatter: kg) == "16 kg · Hold 30 s")
        let carry = WorkoutSet(workoutExerciseId: wex, sort: 1)
        carry.targets = SetTargets(weightKg: 24, distanceM: 5000)
        #expect(WorkoutActivityState.target(carry, tracking: .distanceDuration, previous: nil, formatter: kg) == "24 kg · 5 km")
        // Last time's weight is the aim when the plan gives none; a bodyweight hold stays plain.
        let again = WorkoutSet(workoutExerciseId: wex, sort: 2)
        again.targets = SetTargets(holdS: 30)
        #expect(WorkoutActivityState.target(again, tracking: .hold, previous: SetSnapshot(weightKg: 12), formatter: kg) == "12 kg · Hold 30 s")
        #expect(WorkoutActivityState.target(again, tracking: .hold, previous: nil, formatter: kg) == "Hold 30 s")
    }

    @Test func theFirstSetOfANewExerciseIsMarked() throws {
        let s = try session()
        let kg = UnitFormatter(system: .metric)
        #expect(WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: kg, restAdjustS: 15).startsExercise == true)
        let bench = s.sets(for: s.exercises[0])
        try s.complete(bench[0])
        #expect(WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: kg, restAdjustS: 15).startsExercise == false)
        try s.complete(bench[1])
        try s.complete(bench[2])
        let next = WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: kg, restAdjustS: 15)
        #expect(next.exerciseName == "Barbell Row")
        #expect(next.startsExercise == true)
        #expect(WorkoutActivityNow.make(next, isStale: false).eyebrow == "NEXT EXERCISE · SET 1/1")
    }

    /// The lock screen's tick logs the set as prescribed: the plan's reps beat last time's, the plan's load stays.
    @Test func theTickLogsTheSetAsPrescribed() throws {
        let s = try session()
        let set = s.sets(for: s.exercises[0])[1]
        try s.completeAsPrescribed(set, fallback: SetSnapshot(weightKg: 70, reps: 5))
        #expect(set.isCompleted)
        #expect(set.reps == 8)
        #expect(set.weightKg == 80)
        // Reps the user already typed are kept.
        let typed = s.sets(for: s.exercises[0])[2]
        try s.update(typed) { $0.reps = 7 }
        try s.completeAsPrescribed(typed, fallback: SetSnapshot(weightKg: 70, reps: 5))
        #expect(typed.reps == 7)
    }

    @Test func restingAndPausedPhases() throws {
        let s = try session()
        var timer = RestTimerState.idle
        timer.start(seconds: 120, now: t0)
        let resting = WorkoutActivityState.make(session: s, timer: timer, now: t0.addingTimeInterval(18),
                                                formatter: UnitFormatter(system: .metric), restAdjustS: 15)
        #expect(resting.phase == .resting)
        #expect(resting.restEndsAt == t0.addingTimeInterval(120))
        #expect(resting.restTotalS == 120)
        timer.pause(now: t0.addingTimeInterval(18))
        let paused = WorkoutActivityState.make(session: s, timer: timer, now: t0.addingTimeInterval(30),
                                               formatter: UnitFormatter(system: .metric), restAdjustS: 30)
        #expect(paused.phase == .restPaused)
        #expect(paused.restRemainingS == 102)
        #expect(paused.restEndsAt == nil)
        #expect(paused.restAdjustS == 30)
    }

    @Test func staysWellUnderActivityKitsSizeLimit() throws {
        let s = try session()
        var state = WorkoutActivityState.make(session: s, timer: .idle, now: t0, formatter: UnitFormatter(system: .metric),
                                              restAdjustS: 15, previous: ["bench": [SetSnapshot(type: .warmup, weightKg: 40, reps: 5)]])
        state.exerciseName = String(repeating: "Very long exercise name ", count: 4)
        state.nextUp = String(repeating: "Next: another long exercise name · ", count: 3)
        let size = try JSONEncoder().encode(state).count
        #expect(size < 2048, "content state is \(size) bytes")
        #expect(state.previous == nil || state.previous!.hasPrefix("Last: "))
    }

    @Test func aRunningHoldShowsItsSetAndItsCountdown() throws {
        let s = try session()
        let row = s.sets(for: s.exercises[1])[0]
        var hold = HoldTimerState.idle
        hold.start([HoldSegment(setId: row.id, side: nil, targetSeconds: 30)], now: t0)
        var rest = RestTimerState.idle
        rest.start(seconds: 90, now: t0)
        let state = WorkoutActivityState.make(session: s, timer: rest, hold: hold, now: t0.addingTimeInterval(5),
                                              formatter: UnitFormatter(system: .metric), restAdjustS: 15)
        #expect(state.phase == .holding)
        #expect(state.exerciseName == "Barbell Row")
        #expect(state.setLabel == "Set 1/1")
        #expect(state.holdSetId == row.id.wireString)
        #expect(state.holdStartedAt == t0)
        #expect(state.holdEndsAt == t0.addingTimeInterval(30))
        #expect(state.restEndsAt == nil)
    }

    @Test func switchingSidesNamesTheOtherSide() throws {
        let s = try session()
        let split = s.sets(for: s.exercises[2])
        var hold = HoldTimerState.idle
        hold.start([HoldSegment(setId: split[0].id, side: .left, targetSeconds: 30),
                    HoldSegment(setId: split[1].id, side: .right, targetSeconds: 30)], now: t0)
        _ = hold.advance(to: t0.addingTimeInterval(30))
        let state = WorkoutActivityState.make(session: s, timer: .idle, hold: hold, now: t0.addingTimeInterval(31),
                                              formatter: UnitFormatter(system: .metric), restAdjustS: 15)
        #expect(state.phase == .switchingSides)
        #expect(state.setLabel == "Set 1/1 · Right")
        #expect(state.holdSetId == split[1].id.wireString)
        #expect(state.holdEndsAt == t0.addingTimeInterval(30 + HoldTimerState.switchSeconds))
        #expect(state.holdNextEndsAt == t0.addingTimeInterval(60 + HoldTimerState.switchSeconds))
        // Stale only once the right side is over (the widget counts it down itself).
        #expect(WorkoutActivityController.content(state).staleDate == state.holdNextEndsAt)
    }

    @Test func theCountdownShowsTheFirstSideToCome() throws {
        let s = try session()
        let row = s.sets(for: s.exercises[1])[0]
        var hold = HoldTimerState.idle
        hold.start([HoldSegment(setId: row.id, side: nil, targetSeconds: 30)], countdown: 5, now: t0)
        let state = WorkoutActivityState.make(session: s, timer: .idle, hold: hold, now: t0.addingTimeInterval(1),
                                              formatter: UnitFormatter(system: .metric), restAdjustS: 15)
        #expect(state.phase == .gettingReady)
        #expect(state.holdSetId == row.id.wireString)
        #expect(state.holdStartedAt == nil)
        #expect(state.holdEndsAt == t0.addingTimeInterval(5))
        #expect(state.holdNextEndsAt == t0.addingTimeInterval(35))
        #expect(WorkoutActivityController.content(state).staleDate == state.holdNextEndsAt)
    }

}
