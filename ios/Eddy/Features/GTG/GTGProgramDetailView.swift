import SwiftData
import SwiftUI

struct GTGProgramDetailView: View {
    let program: GTGProgram
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query private var sets: [GTGSet]
    @Query private var settings: [UserSettings]
    @State private var editing = false
    @State private var testingMax = false

    init(program: GTGProgram) {
        self.program = program
        let pid = program.id
        let since = Date.now.addingTimeInterval(-15 * 86_400)
        _sets = Query(filter: #Predicate<GTGSet> { $0.programId == pid && $0.deletedAt == nil && $0.at >= since },
                      sort: \GTGSet.at, order: .reverse)
    }

    private var timeZone: TimeZone { settings.first.flatMap { TimeZone(identifier: $0.timezone) } ?? .current }
    private var name: String { GTGExerciseNames.name(for: program.exerciseId, in: context) }

    var body: some View {
        let name = self.name   // one fetch per body (it was read three times)
        let snapshots = sets.map(\.snapshot)
        let today = GTGStats.today(snapshots, programId: program.id, now: .now, timeZone: timeZone)
        List {
            EddyListSection("Today") {
                LabeledContent("Sets", value: "\(today.sets)")
                LabeledContent("Reps", value: "\(today.reps)")
                // Today's next prompt only: none once the program is done for today (`GTGStats.today`). A prompt still
                // waiting for an answer holds instead (spec §4 D).
                if program.active, let status = model.gtgScheduleInput()?.today(now: .now, programIds: [program.id]) {
                    if let due = status.dueSince {
                        LabeledContent("Next prompt", value: GTGTodayCard.dueText(since: due, timeZone: timeZone))
                    } else if let next = status.nextPrompt {
                        LabeledContent("Next prompt", value: next.eddyTime(in: timeZone))
                    }
                }
                Button("Log \(program.repsPerSet) reps now") { logNow() }
            }
            if program.active {
                EddyListSection {
                    if let until = program.activePause() {
                        LabeledContent("Paused until", value: until.eddyDateTime(in: timeZone))
                        Button("Resume") { model.setGTGPause(program, until: nil) }
                            .accessibilityIdentifier("gtgResume")
                    } else {
                        Button("Pause until tomorrow") { model.setGTGPause(program, until: model.nextLocalMidnight()) }
                            .accessibilityIdentifier("gtgPauseUntilTomorrow")
                    }
                } footer: {
                    Text("A pause skips prompts on every device until it ends. Prompts also pause during a workout"
                         + (model.notificationPrefs.gtgPauseBeforeSessions ? " and before planned sessions that train the same muscles." : "."))
                }
            }
            EddyListSection("Program") {
                let snapshot = program.snapshot(exerciseName: name)
                VStack(alignment: .leading, spacing: 4) {
                    Text(GTGProgramSummary.detail(snapshot))
                    Text(GTGProgramSummary.mode(snapshot, setsPerDay: GTGProgramSummary.promptsPerDay(snapshot)))
                        .font(.eddy(.caption))
                        .foregroundStyle(.ink2)
                        .accessibilityIdentifier("gtgScheduleMode")
                }
                Button("Edit") { editing = true }
            }
            EddyListSection("Max") {
                LabeledContent("Current max", value: program.currentMax.map(String.init) ?? "Not tested")
                if let tested = program.maxTestedAt {
                    LabeledContent("Tested", value: tested.eddyDate(in: timeZone))
                }
                LabeledContent("Test every", value: "\(program.maxTestIntervalDays) days")
                GTGMaxSuggestionRow(program: program, exerciseName: name)
                if program.maxTestDue() {
                    GTGMaxTestDueRow(exerciseId: program.exerciseId, exerciseName: name,
                                     intervalDays: program.maxTestIntervalDays) { testingMax = true }
                }
                Button("Test max") { testingMax = true }
            }
            EddyListSection("Last 14 days") {
                ForEach(GTGStats.daySummaries(snapshots, programId: program.id, now: .now, days: 14, timeZone: timeZone)) { day in
                    LabeledContent(day.date, value: "\(day.sets) sets · \(day.reps) reps" + (day.skipped > 0 ? " · \(day.skipped) skipped" : ""))
                }
            }
            EddyListSection("Recent sets") {
                ForEach(sets.prefix(30), id: \.id) { set in
                    LabeledContent(set.at.eddyDateTime(in: timeZone),
                                   value: set.statusValue == .done ? "\(set.reps) reps" : "Skipped")
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                set.markDeleted()
                                try? context.save()
                                Task { await model.syncAfterGTGLog() }
                            }
                            .eddySwipeTint()
                        }
                }
            }
            #if DEBUG
            EddyListSection("Debug") {
                Button("Send test prompt in 5 s") {
                    Task { await model.gtg.sendTestPrompt(for: program.snapshot(exerciseName: name)) }
                }
            }
            #endif
        }
        .eddyList()
        .navigationTitle(name)
        .diagnosticsScreen("GTG program")
        .eddySheet(isPresented: $editing) {
            NavigationStack { GTGProgramEditorView(program: program) }
        }
        .eddySheet(isPresented: $testingMax) {
            NavigationStack { GTGMaxTestSheet(program: program, exerciseName: name) }
        }
    }

    private func logNow() {
        context.insert(GTGSet(programId: program.id, exerciseId: program.exerciseId, reps: program.repsPerSet, status: .done, at: .now))
        try? context.save()
        Task { await model.syncAfterGTGLog() }
    }
}
