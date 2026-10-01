import SwiftUI

struct CustomFoodEditor: View {
    let existing: CustomFood?
    let onSave: (CustomFoodDraft) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CustomFoodDraft
    @State private var errorText: String?

    init(existing: CustomFood?, prefillBarcode: String?, onSave: @escaping (CustomFoodDraft) throws -> Void) {
        self.existing = existing
        self.onSave = onSave
        var initial = existing.map(CustomFoodDraft.init(food:)) ?? CustomFoodDraft()
        if let prefillBarcode { initial.barcode = prefillBarcode }
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Food") {
                    TextField("Name", text: $draft.name)
                    TextField("Brand (optional)", text: $draft.brand)
                    TextField("Barcode (optional)", text: $draft.barcode).keyboardType(.numberPad)
                }
                Section("Serving (optional)") {
                    TextField("Label, e.g. 1 bar", text: $draft.servingLabel)
                    HStack {
                        TextField("Grams", text: $draft.servingGramsText).keyboardType(.decimalPad)
                        Text("g").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle("Protein is per serving", isOn: $draft.perServing)
                    HStack {
                        TextField("Protein", text: $draft.proteinText).keyboardType(.decimalPad)
                        Text(draft.perServing ? "g per serving" : "g per 100 g").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Protein")
                } footer: {
                    Text("Copy the protein figure from the nutrition information panel.")
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red) }
                }
            }
            .navigationTitle(existing == nil ? "New food" : "Edit food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            _ = try draft.validate()
                            try onSave(draft)
                            dismiss()
                        } catch let error as FuelError {
                            errorText = error.message
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                }
            }
        }
    }
}
