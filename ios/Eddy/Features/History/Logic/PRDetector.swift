import Foundation

enum PRDetector {
    /// PRs set by `current` (one workout's sets) against `history` (sets from earlier workouts).
    /// Returns [] when there is no eligible history, so a first session does not list every set as a PR.
    static func detect(trackingType: String, bwFactor: Double?, timeZoneId: String, bodyweights: [BodyweightPoint],
                       history: [ProgressSetInput], current: [ProgressSetInput]) -> [PRRecord] {
        guard !current.isEmpty, history.contains(where: { E1RM.isEligible($0.type) }) else { return [] }
        let combined = ProgressCalculator.compute(ProgressInput(
            trackingType: trackingType, bwFactor: bwFactor, timeZoneId: timeZoneId,
            bodyweights: bodyweights, sets: history + current))
        let currentIds = Set(current.map(\.setId))
        return combined.prs.filter { currentIds.contains($0.setId) }
    }
}
