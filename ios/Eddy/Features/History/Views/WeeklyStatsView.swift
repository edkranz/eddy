import SwiftData
import SwiftUI

struct WeeklyStatsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Muscle.name) private var muscles: [Muscle]
    @State private var anchor = Date.now
    @State private var result: WeeklyStatsResult?

    private var calendar: Calendar {
        EddyCalendar.calendar(timeZoneId: HistoryStore(context: context).timeZoneId())
    }

    var body: some View {
        List {
            EddyListSection {
                HStack {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Previous week")
                    Spacer()
                    Text(weekTitle).font(.eddy(.headline))
                    Spacer()
                    Button { move(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next week")
                }
                .buttonStyle(.borderless)
                if let result {
                    LabeledContent("Training days", value: "\(result.trainingDays)")
                    LabeledContent("Workouts", value: "\(result.workouts)")
                    LabeledContent("Hard sets", value: "\(result.hardSets)")
                }
            }
            EddyListSection("Hard sets per muscle") {
                ForEach(muscles, id: \.id) { muscle in
                    muscleRow(muscle, sets: result?.setsPerMuscle[muscle.id] ?? 0)
                }
            }
        }
        .eddyList()
        .navigationTitle("Weekly stats")
        .task(id: anchor) { load() }
    }

    private var weekTitle: String {
        guard let start = result?.weekStart else { return "" }
        let style = Date.FormatStyle(timeZone: calendar.timeZone).day().month(.abbreviated)
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        return "\(start.formatted(style)) – \(end.formatted(style))"
    }

    private func muscleRow(_ muscle: Muscle, sets: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(muscle.name).eddyText(.body)
                Spacer()
                Text("\(MeasureUnits.number(sets)) / \(MeasureUnits.number(muscle.weeklyTargetMin))–\(MeasureUnits.number(muscle.weeklyTargetMax))")
                    .eddyText(.caption, weight: sets >= muscle.weeklyTargetMin ? .bold : .regular)
                    .foregroundStyle(sets >= muscle.weeklyTargetMin ? EddyToken.ink : EddyToken.ink2)
                if sets > muscle.weeklyTargetMax { EddyBang().accessibilityLabel("Above target") }
            }
            EddyGauge(percent: min(sets, muscle.weeklyTargetMax) / max(muscle.weeklyTargetMax, 1) * 100)
        }
        .accessibilityElement(children: .combine)
    }

    private func move(_ weeks: Int) {
        anchor = calendar.date(byAdding: .day, value: 7 * weeks, to: anchor) ?? anchor
    }

    private func load() {
        let store = HistoryStore(context: context)
        let inputs = (try? store.statInputs(weekOf: anchor, calendar: calendar)) ?? (sets: [], exercises: [:], workoutStarts: [])
        result = WeeklyStats.compute(sets: inputs.sets, exercises: inputs.exercises, workoutStarts: inputs.workoutStarts,
                                     weekOf: anchor, calendar: calendar)
    }
}
