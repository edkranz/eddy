import Foundation
import SwiftData

/// Minimal exercise facts needed to score substitutes.
struct ExerciseFacts: Equatable, Sendable {
    var id: String
    var name: String
    var category: String
    var equipment: [String]
    /// Other equipment sets that do the exercise instead (`Exercise.equipmentAlternatives`).
    var equipmentAlternatives: [[String]] = []
    var primary: Set<String>
    var secondary: Set<String>

    init(id: String, name: String, category: String, equipment: [String], equipmentAlternatives: [[String]] = [],
         primary: Set<String>, secondary: Set<String>) {
        self.id = id; self.name = name; self.category = category; self.equipment = equipment
        self.equipmentAlternatives = equipmentAlternatives
        self.primary = primary; self.secondary = secondary
    }

    init(_ e: Exercise) {
        self.init(id: e.id, name: e.name, category: e.category, equipment: e.equipment,
                  equipmentAlternatives: e.equipmentAlternatives,
                  primary: Set(e.primaryMuscleIds), secondary: Set(e.secondaryMuscleIds))
    }

    /// Same rule as `Exercise.isDoable(with:)`.
    func isDoable(with available: Set<String>) -> Bool {
        EquipmentCatalog.isDoable(equipment: equipment, alternatives: equipmentAlternatives, available: available)
    }
}

enum SubstituteFinder {
    /// Offline fallback for GET /v1/exercises/:id/substitutes: same primary muscles, doable with the available
    /// equipment (an alternative set counts), never an exercise in `avoided` (`user_exercise_settings.preference`).
    /// score = Jaccard(primary) + 0.5 × Jaccard(secondary) + 0.1 if same category.
    static func local(for target: ExerciseFacts, candidates: [ExerciseFacts],
                      availableEquipment: Set<String>?, avoided: Set<String> = [], limit: Int = 10) -> [SubstituteDTO] {
        func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
            let union = a.union(b)
            return union.isEmpty ? 0 : Double(a.intersection(b).count) / Double(union.count)
        }
        func available(_ c: ExerciseFacts) -> Bool {
            guard let availableEquipment else { return true }
            return c.isDoable(with: availableEquipment)
        }
        var scored: [SubstituteDTO] = []
        for c in candidates where c.id != target.id && !avoided.contains(c.id) && !c.primary.isDisjoint(with: target.primary) && available(c) {
            var score = jaccard(c.primary, target.primary)
            score += 0.5 * jaccard(c.secondary, target.secondary)
            if c.category == target.category { score += 0.1 }
            scored.append(SubstituteDTO(exerciseId: c.id, name: c.name, score: (score * 1000).rounded() / 1000))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }
        return Array(scored.prefix(limit))
    }
}

/// Server substitutes first; local muscle matching when offline or on any error.
@MainActor
struct SubstitutesService {
    let api: (any SubstitutesAPI)?
    let context: ModelContext

    func substitutes(for exerciseId: String, profileId: UUID?) async -> (items: [SubstituteDTO], offline: Bool) {
        if let api, let remote = try? await api.substitutes(exerciseId: exerciseId, profileId: profileId) {
            // The server skips avoided exercises too, but this phone may have a newer "avoid" than the server's copy.
            let avoided = ExerciseSettingsStore.avoidedIds(in: context)
            return (remote.filter { !avoided.contains($0.exerciseId) }, false)
        }
        return ((try? localSubstitutes(for: exerciseId, profileId: profileId)) ?? [], true)
    }

    func localSubstitutes(for exerciseId: String, profileId: UUID?) throws -> [SubstituteDTO] {
        guard let target = try Exercise.find(id: exerciseId, in: context) else { return [] }
        let all = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.deletedAt == nil }))
        let equipment = try profileId.flatMap { try EquipmentProfile.find(id: $0, in: context) }.map { Set($0.equipment) }
        return SubstituteFinder.local(for: ExerciseFacts(target), candidates: all.map(ExerciseFacts.init),
                                      availableEquipment: equipment, avoided: ExerciseSettingsStore.avoidedIds(in: context))
    }
}
