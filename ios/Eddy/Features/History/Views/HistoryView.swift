import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(filter: #Predicate<Workout> { $0.deletedAt == nil && $0.endedAt != nil },
           sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]
    @Query private var settings: [UserSettings]
    @State private var month = Date.now
    @State private var selectedDay: Date?

    private var calendar: Calendar {
        EddyCalendar.calendar(timeZoneId: settings.first?.timezone ?? EddyCalendar.defaultTimeZoneId)
    }

    /// `calendar` is built once per body and passed in: as a computed property it was rebuilt for every workout the
    /// filter visited.
    private func visible(_ calendar: Calendar) -> [Workout] {
        if let selectedDay {
            return workouts.filter { calendar.isDate($0.startedAt, inSameDayAs: selectedDay) }
        }
        return workouts.filter { calendar.isDate($0.startedAt, equalTo: month, toGranularity: .month) }
    }

    private func sectionTitle(_ calendar: Calendar) -> String {
        if let selectedDay {
            return selectedDay.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: calendar.timeZone))
        }
        return month.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.wide))
    }

    var body: some View {
        let calendar = self.calendar
        let shown = visible(calendar)
        EddyTabStack {
            List {
                EddyListSection {
                    NavigationLink {
                        ActivitiesListView()
                    } label: {
                        Label("Runs & activities", systemImage: "figure.run")
                    }
                }
                EddyListSection {
                    MonthCalendarView(month: $month, selectedDay: $selectedDay,
                                      workoutDays: HistoryIndex.dayKeys(workouts.map(\.startedAt), calendar: calendar),
                                      calendar: calendar)
                }
                EddyListSection(sectionTitle(calendar)) {
                    if shown.isEmpty {
                        Text("No workouts logged.").foregroundStyle(.ink2)
                    }
                    ForEach(shown) { workout in
                        NavigationLink(value: workout.id) {
                            WorkoutRow(workout: workout, timeZone: calendar.timeZone)
                        }
                    }
                }
            }
            .eddyList()
            .scrollsToTopOnTabReselect()
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { WeeklyStatsView() } label: { Label("Weekly stats", systemImage: "chart.bar") }
                        .eddyBarKey()
                }
                .eddyBarKeys()
                ToolbarItem(placement: .topBarTrailing) {
                    ExportCSVButton().eddyBarKey()
                }
                .eddyBarKeys()
            }
            .navigationDestination(for: UUID.self) { WorkoutDetailView(workoutId: $0) }
        }
    }
}
