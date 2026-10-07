import SwiftData
import SwiftUI

struct AddMeasurementSheet: View {
    let imperial: Bool
    var onSaved: () -> Void
    @State private var kind: MeasurementKind
    @State private var text = ""
    @State private var at = Date.now
    @State private var errorMessage: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(kind: MeasurementKind, imperial: Bool, onSaved: @escaping () -> Void) {
        self.imperial = imperial
        self.onSaved = onSaved
        _kind = State(initialValue: kind)
    }

    var body: some View {
        NavigationStack {
            List {
                EddyListSection {
                    Picker("Measurement", selection: $kind) {
                        ForEach(MeasurementKind.allCases) { Text($0.title).tag($0) }
                    }
                    HStack {
                        TextField("Value", text: $text)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel("\(kind.title) in \(MeasureUnits.displayUnit(kind.dimension, imperial: imperial))")
                        Text(MeasureUnits.displayUnit(kind.dimension, imperial: imperial))
                            .foregroundStyle(.ink2)
                    }
                    DatePicker("Date", selection: $at, in: ...Date.now)
                    if let errorMessage {
                        EddyWarning(errorMessage, style: .caption)
                    }
                }
            }
            .eddyForm()
            .navigationTitle("Add measurement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(MeasureUnits.parse(text) == nil)
                        .eddyBarKey(.primary)
                }.eddyBarKeys()
            }
        }
    }

    private func save() {
        do {
            try MeasurementStore.add(kind: kind, text: text, imperial: imperial, at: at, in: context)
            onSaved()
            dismiss()
        } catch let error as MeasurementError {
            errorMessage = error.message(for: kind)
        } catch {
            errorMessage = "Couldn't save. \(error.localizedDescription)"
        }
    }
}
