import SwiftUI

struct EditLogSheet: View {
    let log: FoodLog
    let onSaveGrams: (Double) -> Void
    let onSaveProtein: (Double) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @State private var text: String

    init(log: FoodLog, onSaveGrams: @escaping (Double) -> Void, onSaveProtein: @escaping (Double) -> Void,
         onDelete: @escaping () -> Void) {
        self.log = log
        self.onSaveGrams = onSaveGrams
        self.onSaveProtein = onSaveProtein
        self.onDelete = onDelete
        _text = State(initialValue: NumberText.short(log.grams ?? log.proteinG, maxFractionDigits: 1))
    }

    private var editsGrams: Bool { log.grams != nil }
    private var value: Double? { DecimalInput.parse(text).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection(log.displayTitle) {
                    HStack {
                        TextField("0", text: $text)
                            .keyboardType(.decimalPad)
                            .font(.eddy(.title))
                        Text(editsGrams ? "g eaten" : "g protein").foregroundStyle(.ink2)
                    }
                    if editsGrams, let value, let grams = log.grams, grams > 0 {
                        Text("≈ \(NumberText.short(ProteinMath.round1(log.proteinG * value / grams), maxFractionDigits: 1)) g protein")
                            .foregroundStyle(.ink2)
                    }
                    LabeledContent("Logged", value: log.at.eddyDateTime(in: app.timeZone))
                }
                EddyListSection {
                    Button("Delete entry", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                    .foregroundStyle(.ink)
                }
            }
            .eddyForm()
            .navigationTitle("Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                EddyCancelItem { dismiss() }
                EddyConfirmItem(isEnabled: value != nil) {
                    guard let value else { return }
                    if editsGrams { onSaveGrams(value) } else { onSaveProtein(value) }
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium])
    }
}
