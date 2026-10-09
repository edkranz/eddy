import SwiftUI

struct FoodRow: View {
    let item: FoodItem

    var body: some View {
        EddyRow(item.name) {
            HStack(spacing: 6) {
                if let brand = item.brand { Text(brand).lineLimit(1) }
                Text(item.proteinLabel)
            }
        } trailing: {
            EddyStatusTag(text: item.sourceLabel, outlined: true)
        }
    }
}
