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
    /// Spec §7 G: the day the log list shows, "YYYY-MM-DD" in the settings time zone; nil is today (so the screen rolls
    /// over at midnight).
    @State private var selectedDay: String?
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
    private var today: String { DayKey.string(.now, timeZone: timeZone) }
    private var day: String { selectedDay ?? today }
    /// When an entry added now is stamped: now on today, 12:00 local on a past day.
    private func entryTime() -> Date { FuelDay.entryTime(on: day, now: .now, timeZone: timeZone) }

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

                FuelDayContent(
                    day: day, today: today, timeZone: timeZone, targetG: summary.targetG,
                    onSelect: { picked in selectedDay = picked == today ? nil : picked },
                    onEdit: { sheet = .edit($0) },
                    onDelete: { log in perform { try store.delete(log) } },
                    onSaveMeal: { sheet = .saveMeal }
                )
            }
            .eddyList()
            .scrollsToTopOnTabReselect()
            .navigationTitle("Fuel")
            // Inline: the title stays pinned in the bar instead of scrolling up behind its items.
            .navigationBarTitleDisplayMode(.inline)
            .diagnosticsScreen("Fuel")
            .settingsToolbar()
            .eddySheet(item: $sheet) { sheetContent($0) }
            .eddyErrorAlert("Couldn’t save", message: $errorMessage)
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
                    Button { perform { _ = try store.logMeal(meal, at: entryTime()) } } label: {
                        EddyRow(meal.name, subtitle: "\(NumberText.short(meal.totalProteinG, maxFractionDigits: 1)) g")
                            .fixedSize()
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

    @ViewBuilder
    private func sheetContent(_ sheet: FuelSheet) -> some View {
        switch sheet {
        case .quickAdd:
            QuickAddSheet { protein, note in perform { _ = try store.quickAdd(proteinG: protein, note: note, at: entryTime()) } }
        case .search:
            FoodSearchView(store: store, api: app.foodsAPI, logTime: entryTime) { self.sheet = nil }
        case .scan:
            ScanFoodView(store: store, api: app.foodsAPI, logTime: entryTime) { self.sheet = nil }
        case .saveMeal:
            SaveMealSheet(logs: (try? store.logs(on: day, timeZone: timeZone)) ?? []) { name, chosen in
                _ = try store.saveMeal(name: name, from: chosen)
            }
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

/// Spec §7 G: the selected day's log list under a "‹ Today ›" header, and the protein chart of the 7 days ending on it.
/// Its query is built from the day, so edits to an old day's logs show at once.
private struct FuelDayContent: View {
    let day: String
    let today: String
    let timeZone: TimeZone
    let targetG: Double?
    let onSelect: (String) -> Void
    let onEdit: (FoodLog) -> Void
    let onDelete: (FoodLog) -> Void
    let onSaveMeal: () -> Void
    @Query private var logs: [FoodLog]

    init(day: String, today: String, timeZone: TimeZone, targetG: Double?, onSelect: @escaping (String) -> Void,
         onEdit: @escaping (FoodLog) -> Void, onDelete: @escaping (FoodLog) -> Void, onSaveMeal: @escaping () -> Void) {
        self.day = day
        self.today = today
        self.timeZone = timeZone
        self.targetG = targetG
        self.onSelect = onSelect
        self.onEdit = onEdit
        self.onDelete = onDelete
        self.onSaveMeal = onSaveMeal
        let end = FuelDay.interval(of: day, timeZone: timeZone)?.end ?? .now
        let start = FuelDay.shift(day, by: -6).flatMap { FuelDay.interval(of: $0, timeZone: timeZone)?.start }
            ?? end.addingTimeInterval(-7 * 86_400)
        _logs = Query(filter: #Predicate<FoodLog> { $0.deletedAt == nil && $0.at >= start && $0.at < end },
                      sort: \FoodLog.at, order: .reverse)
    }

    private var isToday: Bool { day == today }

    var body: some View {
        let interval = FuelDay.interval(of: day, timeZone: timeZone)
        let dayLogs = logs.filter { log in interval.map { $0.start <= log.at && log.at < $0.end } ?? false }
        EddyListSection("Log") {
            EddyPeriodHeader(FuelDay.title(day, today: today, timeZone: timeZone), previousLabel: "Previous day",
                             nextLabel: "Next day", titleIdentifier: "fuelDayTitle", previousIdentifier: "fuelPreviousDay",
                             nextIdentifier: "fuelNextDay", isNextEnabled: !isToday,
                             onPrevious: { FuelDay.shift(day, by: -1).map(onSelect) },
                             onNext: { FuelDay.shift(day, by: 1).map(onSelect) })
            if dayLogs.isEmpty {
                EddyEmptyRow(isToday ? "Nothing logged today" : "Nothing logged")
            }
            ForEach(dayLogs) { log in
                Button { onEdit(log) } label: { logRow(log) }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { onDelete(log) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .eddySwipeTint()
                        Button { onEdit(log) } label: { Label("Edit", systemImage: "pencil") }
                            .eddySwipeTint()
                    }
            }
        } trailing: {
            if !dayLogs.isEmpty {
                EddyHeaderAction("Save as meal") { onSaveMeal() }
            }
        }

        EddyListSection("Last 7 days") {
            ProteinWeekChart(days: ProteinMath.lastDays(7, entries: logs.map { ProteinEntry(at: $0.at, proteinG: $0.proteinG) },
                                                        now: FuelDay.entryTime(on: day, now: .now, timeZone: timeZone),
                                                        timeZone: timeZone),
                             targetG: targetG, selectedDay: day, onSelect: onSelect)
        } trailing: {
            // The target's value on the right of the title row, clear of the plot.
            if let targetG { ProteinTargetKey(targetG: targetG) }
        }
    }

    private func logRow(_ log: FoodLog) -> some View {
        EddyRow(log.displayTitle,
                subtitle: log.at.eddyTime(in: timeZone) + (log.grams.map { " · \(NumberText.short($0, maxFractionDigits: 1)) g" } ?? "")) {
            Text("\(NumberText.short(log.proteinG, maxFractionDigits: 1)) g").eddyText(.data)
        }
    }
}
