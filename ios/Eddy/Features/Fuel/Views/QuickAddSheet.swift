import SwiftUI

struct QuickAddSheet: View {
    let onAdd: (Double, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var proteinText = ""
    @State private var note = ""
    @FocusState private var focused: Bool

    private var protein: Double? {
        DecimalInput.parse(proteinText).flatMap { $0 > 0 && $0 <= 500 ? $0 : nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Protein") {
                    HStack {
                        TextField("0", text: $proteinText)
                            .keyboardType(.decimalPad)
                            .focused($focused)
                            .font(.title2.monospacedDigit())
                            .accessibilityIdentifier("quick-add-protein")
                        Text("g").foregroundStyle(.secondary)
                    }
                }
                Section("Label (optional)") {
                    TextField("e.g. Protein shake", text: $note)
                }
            }
            .navigationTitle("Quick add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let protein else { return }
                        onAdd(protein, note)
                        dismiss()
                    }
                    .disabled(protein == nil)
                    .accessibilityIdentifier("quick-add-confirm")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }
}
