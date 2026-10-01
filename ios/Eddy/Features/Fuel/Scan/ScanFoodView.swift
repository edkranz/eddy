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
                .navigationTitle("Scan barcode")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", action: onDone) }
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
                    ContentUnavailableView("Camera scanning unavailable", systemImage: "barcode.viewfinder",
                                           description: Text("This device can’t scan barcodes, or camera access is off. Type the barcode instead."))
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
            ContentUnavailableView {
                Label("Not found", systemImage: "questionmark.circle")
            } description: {
                Text("No product with barcode \(code) in Open Food Facts or USDA.")
            } actions: {
                Button("Add as custom food") { customPrefill = BarcodePrefill(id: code) }
                Button("Scan again") { phase = .scanning }
            }
        case .failed(let code, let message):
            ContentUnavailableView {
                Label("Lookup failed", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await lookup(code) } }
                Button("Add as custom food") { customPrefill = BarcodePrefill(id: code) }
            }
        }
    }

    private var manualEntry: some View {
        HStack {
            TextField("Type barcode", text: $manualCode)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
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
