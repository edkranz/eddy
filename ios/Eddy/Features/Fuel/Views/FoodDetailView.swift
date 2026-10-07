import SwiftUI

struct FoodDetailView: View {
    let item: FoodItem
    let onLog: (Double) throws -> Void
    @State private var portion: FoodPortion
    @State private var errorText: String?

    init(item: FoodItem, onLog: @escaping (Double) throws -> Void) {
        self.item = item
        self.onLog = onLog
        _portion = State(initialValue: .initial(for: item))
    }

    var body: some View {
        List {
            EddyListSection {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.eddy(.headline))
                    if let brand = item.brand { Text(brand).foregroundStyle(.ink2) }
                    Text("\(item.proteinLabel) · \(item.sourceLabel)").font(.eddy(.caption)).foregroundStyle(.ink2)
                }
            }
            EddyListSection("Amount") {
                Picker("Portion", selection: $portion.unit) {
                    ForEach(item.servings.indices, id: \.self) { index in
                        Text("\(item.servings[index].label) (\(DecimalInput.format(item.servings[index].grams)) g)")
                            .tag(FoodPortion.Unit.serving(index))
                    }
                    Text("Grams").tag(FoodPortion.Unit.grams)
                }
                switch portion.unit {
                case .serving:
                    Stepper(value: $portion.count, in: 0.5...20, step: 0.5) {
                        Text("\(DecimalInput.format(portion.count)) × serving")
                    }
                case .grams:
                    HStack {
                        TextField("100", text: $portion.gramsText)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("food-grams")
                        Text("g").foregroundStyle(.ink2)
                    }
                }
            }
            EddyListSection {
                LabeledContent("Protein", value: portion.protein(for: item).map { "\(DecimalInput.format($0)) g" } ?? "–")
                    .font(.eddy(.title, weight: .bold))
            }
            if let errorText {
                EddyListSection { EddyWarning(errorText, style: .caption) }
            }
        }
        .eddyForm()
        .navigationTitle("Log food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Log") {
                    guard let grams = portion.grams(for: item) else { return }
                    do {
                        try onLog(grams)
                    } catch let error as FuelError {
                        errorText = error.message
                    } catch {
                        errorText = "Couldn’t save: \(error.localizedDescription)"
                    }
                }
                .disabled(portion.grams(for: item) == nil)
                .accessibilityIdentifier("food-log-confirm")
                .eddyBarKey(.primary)
            }.eddyBarKeys()
        }
    }
}
