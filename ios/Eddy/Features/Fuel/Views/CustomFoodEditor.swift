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
            List {
                EddyListSection("Food") {
                    TextField("Name", text: $draft.name)
                    TextField("Brand (optional)", text: $draft.brand)
                    TextField("Barcode (optional)", text: $draft.barcode).keyboardType(.numberPad)
                }
                EddyListSection("Serving (optional)") {
                    TextField("Label, e.g. 1 bar", text: $draft.servingLabel)
                    HStack {
                        TextField("Grams", text: $draft.servingGramsText).keyboardType(.decimalPad)
                        Text("g").foregroundStyle(.ink2)
                    }
                }
                EddyListSection {
                    Toggle("Protein is per serving", isOn: $draft.perServing)
                    HStack {
                        TextField("Protein", text: $draft.proteinText).keyboardType(.decimalPad)
                        Text(draft.perServing ? "g per serving" : "g per 100 g").foregroundStyle(.ink2)
                    }
                } header: {
                    EddyListHeader("Protein")
                } footer: {
                    Text("From the nutrition panel.")
                }
                if let errorText {
                    EddyListSection { EddyWarning(errorText, style: .caption) }
                }
            }
            .eddyForm()
            .navigationTitle(existing == nil ? "New food" : "Edit food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.eddyBarKey() }.eddyBarKeys()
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
                        .eddyBarKey(.primary)
                }.eddyBarKeys()
            }
        }
    }
}
