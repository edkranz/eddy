import HealthKit

extension ImportedActivityType {
    /// nil for strength workouts: Eddy logs those itself (and other apps such as Hevy write them to Health too).
    init?(hk: HKWorkoutActivityType) {
        switch hk {
        case .running: self = .run
        case .walking, .hiking: self = .walk
        case .cycling, .handCycling: self = .cycle
        case .swimming: self = .swim
        case .yoga: self = .yoga
        case .flexibility, .pilates, .mindAndBody, .cooldown: self = .flexibility
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: return nil
        default: self = .other
        }
    }
}

extension EddyWorkoutKind {
    var hkActivityType: HKWorkoutActivityType {
        switch self {
        case .traditionalStrength: .traditionalStrengthTraining
        case .functionalStrength: .functionalStrengthTraining
        case .flexibility: .flexibility
        }
    }
}
