import Foundation

/// `activities.type` values.
enum ImportedActivityType: String, CaseIterable, Sendable {
    case run, walk, cycle, swim, yoga, flexibility, other
}

/// A HealthKit workout reduced to what Eddy stores. Distances and elevation in metres; HR in bpm.
struct HealthWorkout: Sendable, Equatable {
    var uuid: UUID
    var type: ImportedActivityType
    var start: Date
    var end: Date
    var distanceM: Double?
    var hrAvg: Double?
    var hrMax: Double?
    var ascentM: Double?
    var descentM: Double?
}

/// One anchored-query delivery. `newAnchor` is an archived HKQueryAnchor, opaque to callers.
struct HealthWorkoutBatch: Sendable {
    var added: [HealthWorkout]
    var deleted: [UUID]
    var newAnchor: Data?
}

struct HealthBodyMassSample: Sendable, Equatable {
    var uuid: UUID
    var kg: Double
    var at: Date
}

struct HealthBodyMassBatch: Sendable {
    var added: [HealthBodyMassSample]
    var deleted: [UUID]
    var newAnchor: Data?
}

struct HealthProfile: Sendable, Equatable {
    var birthYear: Int?
    /// "male", "female" or nil.
    var sex: String?
}

enum EddyWorkoutKind: String, Sendable, Equatable {
    case traditionalStrength, functionalStrength, flexibility
}

struct HealthWorkoutToSave: Sendable, Equatable {
    var eddyWorkoutId: UUID
    var kind: EddyWorkoutKind
    var start: Date
    var end: Date
}
