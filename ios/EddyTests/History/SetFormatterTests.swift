import Testing
@testable import Eddy

struct SetFormatterTests {
    @Test func describesEachTrackingType() {
        #expect(SetFormatter.describe(SetSummary(type: "normal", weightKg: 100, reps: 5, rir: 2), trackingType: "weight_reps", imperial: false) == "100 kg × 5 @ RIR 2")
        #expect(SetFormatter.describe(SetSummary(type: "warmup", weightKg: 60, reps: 10), trackingType: "weight_reps", imperial: false) == "W · 60 kg × 10")
        #expect(SetFormatter.describe(SetSummary(type: "normal", weightKg: 100, reps: 5), trackingType: "weight_reps", imperial: true) == "220.5 lb × 5")
        #expect(SetFormatter.describe(SetSummary(type: "normal", addedKg: 10, reps: 5, rir: 5), trackingType: "bodyweight_reps", imperial: false) == "BW +10 kg × 5 @ RIR 5+")
        #expect(SetFormatter.describe(SetSummary(type: "failure", assistKg: 20, reps: 6), trackingType: "bodyweight_reps", imperial: false) == "F · BW −20 kg × 6")
        #expect(SetFormatter.describe(SetSummary(type: "normal", holdS: 45), trackingType: "hold", imperial: false) == "45 s")
        #expect(SetFormatter.describe(SetSummary(type: "normal", side: "left", weightKg: 20, reps: 8), trackingType: "reps_per_side", imperial: false) == "20 kg × 8 (L)")
        #expect(SetFormatter.describe(SetSummary(type: "normal", durationS: 300), trackingType: "duration", imperial: false) == "5:00")
        #expect(SetFormatter.describe(SetSummary(type: "normal", durationS: 360, distanceM: 1234), trackingType: "distance_duration", imperial: false) == "1.23 km in 6:00")
    }
}
