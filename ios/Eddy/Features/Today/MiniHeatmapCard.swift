import SwiftData
import SwiftUI

/// Today's recovery card (spec §10, Grey Ledger §9): the small front and back map in the recovery ramp and the ready
/// count; a warning only when the data is stale. Tapping opens Recovery.
struct MiniHeatmapCard: View {
    @Environment(AppModel.self) private var app
    @Query(sort: \Muscle.id) private var muscles: [Muscle]

    var body: some View {
        let store = app.trainingState
        let names = Dictionary(muscles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        NavigationLink {
            RecoveryView().navigationTitle("Recovery")
        } label: {
            HStack(alignment: .center, spacing: 14) {
                DefaultBodyMap(muscles: muscles.map(MuscleMapping.init), recovery: store.recoveryById, selected: [],
                               options: BodyMapOptions(interactive: false, showsLabels: false), onSelect: { _ in })
                    .frame(height: 120)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(RecoverySummary.headline(store.state?.muscles ?? [])).eddyText(.body, weight: .semibold)
                    if store.state != nil && store.isStale() {
                        EddyWarning(RecoverySummary.asOfText(store.asOf, failed: store.lastError != nil,
                                                             timeZone: app.timeZone), style: .caption)
                    }
                }
                .foregroundStyle(.ink)
                // The most fatigued muscles stay with VoiceOver.
                .accessibilityElement(children: .combine)
                .accessibilityHint(Self.fatiguedHint(RecoverySummary.mostFatigued(store.state?.muscles ?? [], names: names)))
                Spacer(minLength: 0)
                Text("›").eddyText(.body).foregroundStyle(.ink2).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("miniHeatmapCard")
        .task { await store.refresh() }
    }

    static func fatiguedHint(_ tired: [String]) -> String {
        tired.isEmpty ? "Opens Recovery" : "Recovering: \(tired.joined(separator: ", ")). Opens Recovery"
    }
}

/// Today's summary grid (Grey Ledger §9): Ready and Not ready with their ramp squares, protein today and this week's
/// workouts. Ready and Not ready open Recovery showing just those muscles (`RecoveryView(bands:)`).
struct TodaySummaryGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.eddyPalette) private var palette
    @Query private var logs: [FoodLog]
    @Query private var settings: [UserSettings]
    @Query(BodyMeasurement.latestWeight)   // only `first` is read: one row, not every weigh-in
    private var weights: [BodyMeasurement]
    @Query private var workouts: [Workout]
    /// The bands Recovery opens filtered to, from a tap on Ready or Not ready.
    @State private var recoveryBands: Set<RecoveryBand>?

    init() {
        let since = QueryWindow.since(daysBefore: 9)   // the same query on every Today redraw
        _logs = Query(filter: #Predicate<FoodLog> { $0.deletedAt == nil && $0.at >= since })
        _workouts = Query(filter: #Predicate<Workout> { $0.endedAt != nil && $0.deletedAt == nil && $0.startedAt >= since })
    }

    var body: some View {
        EddySummaryGrid(items: items)
            .navigationDestination(item: $recoveryBands) { bands in
                RecoveryView(bands: bands).navigationTitle("Recovery")
            }
    }

    private var items: [EddySummaryItem] {
        let states = app.trainingState.state?.muscles ?? []
        var items: [EddySummaryItem] = []
        if states.isEmpty {
            items.append(EddySummaryItem(key: "Ready", value: "–", identifier: "summaryReady"))
            items.append(EddySummaryItem(key: "Not ready", value: "–", identifier: "summaryNotReady"))
        } else {
            let ready = RecoverySummary.filter(states, bands: [.ready]).count
            items.append(EddySummaryItem(key: "Ready", value: Self.ratio(ready, states.count),
                                         square: palette.recoveryHigh, identifier: "summaryReady") {
                recoveryBands = [.ready]
            })
            // Its square in the least recovered muscle's colour.
            let lowest = states.map(\.recoveryPct).min() ?? 100
            items.append(EddySummaryItem(key: "Not ready", value: Self.ratio(states.count - ready, states.count),
                                         square: palette.recoveryColor(for: lowest), identifier: "summaryNotReady") {
                recoveryBands = RecoveryBand.notReady
            })
        }
        let timeZone = settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? app.timeZone
        let protein = ProteinMath.summary(
            entries: logs.map { ProteinEntry(at: $0.at, proteinG: $0.proteinG) },
            now: .now, timeZone: timeZone,
            gPerKg: settings.first?.proteinGPerKg ?? ProteinMath.defaultGPerKg,
            bodyweightKg: weights.first?.value
        )
        let today = Int(protein.todayG.rounded())
        items.append(EddySummaryItem(key: "Protein",
                                     value: protein.targetG.map { "\(today)/\(Int($0.rounded()))" } ?? "\(today)",
                                     unit: "g", identifier: "summaryProtein"))
        let week = Self.workoutsThisWeek(workouts.map(\.startedAt), now: .now, timeZone: timeZone)
        items.append(EddySummaryItem(key: "This week", value: "\(week)", unit: week == 1 ? "workout" : "workouts",
                                     identifier: "summaryWeek"))
        return items
    }

    /// "08/22": zero-padded so the column doesn't jump.
    static func ratio(_ count: Int, _ total: Int) -> String {
        String(format: "%02d/%02d", count, total)
    }

    /// Workouts started since the start of this week (Monday) in `timeZone`.
    static func workoutsThisWeek(_ starts: [Date], now: Date, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return starts.filter { week.contains($0) }.count
    }
}
