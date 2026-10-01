import Foundation
import SwiftData

/// Editable custom exercise.
struct ExerciseDraft: Equatable {
    var name = ""
    var category: ExerciseCategory = .strength
    /// Empty = bodyweight.
    var equipment: Set<String> = []
    var trackingType: TrackingType = .weightReps
    /// muscle_id → role. Absent means "not worked".
    var roles: [String: MuscleRole] = [:]
    var instructions = ""
    var bwFactor: Double?
    var straightArm = false
    var eccentricHeavy = false

    init(name: String = "") { self.name = name }

    init(exercise e: Exercise) {
        name = e.name
        category = e.categoryKind
        equipment = Set(e.equipment)
        trackingType = e.tracking
        roles = Dictionary(e.muscles.map { ($0.muscleId, $0.role) }, uniquingKeysWith: { a, _ in a })
        instructions = e.instructions.joined(separator: "\n")
        bwFactor = e.bwFactor
        straightArm = e.straightArm
        eccentricHeavy = e.eccentricHeavy
    }

    /// nil when saveable.
    var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a name." }
        if !roles.values.contains(.primary) { return "Pick at least one primary muscle." }
        return nil
    }

    var muscles: [ExerciseMuscle] {
        roles.map { ExerciseMuscle(muscleId: $0.key, role: $0.value) }
            .sorted { ($0.role == .primary ? 0 : 1, $0.muscleId) < ($1.role == .primary ? 0 : 1, $1.muscleId) }
    }

    /// Creates a new custom exercise (UUIDv7 id) or updates `existing`. Marks it for sync.
    @MainActor
    @discardableResult
    func save(into existing: Exercise?, userId: UUID, in context: ModelContext, now: Date = .now) throws -> Exercise {
        let ex = existing ?? {
            let e = Exercise(id: UUIDv7.string(at: now), userId: userId.wireString, name: name, source: "custom",
                             createdAt: now, updatedAt: now)
            context.insert(e)
            return e
        }()
        ex.name = name.trimmingCharacters(in: .whitespaces)
        ex.category = category.rawValue
        ex.equipment = equipment.sorted()
        ex.trackingType = trackingType.rawValue
        ex.muscles = muscles
        ex.instructions = instructions.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        ex.bwFactor = trackingType == .bodyweightReps ? (bwFactor ?? 1.0) : bwFactor
        ex.straightArm = straightArm
        ex.eccentricHeavy = eccentricHeavy
        ex.touch(at: now)
        try context.save()
        return ex
    }
}
