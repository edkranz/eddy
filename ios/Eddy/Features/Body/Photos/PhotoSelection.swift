import Foundation

enum PhotoPose: String, CaseIterable, Identifiable, Sendable {
    case front, side, back, other

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum PhotoSelection {
    /// Tapping a selected photo deselects it; selecting a third drops the oldest pick.
    static func toggle(_ id: UUID, in selection: [UUID]) -> [UUID] {
        if selection.contains(id) { return selection.filter { $0 != id } }
        return Array((selection + [id]).suffix(2))
    }

    static func ordered<T>(_ first: T, _ second: T, by date: KeyPath<T, Date>) -> (older: T, newer: T) {
        first[keyPath: date] <= second[keyPath: date] ? (first, second) : (second, first)
    }
}
