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
                EddyRow(item.name, subtitle: item.brand, details: ["\(item.proteinLabel) · \(item.sourceLabel)"])
            }
            EddyListSection("Amount") {
                Picker("Portion", selection: $portion.unit) {
                    ForEach(item.servings.indices, id: \.self) { index in
                        Text("\(item.servings[index].label) (\(NumberText.short(item.servings[index].grams, maxFractionDigits: 1)) g)")
                            .tag(FoodPortion.Unit.serving(index))
                    }
                    Text("Grams").tag(FoodPortion.Unit.grams)
                }
                switch portion.unit {
                case .serving:
                    Stepper(value: $portion.count, in: 0.5...20, step: 0.5) {
                        Text("\(NumberText.short(portion.count, maxFractionDigits: 1)) × serving")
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
                LabeledContent("Protein", value: portion.protein(for: item).map { "\(NumberText.short($0, maxFractionDigits: 1)) g" } ?? "–")
                    .font(.eddy(.title, weight: .bold))
            }
            if let errorText {
                EddyListSection { EddyWarning(errorText, style: .caption) }
            }
        }
        .eddyForm()
        .navigationTitle("Log food")
        .diagnosticsScreen("Log food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EddyConfirmItem("Log", identifier: "food-log-confirm", isEnabled: portion.grams(for: item) != nil) {
                guard let grams = portion.grams(for: item) else { return }
                do {
                    try onLog(grams)
                } catch let error as FuelError {
                    errorText = error.message
                } catch {
                    errorText = "Couldn’t save: \(error.localizedDescription)"
                }
            }
        }
    }
}
