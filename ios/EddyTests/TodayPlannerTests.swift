import Foundation
import SwiftData
import Testing
@testable import Eddy

private let doc = Data(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"t-bench","sets":[{"type":"normal","reps_min":6,"reps_max":10,"weight_kg":60,"rir_target":2}]}]}]}"#.utf8)

@MainActor
private func plan(_ date: String, group: String? = nil, profile: UUID? = nil, status: PlannedWorkoutStatus = .planned, created: TimeInterval = 0) -> PlannedWorkout {
    PlannedWorkout(id: UUID(), date: date, name: "P", status: status, variantGroup: group, docData: doc,
                   createdAt: Date(timeIntervalSince1970: created), updatedAt: Date(timeIntervalSince1970: created))
        .with { $0.equipmentProfileId = profile }
}

private extension PlannedWorkout {
    func with(_ change: (PlannedWorkout) -> Void) -> PlannedWorkout { change(self); return self }
}

@MainActor
struct TodayPlannerTests {
    @Test func localDateUsesTheUserTimezone() {
        let instant = Date(timeIntervalSince1970: 1_790_802_000) // 2026-09-30T21:00:00Z
        #expect(DayKey.string(instant, timeZone: TimeZone(identifier: "Australia/Sydney")!) == "2026-10-01")
        #expect(DayKey.string(instant, timeZone: TimeZone(identifier: "UTC")!) == "2026-09-30")
    }

    @Test func addsDaysAcrossYearEnd() {
        #expect(TodayPlanner.addDays("2026-12-31", 1) == "2027-01-01")
        #expect(TodayPlanner.addDays("2026-03-01", -1) == "2026-02-28")
    }

    @Test func groupsVariantsAndIgnoresOtherDaysAndDeletedPlans() {
        let gym = plan("2026-10-01", group: "g", created: 1)
        let home = plan("2026-10-01", group: "g", created: 2)
        let extra = plan("2026-10-01", created: 3)
        let deleted = plan("2026-10-01", created: 4).with { $0.deletedAt = .now }
        let tomorrow = plan("2026-10-02", created: 5)
        let groups = TodayPlanner.groups(on: "2026-10-01", from: [extra, home, tomorrow, deleted, gym])
        #expect(groups.count == 2)
        #expect(groups[0].variants.map(\.id) == [gym.id, home.id])
        #expect(groups[1].variants.map(\.id) == [extra.id])
    }

    @Test func defaultVariantPrefersStartedThenProfileThenFirst() {
        let homeId = UUID()
        let gym = plan("2026-10-01", group: "g", profile: UUID(), created: 1)
        let home = plan("2026-10-01", group: "g", profile: homeId, created: 2)
        let group = PlanGroup(id: "g", variants: [gym, home])
        #expect(TodayPlanner.defaultVariant(in: group, preferredProfileId: nil).id == gym.id)
        #expect(TodayPlanner.defaultVariant(in: group, preferredProfileId: homeId).id == home.id)
        gym.statusValue = .started
        #expect(TodayPlanner.defaultVariant(in: group, preferredProfileId: homeId).id == gym.id)
    }

    @Test func upcomingCoversSevenDays() {
        let days = TodayPlanner.upcoming(from: "2026-10-01", days: 7, plans: [plan("2026-10-03")])
        #expect(days.map(\.date) == ["2026-10-01", "2026-10-02", "2026-10-03", "2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07"])
        #expect(days[2].groups.count == 1)
    }

    @Test func summarisesSets() throws {
        let json = #"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"x","sets":[{"type":"warmup","reps_max":8,"weight_kg":40},{"type":"normal","reps_min":6,"reps_max":10,"weight_kg":60,"rir_target":2},{"type":"normal","reps_min":6,"reps_max":10,"weight_kg":60,"rir_target":2},{"type":"normal","hold_s":20,"added_kg":5}]}]}]}"#
        let summary = try #require(PlanDocSummary.decode(Data(json.utf8)))
        #expect(summary.blocks[0].items[0].setLines == ["1 × warm-up · 8 reps · 40 kg", "2 × 6–10 reps · 60 kg · RIR 2", "1 × 20 s hold · +5 kg"])
    }

    /// A planned activity's length reads in words from a whole minute; a hold, and a time off the minute, as a clock.
    @Test func summarisesTimes() throws {
        let json = #"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"row","sets":[{"type":"normal","duration_s":300},{"type":"normal","duration_s":4500,"distance_m":10000},{"type":"normal","duration_s":90},{"type":"normal","duration_s":45},{"type":"normal","hold_s":90}]}]}]}"#
        let summary = try #require(PlanDocSummary.decode(Data(json.utf8)))
        #expect(summary.blocks[0].items[0].setLines == ["1 × 5 min", "1 × 1 h 15 min · 10 km", "1 × 1:30", "1 × 45 s",
                                                        "1 × 1:30 hold"])
    }

    @Test func reconcilerMarksFinishedPlansDone() {
        let finished = plan("2026-10-01", status: .started)
        let untouched = plan("2026-10-01")
        let skipped = plan("2026-10-01", status: .skipped)
        let changed = PlanStatusReconciler.reconcile(plans: [finished, untouched, skipped], finishedPlanIds: [finished.id, skipped.id])
        #expect(changed == 1)
        #expect(finished.statusValue == .done)
        #expect(finished.needsSync)
        #expect(untouched.statusValue == .planned)
        #expect(skipped.statusValue == .skipped)
    }

    @Test func discardingAStartedWorkoutReleasesItsPlan() throws {
        let context = ModelContext(try EddySchema.makeContainer(inMemory: true))
        let started = plan("2026-10-01", status: .started)
        let done = plan("2026-10-01", status: .done)
        context.insert(started)
        context.insert(done)
        #expect(PlanStatusReconciler.release(planId: started.id, in: context))
        #expect(started.statusValue == .planned)
        #expect(started.needsSync)
        #expect(PlanStatusReconciler.release(planId: done.id, in: context) == false)
        #expect(done.statusValue == .done)
    }

    @Test func finishingAWorkoutMarksItsPlanDone() throws {
        let context = ModelContext(try EddySchema.makeContainer(inMemory: true))
        let started = plan("2026-10-01", status: .started)
        context.insert(started)
        #expect(PlanStatusReconciler.markDone(planId: started.id, in: context))
        #expect(started.statusValue == .done)
        #expect(started.needsSync)
    }
}

