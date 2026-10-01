import Foundation

enum MeasurementKind: String, CaseIterable, Identifiable, Sendable {
    case weight
    case bodyFat = "body_fat"
    case waist, chest, hips, neck, arm, thigh, calf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weight: return "Body weight"
        case .bodyFat: return "Body fat"
        case .waist: return "Waist"
        case .chest: return "Chest"
        case .hips: return "Hips"
        case .neck: return "Neck"
        case .arm: return "Arm"
        case .thigh: return "Thigh"
        case .calf: return "Calf"
        }
    }

    var dimension: MeasureUnits.Dimension {
        switch self {
        case .weight: return .mass
        case .bodyFat: return .percent
        default: return .length
        }
    }
}
