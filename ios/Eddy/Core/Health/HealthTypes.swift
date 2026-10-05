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
    /// Where the workout came from, for the server's cross-source de-duplication (v1.1 §2).
    var meta: ActivityMeta? = nil
}

/// `activities.meta` (v1.1 §2): the HealthKit source and device of a workout. The server ranks sources with it
/// (Apple Watch, then the Strava app's write-back, then others) when two sources record the same session.
struct ActivityMeta: Sendable, Equatable {
    var sourceBundleId: String?
    var sourceName: String?
    var deviceName: String?
    var deviceModel: String?
    var productType: String?

    /// The wire object; nil fields are left out.
    var jsonValue: JSONValue {
        var o: [String: JSONValue] = [:]
        let fields: [(String, String?)] = [
            ("source_bundle_id", sourceBundleId), ("source_name", sourceName), ("device_name", deviceName),
            ("device_model", deviceModel), ("product_type", productType),
        ]
        for (key, value) in fields { if let value { o[key] = .string(value) } }
        return .object(o)
    }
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
