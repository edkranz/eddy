import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Today with rest days and planned runs (rest-and-run spec §5): ordering, the run actions and the run card's text.
@MainActor
struct TodayPlanKindsTests {
    let context: ModelContext
    let tz = GTGTestSupport.sydney
    static let runDoc = Data(#"{"v":1,"type":"easy","distance_km":8,"duration_min":45,"pace":{"from":"5:15","to":"5:30"}}"#.utf8)
    static let restDoc = Data(#"{"v":1,"note":"Walk 30 min"}"#.utf8)
    static let strengthDoc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_max":8}]}]}]}"#.utf8)

    init() throws {
        context = ModelContext(try EddySchema.makeContainer(inMemory: true))
    }

    func plan(_ kind: PlanKind, name: String = "Plan", date: String = "2026-10-08", start: String? = nil,
              created: TimeInterval = 0, status: PlannedWorkoutStatus = .planned) -> PlannedWorkout {
        let doc = switch kind {
        case .strength: Self.strengthDoc
        case .run: Self.runDoc
        case .rest: Self.restDoc
        }
        let p = PlannedWorkout(date: date, name: name, status: status, docData: doc, kind: kind,
                               createdAt: Date(timeIntervalSince1970: 1_000 + created))
        p.startTime = start
        context.insert(p)
        return p
    }

    /// 07:00 AEDT on Thu 8 Oct 2026, 8.2 km in 42:10.
    func run(at iso: String = "2026-10-07T20:00:00Z", type: String = "run", distance: Double? = 8_200) -> ImportedActivity {
        let start = GTGTestSupport.utc(iso)
        let a = ImportedActivity(hkUuid: UUID().uuidString, type: type, startedAt: start,
                                 endedAt: start.addingTimeInterval(2_530), distanceM: distance)
        context.insert(a)
        return a
    }

    // MARK: Ordering

    @Test func todayListsEveryPlanInStartTimeOrderWithUntimedLast() {
        let untimedEarly = plan(.strength, name: "Mobility", created: 0)
        let evening = plan(.strength, name: "Push", start: "17:30", created: 1)
        let morning = plan(.run, name: "Easy", start: "06:30", created: 2)
        let untimedLate = plan(.run, name: "Shakeout", created: 3)
        let names = TodayPlanner.groups(on: "2026-10-08", from: [untimedEarly, evening, morning, untimedLate])
            .map { $0.variants[0].name }
        #expect(names == ["Easy", "Push", "Mobility", "Shakeout"])
        _ = (untimedEarly, evening, morning, untimedLate)
    }

    @Test func sameStartTimesKeepCreationOrder() {
        let a = plan(.run, name: "A", start: "07:00", created: 5)
        let b = plan(.strength, name: "B", start: "07:00", created: 1)
        #expect(TodayPlanner.groups(on: "2026-10-08", from: [a, b]).map { $0.variants[0].name } == ["B", "A"])
    }

    @Test func aRestDayIsItsOwnCard() {
        let rest = plan(.rest)
        let groups = TodayPlanner.groups(on: "2026-10-08", from: [rest])
        #expect(groups.count == 1)
        #expect(groups[0].variants[0].kindValue == .rest)
        #expect(groups[0].variants[0].restDoc?.trimmedNote == "Walk 30 min")
    }

    // MARK: Run actions

    @Test func markDoneLocksTheRunAndPushes() throws {
        let host = FakeWorkoutHost()
        let p = plan(.run)
        try TodayActions(host: host).markRunDone(p)
        #expect(p.statusValue == .done)
        #expect(p.matchLocked)
        #expect(p.activityId == nil)
        #expect(p.needsSync)
        #expect(host.syncs == 1)
        #expect(p.toRow()["status"] == .string("done"))
        #expect(p.toRow()["match_locked"] == .number(1))
    }

    @Test func linkSetsTheActivityAndUnlinkClearsIt() throws {
        let host = FakeWorkoutHost()
        let p = plan(.run)
        let activity = run()
        let actions = TodayActions(host: host)
        try actions.linkRun(p, to: activity, timeZone: tz)
        #expect(p.activityId == activity.id.wireString)
        #expect(p.statusValue == .done)
        #expect(p.matchLocked)
        #expect(p.isMatchedRun)
        #expect(p.toRow()["activity_id"] == .string(activity.id.wireString))

        try actions.unlinkRun(p)
        #expect(p.activityId == nil)
        #expect(p.statusValue == .planned)
        #expect(p.matchLocked)
        #expect(p.toRow()["activity_id"] == .null)
        #expect(p.toRow()["status"] == .string("planned"))
        #expect(host.syncs == 2)
    }

    @Test func onlyRunsOnThePlansDayCanBeLinked() {
        let host = FakeWorkoutHost()
        let p = plan(.run)
        let actions = TodayActions(host: host)
        #expect(throws: TodayActionError.notLinkable) { try actions.linkRun(p, to: run(type: "ride"), timeZone: tz) }
        // 07:00 AEDT on the 9th.
        #expect(throws: TodayActionError.notLinkable) { try actions.linkRun(p, to: run(at: "2026-10-08T20:00:00Z"), timeZone: tz) }
        let duplicate = run()
        duplicate.duplicateOf = UUID().wireString
        #expect(throws: TodayActionError.notLinkable) { try actions.linkRun(p, to: duplicate, timeZone: tz) }
        #expect(throws: TodayActionError.notARun) { try actions.linkRun(plan(.strength), to: run(), timeZone: tz) }
        #expect(throws: TodayActionError.notARun) { try actions.markRunDone(plan(.rest)) }
        #expect(p.statusValue == .planned)
        #expect(host.syncs == 0)
    }

    @Test func runsAndRestDaysNeverStartALiveWorkout() {
        let host = FakeWorkoutHost()
        #expect(throws: TodayActionError.self) { try TodayActions(host: host).start(plan(.run)) }
        #expect(throws: TodayActionError.self) { try TodayActions(host: host).start(plan(.rest)) }
        #expect(host.started.isEmpty)
    }

    @Test func linkCandidatesAreTheDaysFreeRuns() {
        let p = plan(.run, name: "Morning")
        let other = plan(.run, name: "Evening")
        let morning = run(at: "2026-10-07T20:00:00Z")
        let evening = run(at: "2026-10-08T07:00:00Z")   // 18:00 AEDT
        let ride = run(at: "2026-10-07T22:00:00Z", type: "ride")
        let yesterday = run(at: "2026-10-06T20:00:00Z")
        other.activityId = evening.id.wireString
        let all = [morning, evening, ride, yesterday]
        #expect(RunMatching.candidates(for: p, activities: all, plans: [p, other], timeZone: tz).map(\.id) == [morning.id])
        // The plan's own match stays a candidate for itself.
        #expect(RunMatching.candidates(for: other, activities: all, plans: [p, other], timeZone: tz).map(\.id)
            == [morning.id, evening.id])
        #expect(RunMatching.activity(for: other, in: all)?.id == evening.id)
    }

    // MARK: Run card text

    @Test func theRunCardShowsTargetsWhilePlannedAndTheRunOnceMatched() {
        let p = plan(.run, start: "06:30")
        let planned = RunCardText.make(plan: p, activity: nil, units: .metric)
        #expect(planned.title == "Easy run")
        #expect(planned.targets == "8 km · 45 min · 5:15–5:30/km")
        #expect(planned.comparison == nil)

        let activity = run()
        p.activityId = activity.id.wireString
        p.statusValue = .done
        let matched = RunCardText.make(plan: p, activity: activity, units: .metric)
        #expect(matched.comparison == "Planned 8 km · 45 min · 5:15–5:30/km → Ran 8.2 km · 42:10 · 5:08/km")
        #expect(RunCardText.make(plan: p, activity: activity, units: .imperial).comparison
            == "Planned 5 mi · 45 min · 8:26–8:51/mi → Ran 5.1 mi · 42:10 · 8:16/mi")
    }

    @Test func linkChoicesReadAsTimeDistanceAndDuration() {
        let label = RunCardText.choiceLabel(run(), units: .metric, timeZone: tz)
        #expect(label.contains("8.2 km · 42:10"))
    }
}
