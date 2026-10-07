import Foundation

enum GuidedPlanBuilder {
    static let prepareS = 10
    static let switchS = 5
    static let defaultTransitionS = 10
    static let transitionRange = 5...30
    static let secondsPerRep = 3
    static let fallbackWorkS = 30
    static let minWorkS = 5

    /// Timed tracking types are always guidable; rep drills only when they are stretch/mobility (never push-ups).
    static func isGuidable(_ info: GuidedExerciseInfo) -> Bool {
        switch info.trackingType {
        case "hold", "hold_per_side", "duration": return true
        case "reps_per_side", "bodyweight_reps": return info.category == "stretch" || info.category == "mobility"
        default: return false
        }
    }

    static func hasGuidableItems(_ doc: TemplateDoc, lookup: (String) -> GuidedExerciseInfo?) -> Bool {
        doc.blocks.contains { block in
            block.items.contains { item in
                !item.sets.isEmpty && (lookup(item.exerciseId).map(isGuidable) ?? false)
            }
        }
    }

    static func totalSeconds(_ steps: [GuidedStep]) -> Int {
        steps.reduce(0) { $0 + $1.durationS }
    }

    static func transitionSeconds(_ restS: Int?) -> Int {
        min(max(restS ?? defaultTransitionS, transitionRange.lowerBound), transitionRange.upperBound)
    }

    static func workSeconds(_ set: TemplateSet, trackingType: String, reps: Int?) -> Int {
        let raw: Double?
        switch trackingType {
        case "hold", "hold_per_side": raw = set.holdS ?? set.durationS
        case "duration": raw = set.durationS ?? set.holdS
        default: raw = set.durationS ?? reps.map { Double($0 * secondsPerRep) }
        }
        return max(minWorkS, Int(safely: (raw ?? Double(fallbackWorkS)).rounded()) ?? fallbackWorkS)
    }

    static func build(_ doc: TemplateDoc, lookup: (String) -> GuidedExerciseInfo?) -> [GuidedStep] {
        var entries: [(itemIndex: Int, item: TemplateItem, info: GuidedExerciseInfo)] = []
        var flat = 0
        for block in doc.blocks {
            for item in block.items {
                if !item.sets.isEmpty, let info = lookup(item.exerciseId), isGuidable(info) {
                    entries.append((flat, item, info))
                }
                flat += 1
            }
        }
        guard let first = entries.first else { return [] }

        var steps = [GuidedStep(
            kind: .prepare, durationS: prepareS, itemIndex: first.itemIndex, setIndex: 0, side: nil,
            exerciseId: first.item.exerciseId, exerciseName: first.info.name, trackingType: first.info.trackingType,
            targetReps: nil, nextName: first.info.name, setCount: first.item.sets.count)]

        for (e, entry) in entries.enumerated() {
            let tracking = entry.info.trackingType
            let perSide = tracking == "hold_per_side" || tracking == "reps_per_side"
            let repBased = tracking == "reps_per_side" || tracking == "bodyweight_reps"
            let count = entry.item.sets.count

            for (s, set) in entry.item.sets.enumerated() {
                let reps = repBased ? (set.repsMax ?? set.repsMin) : nil
                let seconds = workSeconds(set, trackingType: tracking, reps: reps)
                func work(_ side: GuidedSide?) -> GuidedStep {
                    GuidedStep(kind: .work, durationS: seconds, itemIndex: entry.itemIndex, setIndex: s, side: side,
                               exerciseId: entry.item.exerciseId, exerciseName: entry.info.name, trackingType: tracking,
                               targetReps: reps, nextName: nil, setCount: count)
                }
                if perSide {
                    steps.append(work(.left))
                    steps.append(GuidedStep(kind: .switchSides, durationS: switchS, itemIndex: entry.itemIndex, setIndex: s,
                                            side: nil, exerciseId: entry.item.exerciseId, exerciseName: entry.info.name,
                                            trackingType: tracking, targetReps: nil, nextName: entry.info.name, setCount: count))
                    steps.append(work(.right))
                } else {
                    steps.append(work(nil))
                }

                let lastSet = s == count - 1
                if lastSet && e == entries.count - 1 { continue }
                let next = lastSet ? entries[e + 1] : entry
                steps.append(GuidedStep(
                    kind: .transition, durationS: transitionSeconds(entry.item.restS), itemIndex: next.itemIndex,
                    setIndex: lastSet ? 0 : s + 1, side: nil, exerciseId: next.item.exerciseId,
                    exerciseName: next.info.name, trackingType: next.info.trackingType, targetReps: nil,
                    nextName: next.info.name, setCount: next.item.sets.count))
            }
        }
        return steps
    }
}
