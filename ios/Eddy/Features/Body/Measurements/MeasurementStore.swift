import Foundation
import SwiftData

enum MeasurementError: Error, Equatable {
    case invalidNumber
    case implausible

    func message(for kind: MeasurementKind) -> String {
        switch self {
        case .invalidNumber: return "Enter a number."
        case .implausible: return "That doesn't look like a real \(kind.title.lowercased()) value. Check the number and units."
        }
    }
}

@MainActor
enum MeasurementStore {
    /// Parses `text` in the user's units, validates, and stores it metric (kg, cm or %).
    @discardableResult
    static func add(kind: MeasurementKind, text: String, imperial: Bool, at: Date, in context: ModelContext) throws -> BodyMeasurement {
        guard let display = MeasureUnits.parse(text) else { throw MeasurementError.invalidNumber }
        let stored = MeasureUnits.toStorage(display, kind.dimension, imperial: imperial)
        guard MeasureUnits.isPlausible(stored: stored, kind.dimension) else { throw MeasurementError.implausible }
        let measurement = BodyMeasurement(id: UUIDv7.make(), kind: kind.rawValue, value: stored,
                                          unit: MeasureUnits.storageUnit(kind.dimension), at: at)
        context.insert(measurement)
        try context.save()
        return measurement
    }

    static func delete(_ measurement: BodyMeasurement, in context: ModelContext) throws {
        measurement.markDeleted()
        try context.save()
    }

    static func series(_ kind: MeasurementKind, in context: ModelContext) throws -> [BodyMeasurement] {
        let raw = kind.rawValue
        return try context.fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.kind == raw && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.at)]))
    }
}
