import SwiftUI

struct FoodSearchView: View {
    let store: FuelStore
    let api: any FoodsAPI
    /// When a logged food is stamped: now, or the past day Fuel shows (spec §7 G).
    var logTime: () -> Date = { .now }
    let onDone: () -> Void

    enum OnlineState: Equatable {
        case idle, loading, done
        case failed(String)
    }

    @State private var query = ""
    @State private var local: [FoodItem] = []
    @State private var recent: [FoodItem] = []
    @State private var online: [FoodItem] = []
    @State private var onlineState: OnlineState = .idle
    @State private var showingCustomEditor = false
    @State private var path: [FoodItem] = []

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [FoodItem] { FoodSearchMerger.merge(local: local, online: online) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if trimmed.isEmpty {
                    EddyListSection("Recent & custom") {
                        if recent.isEmpty {
                            Text("Foods you log or create appear here.").foregroundStyle(.ink2)
                        }
                        ForEach(recent) { item in
                            NavigationLink(value: item) { FoodRow(item: item) }
                        }
                    }
                } else {
                    EddyListSection {
                        ForEach(results) { item in
                            NavigationLink(value: item) { FoodRow(item: item) }
                        }
                        onlineRow
                    }
                }
            }
            .eddyList()
            .navigationTitle("Add food")
            .diagnosticsScreen("Add food")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods")
            .onSubmit(of: .search) { Task { await searchOnline() } }
            .onChange(of: query) { runLocal() }
            .onAppear { recent = (try? store.catalog.recent()) ?? [] }
            .navigationDestination(for: FoodItem.self) { item in
                FoodDetailView(item: item) { grams in
                    try store.log(item, grams: grams, at: logTime())
                    onDone()
                }
            }
            .toolbar {
                EddyCancelItem("Close", action: onDone)
                EddyBarItem("New custom food", systemImage: "plus") { showingCustomEditor = true }
            }
            .eddySheet(isPresented: $showingCustomEditor) {
                CustomFoodEditor(existing: nil, prefillBarcode: nil) { draft in
                    let food = try store.saveCustomFood(nil, draft: draft)
                    path.append(FoodItem(custom: food))
                }
            }
        }
    }

    @ViewBuilder
    private var onlineRow: some View {
        switch onlineState {
        case .idle:
            Button { Task { await searchOnline() } } label: {
                Label("Search Open Food Facts & USDA", systemImage: "globe")
            }
            .disabled(FoodRanker.tokenize(trimmed).isEmpty)
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Searching online…").foregroundStyle(.ink2)
            }
        case .done:
            if online.isEmpty { EddyEmptyRow("No online results") }
        case .failed(let message):
            Label(message, systemImage: "wifi.exclamationmark").foregroundStyle(.ink2)
        }
    }

    private func runLocal() {
        online = []
        onlineState = .idle
        local = (try? store.catalog.search(trimmed)) ?? []
    }

    private func searchOnline() async {
        let q = trimmed
        guard !FoodRanker.tokenize(q).isEmpty else { return }
        onlineState = .loading
        do {
            let found = try await api.search(q)
            guard q == trimmed else { return }
            online = found
            onlineState = .done
        } catch {
            guard q == trimmed else { return }
            onlineState = .failed("Offline. Showing saved foods.")
        }
    }
}
