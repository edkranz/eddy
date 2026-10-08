import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(filter: #Predicate<Workout> { $0.deletedAt == nil && $0.endedAt != nil },
           sort: \Workout.startedAt, order: .reverse)
    private var workouts: [Workout]
    @Query private var settings: [UserSettings]
    /// Planned runs and rest days, for the calendar's ● and – markers (strength sessions show as logged workouts).
    @Query(filter: #Predicate<PlannedWorkout> { $0.deletedAt == nil && $0.kind != "strength" }) private var kindPlans: [PlannedWorkout]
    @State private var month = Date.now
    @State private var selectedDay: Date?

    private var calendar: Calendar {
        EddyCalendar.calendar(timeZoneId: settings.first?.timezone ?? EddyCalendar.defaultTimeZoneId)
    }

    /// `calendar` is built once per body and passed in: as a computed property it was rebuilt for every workout the
    /// filter visited. `inMonth`: the shown month's workouts (a selected day is always in the shown month).
    private func visible(_ inMonth: [Workout], _ calendar: Calendar) -> [Workout] {
        guard let selectedDay else { return inMonth }
        return inMonth.filter { calendar.isDate($0.startedAt, inSameDayAs: selectedDay) }
    }

    private func sectionTitle(_ calendar: Calendar) -> String {
        if let selectedDay {
            return selectedDay.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: calendar.timeZone))
        }
        return month.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.wide))
    }

    var body: some View {
        let calendar = self.calendar
        let range = HistoryIndex.monthRange(month, calendar: calendar)
        let inMonth = workouts.filter { range.contains($0.startedAt) }   // date compares only
        let shown = visible(inMonth, calendar)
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
                                      workoutDays: HistoryIndex.dayKeys(inMonth.map(\.startedAt), calendar: calendar),
                                      planMarkers: HistoryIndex.planMarkers(kindPlans.map { ($0.date, $0.kindValue, $0.statusValue) },
                                                                            month: month, calendar: calendar),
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
            .settingsToolbar()
            .navigationDestination(for: UUID.self) { WorkoutDetailView(workoutId: $0) }
        }
    }
}
