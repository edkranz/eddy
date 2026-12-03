import SwiftData
import SwiftUI

/// Settings › Agent › Coach: what the coach has set up for you, read only. The week, what you're working around, what
/// the coach has to follow up and its notes. The coach changes these; to change one, ask your agent.
struct CoachView: View {
    let store: SettingsStore
    let settings: UserSettings
    @State private var model: CoachModel
    @Query(filter: #Predicate<Routine> { $0.deletedAt == nil }) private var routines: [Routine]

    init(api: any CoachAPI, store: SettingsStore, settings: UserSettings) {
        self.store = store
        self.settings = settings
        _model = State(initialValue: CoachModel(api: api))
    }

    var body: some View {
        List {
            switch model.phase {
            case .loading:
                EddyListSection {
                    ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("coachLoading")
                }
            case .failed(let message):
                EddyListSection {
                    EddyWarning(message, style: .caption)
                        .accessibilityIdentifier("coachFailed")
                }
            case .loaded(let coach):
                weekSection(coach.weeklySchedule)
                limitationsSection(coach.limitations)
                tasksSection(coach.coachTasks)
                notesSection()
            }
        }
        .eddyList()
        .accessibilityIdentifier("coachScreen")
        .navigationTitle("Coach")
        .diagnosticsScreen("Coach")
        .task { await model.load() }
        .refreshable { await model.load() }
    }

    private var routineNames: [String: String] {
        Dictionary(routines.map { ($0.id.wireString, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func weekSection(_ week: CoachWeek) -> some View {
        EddyListSection("Week") {
            if week.days.isEmpty {
                EddyEmptyRow("Your coach hasn't set a weekly schedule.")
                    .accessibilityIdentifier("coachWeekEmpty")
            }
            ForEach(week.days) { day in
                EddyRow(day.name, details: day.sessions.map { $0.line(routineNames: routineNames) })
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("coachDay-\(day.weekday)")
            }
        }
    }

    private func limitationsSection(_ limitations: [CoachLimitation]) -> some View {
        EddyListSection("Limitations") {
            if limitations.isEmpty { EddyEmptyRow("No limitations.") }
            ForEach(limitations) { limitation in
                EddyRow(limitation.area, subtitle: limitation.rule,
                        details: [limitation.status == "watch" ? "Watching since \(limitation.startedOn)" : "Since \(limitation.startedOn)"])
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("coachLimitation-\(limitation.id)")
                if limitation.isCheckInDue { checkInRow(limitation) }
            }
            if let error = model.checkInError {
                EddyWarning(error, style: .caption)
                    .accessibilityIdentifier("coachCheckInFailed")
            }
        }
    }

    /// "How is your shoulder going?": the app asks, so the coach doesn't have to keep it in mind.
    private func checkInRow(_ limitation: CoachLimitation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How is your \(limitation.area.lowercased()) going?")
                .font(.eddy(.body))
            HStack {
                EddyButton("Still bad", kind: .secondary, size: .small, fullWidth: false) {
                    Task { await model.checkIn(limitation, status: "active") }
                }
                .accessibilityIdentifier("coachCheckInBad-\(limitation.id)")
                EddyButton("Getting better", kind: .secondary, size: .small, fullWidth: false) {
                    Task { await model.checkIn(limitation, status: "watch") }
                }
                .accessibilityIdentifier("coachCheckInBetter-\(limitation.id)")
                EddyButton("Healed", kind: .secondary, size: .small, fullWidth: false) {
                    Task { await model.checkIn(limitation, status: "resolved") }
                }
                .accessibilityIdentifier("coachCheckInHealed-\(limitation.id)")
            }
        }
        .accessibilityIdentifier("coachCheckIn-\(limitation.id)")
    }

    private func tasksSection(_ tasks: [CoachTaskItem]) -> some View {
        EddyListSection("Coach tasks") {
            if tasks.isEmpty { EddyEmptyRow("No open tasks.") }
            ForEach(tasks) { task in
                EddyRow(task.title, details: Self.details(task, today: DayKey.string(.now, timeZone: timeZone), timeZone: timeZone))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("coachTask-\(task.id)")
            }
        }
    }

    /// The notes as this phone has them (the synced setting), so an edit saved in Coach notes shows here at once.
    private func notesSection() -> some View {
        EddyListSection("Coach notes") {
            NavigationLink {
                CoachNotesView(store: store, settings: settings)
            } label: {
                if let notes = settings.coachNotes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(notes).lineLimit(4).multilineTextAlignment(.leading)
                } else {
                    Text("No coach notes yet.").foregroundStyle(.ink2)
                }
            }
            .accessibilityIdentifier("coachNotesLink")
        }
    }

    private var timeZone: TimeZone { TimeZone(identifier: settings.timezone) ?? .current }

    /// "Due Oct 20, 2026 · overdue", "Due today", "Due Oct 27, 2026", "When: After week 4". `today` is the local day
    /// ("2026-10-21") in `timeZone`, the athlete's.
    static func details(_ task: CoachTaskItem, today: String, timeZone: TimeZone) -> [String] {
        var lines: [String] = []
        if let dueOn = task.dueOn {
            let date = PlanTime.localDay(dueOn, timeZone: timeZone).map { day in
                let f = DateFormatter()
                f.dateStyle = .medium
                f.timeStyle = .none
                f.timeZone = timeZone
                return f.string(from: day)
            } ?? dueOn
            if task.due && dueOn >= today { lines.append("Due today") }
            else if task.due || dueOn < today { lines.append("Due \(date) · overdue") }
            else { lines.append("Due \(date)") }
        }
        if let condition = task.condition { lines.append("When: \(condition)") }
        return lines
    }
}
