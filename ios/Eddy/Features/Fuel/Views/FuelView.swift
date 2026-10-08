import SwiftData
import SwiftUI

enum FuelSheet: Identifiable {
    case quickAdd, search, scan, saveMeal
    case edit(FoodLog)

    var id: String {
        switch self {
        case .quickAdd: "quickAdd"
        case .search: "search"
        case .scan: "scan"
        case .saveMeal: "saveMeal"
        case .edit(let log): "edit-\(log.id.uuidString)"
        }
    }
}

struct FuelView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var app
    @Query private var logs: [FoodLog]
    @Query(filter: #Predicate<SavedMeal> { $0.deletedAt == nil }, sort: \SavedMeal.name) private var meals: [SavedMeal]
    @Query private var settings: [UserSettings]
    @Query(BodyMeasurement.latestWeight)   // only `first` is read: one row, not every weigh-in
    private var weights: [BodyMeasurement]
    @State private var sheet: FuelSheet?
    @State private var errorMessage: String?
    /// Same height for every tile icon (SF Symbols differ), scaled with Dynamic Type.
    @ScaledMetric(relativeTo: .title3) private var iconHeight: CGFloat = 24

    init() {
        let since = QueryWindow.since(daysBefore: 9)   // the same query on every redraw
        _logs = Query(filter: #Predicate<FoodLog> { $0.deletedAt == nil && $0.at >= since },
                      sort: \FoodLog.at, order: .reverse)
    }

    private var store: FuelStore { app.fuelStore(context) }
    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }
    private var entries: [ProteinEntry] { logs.map { ProteinEntry(at: $0.at, proteinG: $0.proteinG) } }
    private var summary: ProteinSummaryValue {
        ProteinMath.summary(entries: entries, now: .now, timeZone: timeZone,
                            gPerKg: settings.first?.proteinGPerKg ?? ProteinMath.defaultGPerKg,
                            bodyweightKg: weights.first?.value)
    }
    private var todayLogs: [FoodLog] {
        let today = ProteinMath.dayKey(.now, timeZone)
        return logs.filter { ProteinMath.dayKey($0.at, timeZone) == today }
    }

    var body: some View {
        EddyTabStack {
            List {
                EddyListSection {
                    ProteinRingView(summary: summary, size: 160)
                        .frame(maxWidth: .infinity)
                    HStack(spacing: 12) {
                        actionButton("Add", systemImage: "plus", id: "fuel-quick-add") { sheet = .quickAdd }
                        actionButton("Search", systemImage: "magnifyingglass", id: "fuel-search") { sheet = .search }
                        actionButton("Scan", systemImage: "barcode.viewfinder", id: "fuel-scan") { sheet = .scan }
                    }
                    .padding(.bottom, 4)
                }

                if !meals.isEmpty {
                    EddyListSection("Saved meals") { mealsRow }
                }

                EddyListSection {
                    if todayLogs.isEmpty {
                        Text("Nothing logged today.").foregroundStyle(.ink2)
                    }
                    ForEach(todayLogs) { log in
                        Button { sheet = .edit(log) } label: { logRow(log) }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { perform { try store.delete(log) } } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .eddySwipeTint()
                                Button { sheet = .edit(log) } label: { Label("Edit", systemImage: "pencil") }
                                    .eddySwipeTint()
                            }
                    }
                } header: {
                    // The card's title row, with its action on the right (as on Today's cards).
                    HStack(alignment: .firstTextBaseline) {
                        Text("Today").eddyText(.label).foregroundStyle(.ink2).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !todayLogs.isEmpty {
                            Button("Save as meal") { sheet = .saveMeal }
                                .eddyText(.label)
                                .foregroundStyle(.ink)
                                .underline()
                                // Plain: the title row is a List row, and only the words should take the tap.
                                .buttonStyle(.plain)
                        }
                    }
                }

                EddyListSection {
                    ProteinWeekChart(days: ProteinMath.lastDays(7, entries: entries, now: .now, timeZone: timeZone),
                                     targetG: summary.targetG)
                } header: {
                    // The target's value on the right of the title row, clear of the plot.
                    HStack(alignment: .firstTextBaseline) {
                        Text("Last 7 days").eddyText(.label).foregroundStyle(.ink2).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if let target = summary.targetG { ProteinTargetKey(targetG: target) }
                    }
                }
            }
            .eddyList()
            .scrollsToTopOnTabReselect()
            .navigationTitle("Fuel")
            .settingsToolbar()
            .sheet(item: $sheet) { sheetContent($0).presentationBackground(.paper) }
            .alert("Couldn’t save", isPresented: Binding(get: { errorMessage != nil },
                                                          set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func actionButton(_ title: String, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        // Icon over a one-word title: three equal tiles that never wrap mid-word.
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.eddyIcon(size: 18)).frame(height: iconHeight)
                Text(title).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
        }
        .buttonStyle(.eddySecondary)
        .accessibilityIdentifier(id)
    }

    private var mealsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(meals) { meal in
                    Button { perform { _ = try store.logMeal(meal) } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meal.name).font(.eddy(.body, weight: .bold)).lineLimit(1)
                            Text("\(DecimalInput.format(meal.totalProteinG)) g").font(.eddy(.caption)).foregroundStyle(.ink2)
                        }
                        .padding(10)
                    }
                    .buttonStyle(EddyTileKeyStyle())
                    .padding(.vertical, 4)
                    .contextMenu {
                        Button("Delete meal", role: .destructive) { perform { try store.deleteMeal(meal) } }.eddyMenuTint()
                    }
                }
            }
        }
    }

    private func logRow(_ log: FoodLog) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(log.displayTitle).lineLimit(1)
                Text(log.at.formatted(date: .omitted, time: .shortened) + (log.grams.map { " · \(DecimalInput.format($0)) g" } ?? ""))
                    .font(.eddy(.caption))
                    .foregroundStyle(.ink2)
            }
            Spacer()
            Text("\(DecimalInput.format(log.proteinG)) g").monospacedDigit().bold()
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func sheetContent(_ sheet: FuelSheet) -> some View {
        switch sheet {
        case .quickAdd:
            QuickAddSheet { protein, note in perform { _ = try store.quickAdd(proteinG: protein, note: note) } }
        case .search:
            FoodSearchView(store: store, api: app.foodsAPI) { self.sheet = nil }
        case .scan:
            ScanFoodView(store: store, api: app.foodsAPI) { self.sheet = nil }
        case .saveMeal:
            SaveMealSheet(logs: todayLogs) { name, chosen in _ = try store.saveMeal(name: name, from: chosen) }
        case .edit(let log):
            EditLogSheet(log: log,
                         onSaveGrams: { grams in perform { try store.update(log, grams: grams) } },
                         onSaveProtein: { protein in perform { try store.update(log, proteinG: protein) } },
                         onDelete: { perform { try store.delete(log) } })
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch let error as FuelError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
