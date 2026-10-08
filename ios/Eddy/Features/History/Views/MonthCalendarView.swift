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
    @Environment(\.eddyPalette) private var palette
    @Environment(\.displayScale) private var displayScale

    /// The grid's rules: one device pixel, 1 pt under Increase Contrast (as `EddyRule`'s hairline).
    private var hairline: CGFloat { palette.increasedContrast ? EddyStroke.contrastHairline : 1 / max(displayScale, 1) }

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

            HStack(spacing: 0) {
                ForEach(Array(MonthGrid.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.eddy(.caption)).foregroundStyle(.ink2).frame(maxWidth: .infinity)
                }
            }
            // The days touch: the hairline grid behind them separates them.
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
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
            .background {
                MonthGridLines(weeks: MonthGrid.weeks(in: cells), pixel: 1 / max(displayScale, 1))
                    .stroke(.hairline, lineWidth: hairline)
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

/// The calendar's ledger grid: hairlines between the seven columns and between the month's weeks, none around the
/// outside and none past the last week (the six-row grid keeps empty rows for a steady height). Lines sit on whole
/// device pixels so a one-pixel rule stays crisp.
struct MonthGridLines: Shape {
    /// Rows that hold a day (`MonthGrid.weeks`).
    var weeks: Int
    /// One device pixel, in points.
    var pixel: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard weeks > 0 else { return path }
        let rowHeight = rect.height / CGFloat(MonthGrid.rows)
        let bottom = rect.minY + rowHeight * CGFloat(weeks)
        for column in 1..<7 {
            let x = snap(rect.minX + rect.width * CGFloat(column) / 7)
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: bottom))
        }
        for row in 1..<weeks {
            let y = snap(rect.minY + rowHeight * CGFloat(row))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }

    /// The middle of the device pixel at `value`.
    private func snap(_ value: CGFloat) -> CGFloat {
        ((value / pixel).rounded(.down) + 0.5) * pixel
    }
}
