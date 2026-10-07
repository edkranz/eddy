import SwiftUI

struct ScanFoodView: View {
    let store: FuelStore
    let api: any FoodsAPI
    let onDone: () -> Void

    enum Phase: Equatable {
        case scanning
        case looking(String)
        case found(FoodItem)
        case notFound(String)
        case failed(String, String)
    }

    struct BarcodePrefill: Identifiable {
        let id: String
    }

    @State private var phase: Phase = .scanning
    @State private var manualCode = ""
    @State private var customPrefill: BarcodePrefill?

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .eddyScreen()
                .navigationTitle("Scan barcode")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", action: onDone).eddyBarKey() }.eddyBarKeys()
                }
                .sheet(item: $customPrefill) { prefill in
                    CustomFoodEditor(existing: nil, prefillBarcode: prefill.id) { draft in
                        let food = try store.saveCustomFood(nil, draft: draft)
                        phase = .found(FoodItem(custom: food))
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .scanning:
            VStack(spacing: 0) {
                if BarcodeScannerView.isAvailable {
                    BarcodeScannerView { code in Task { await lookup(code) } }
                } else {
                    EddyEmptyState(title: "Camera scanning unavailable", systemImage: "barcode.viewfinder",
                                   message: "Can’t scan here. Type the barcode instead.")
                }
                manualEntry
            }
        case .looking(let code):
            ProgressView("Looking up \(code)…")
        case .found(let item):
            FoodDetailView(item: item) { grams in
                try store.log(item, grams: grams)
                onDone()
            }
        case .notFound(let code):
            VStack(spacing: 12) {
                EddyEmptyState(title: "Not found", systemImage: "questionmark.circle", message: "No match for \(code).")
                    .fixedSize(horizontal: false, vertical: true)
                EddyButton("Add as custom food") { customPrefill = BarcodePrefill(id: code) }
                EddyButton("Scan again", kind: .secondary) { phase = .scanning }
            }
            .padding(EddyLayout.gutter)
        case .failed(let code, let message):
            VStack(spacing: 12) {
                EddyEmptyState(title: "Lookup failed", systemImage: "wifi.exclamationmark", message: message)
                    .fixedSize(horizontal: false, vertical: true)
                EddyButton("Try again") { Task { await lookup(code) } }
                EddyButton("Add as custom food", kind: .secondary) { customPrefill = BarcodePrefill(id: code) }
            }
            .padding(EddyLayout.gutter)
        }
    }

    private var manualEntry: some View {
        HStack {
            // Grey Ledger input: `data` type over a 1 pt underline, no rounded box.
            TextField("Type barcode", text: $manualCode, prompt: Text("Type barcode").foregroundStyle(.ink2))
                .keyboardType(.numberPad)
                .textFieldStyle(.plain)
                .font(.eddy(.data))
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(.ink2).frame(height: 1) }
                .accessibilityIdentifier("manual-barcode")
            Button("Look up") { Task { await lookup(manualCode) } }
                .disabled(BarcodeNormalizer.normalize(manualCode) == nil)
        }
        .padding()
    }

    private func lookup(_ code: String) async {
        phase = .looking(code)
        switch await BarcodeLookup(catalog: store.catalog, api: api).lookup(code) {
        case .found(let item): phase = .found(item)
        case .notFound(let code): phase = .notFound(code)
        case .failed(let code, let message): phase = .failed(code, message)
        case .invalid: phase = .scanning
        }
    }
}
