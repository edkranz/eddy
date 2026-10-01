import SwiftUI

struct FoodRow: View {
    let item: FoodItem

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.name).lineLimit(2)
            HStack(spacing: 6) {
                if let brand = item.brand { Text(brand).lineLimit(1) }
                Text(item.proteinLabel)
                Spacer(minLength: 0)
                Text(item.sourceLabel)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
