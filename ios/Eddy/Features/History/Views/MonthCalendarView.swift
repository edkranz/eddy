import SwiftUI

/// Month grid for History. Always six rows of fixed-height cells: it sits in a List row, and a row whose height
/// changed from month to month (with a lazy grid measuring itself late) sent the list's collection view into a
/// recursive layout loop.
struct MonthCalendarView: View {
    @Binding var month: Date
    @Binding var selectedDay: Date?
    let workoutDays: Set<String>
    /// Planned runs and rest days (`HistoryIndex.planMarkers`).
    var planMarkers: [String: PlanDayMarker] = [:]
    let calendar: Calendar

    @ScaledMetric(relativeTo: .callout) private var cellHeight: CGFloat = 40

    var body: some View {
        let cells = MonthGrid.cells(for: month, calendar: calendar)
        VStack(spacing: 8) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous month")
                    .accessibilityIdentifier("previousMonth")
                Spacer()
                Text(month.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.wide).year()))
                    .font(.eddy(.headline))
                    .accessibilityIdentifier("calendarMonth")
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next month")
                    .accessibilityIdentifier("nextMonth")
            }
            .buttonStyle(.borderless)

            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    ForEach(Array(MonthGrid.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                        Text(symbol).font(.eddy(.caption)).foregroundStyle(.ink2).frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<MonthGrid.rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { column in
                            if let day = cells[row * 7 + column] {
                                dayCell(day)
                            } else {
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .frame(height: cellHeight)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calendarGrid")
        }
        .padding(.vertical, 4)
    }

    private func dayCell(_ day: Date) -> some View {
        let key = EddyCalendar.dayKey(day, calendar: calendar)
        let hasWorkout = workoutDays.contains(key)
        let marker = planMarkers[key]
        let isSelected = selectedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let isToday = calendar.isDateInToday(day)
        return Button {
            selectedDay = isSelected ? nil : day
        } label: {
            VStack(spacing: 2) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.eddy(.body))
                    .fontWeight(isToday ? .bold : .regular)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    if hasWorkout {
                        Rectangle().fill(EddyToken.ink).frame(width: 5, height: 5)
                    }
                    // ● a run: filled once done, outlined while planned.
                    switch marker?.run {
                    case .done: Circle().fill(EddyToken.ink).frame(width: 5, height: 5)
                    case .planned: Circle().strokeBorder(EddyToken.ink, lineWidth: 1).frame(width: 5, height: 5)
                    case nil: EmptyView()
                    }
                    // – a rest day.
                    if marker?.rest == true {
                        Rectangle().fill(EddyToken.ink2).frame(width: 6, height: 1.5)
                    }
                }
                .frame(height: 5)
            }
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if isSelected { Rectangle().strokeBorder(.ink, lineWidth: EddyStroke.frame) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: calendar.timeZone)))
        .accessibilityValue(((hasWorkout ? ["Workout logged"] : []) + (marker?.spoken ?? [])).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
        selectedDay = nil
    }
}
