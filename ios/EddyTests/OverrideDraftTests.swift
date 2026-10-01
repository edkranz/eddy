import Testing
@testable import Eddy

@MainActor
struct OverrideDraftTests {
    @Test func draftValidation() {
        #expect(OverrideDraft().errors(referenceMin: 10, referenceMax: 20).isEmpty)
        #expect(OverrideDraft(tauH: 0).errors(referenceMin: 10, referenceMax: 20) == ["Recovery time must be 6–168 hours."])
        #expect(OverrideDraft(capacityC: 60).errors(referenceMin: 10, referenceMax: 20) == ["Capacity must be 1–50 sets."])
        // min above the REFERENCE max is caught even when max is not overridden
        #expect(OverrideDraft(weeklyMin: 25).errors(referenceMin: 10, referenceMax: 20) == ["Weekly minimum can't be above the maximum."])
        #expect(OverrideDraft(weeklyMin: 12, weeklyMax: 18).errors(referenceMin: 10, referenceMax: 20).isEmpty)
        #expect(OverrideDraft().isEmpty)
        #expect(!OverrideDraft(tauH: 30).isEmpty)
    }

    @Test func draftAppliesToModel() {
        let o = MuscleOverride(muscleId: "quads", tauH: 36)
        OverrideDraft(tauH: nil, capacityC: 10, weeklyMin: 8, weeklyMax: 14).apply(to: o)
        #expect(o.tauH == nil)
        #expect(o.capacityC == 10)
        #expect(o.weeklyTargetMin == 8)
        #expect(o.weeklyTargetMax == 14)
    }
}
