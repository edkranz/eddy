import Foundation
import SwiftData

@MainActor
final class GuidedExerciseLookup {
    private let context: ModelContext
    private var cache: [String: GuidedExerciseInfo?] = [:]

    init(context: ModelContext) { self.context = context }

    func info(for id: String) -> GuidedExerciseInfo? {
        if let hit = cache[id] { return hit }
        let exercise = (try? Exercise.find(id: id, in: context)) ?? nil
        let info = exercise.map {
            GuidedExerciseInfo(name: $0.name, category: $0.category, trackingType: $0.trackingType)
        }
        cache[id] = info
        return info
    }
}
