import SwiftUI

struct FoodRow: View {
    let item: FoodItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name).eddyText(.body, weight: .semibold).lineLimit(2)
            HStack(spacing: 6) {
                if let brand = item.brand { Text(brand).lineLimit(1) }
                Text(item.proteinLabel)
                Spacer(minLength: 0)
                EddyStatusTag(text: item.sourceLabel, outlined: true)
            }
            .font(.eddy(.caption))
            .foregroundStyle(.ink2)
        }
    }
}
