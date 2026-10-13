import SwiftUI

struct FoodRow: View {
    let item: FoodItem

    var body: some View {
        // A doubtful match says why, so a wrong food isn't logged unnoticed.
        EddyRow(item.name, details: [[item.brand, item.proteinLabel].compactMap { $0 }.joined(separator: " · ")]
                    + [item.confidence == .low ? item.warning.map { "Unlikely match: \($0)" } : nil].compactMap { $0 }) {
            EddyStatusTag(text: item.sourceLabel, outlined: true)
        }
    }
}
