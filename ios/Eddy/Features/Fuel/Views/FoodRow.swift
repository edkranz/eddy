import SwiftUI

struct FoodRow: View {
    let item: FoodItem

    var body: some View {
        EddyRow(item.name, details: [[item.brand, item.proteinLabel].compactMap { $0 }.joined(separator: " · ")]) {
            EddyStatusTag(text: item.sourceLabel, outlined: true)
        }
    }
}
