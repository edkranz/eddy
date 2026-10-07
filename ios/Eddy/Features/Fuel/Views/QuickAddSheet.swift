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
                EddyListSection("Protein") {
                    HStack {
                        TextField("0", text: $proteinText)
                            .keyboardType(.decimalPad)
                            .focused($focused)
                            .font(.eddy(.title))
                            .accessibilityIdentifier("quick-add-protein")
                        Text("g").foregroundStyle(.ink2)
                    }
                }
                EddyListSection("Label") {
                    TextField("e.g. Protein shake", text: $note)
                }
            }
            .eddyForm()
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
