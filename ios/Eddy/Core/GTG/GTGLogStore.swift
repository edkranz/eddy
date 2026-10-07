import Foundation
import SwiftData

/// Writes GTG sets on its own ModelContext. Safe to call from the notification delegate
/// when the app was launched in the background. Programs deleted (or wiped by sign-out) since the
/// notification was scheduled log nothing, so no orphan rows and no rows for another account.
@ModelActor
actor GTGLogStore {
    /// `promptAt`: the scheduled instant of the answered prompt (notifications §9.3). An answer to a prompt this
    /// device already knows was answered (the same prompt, or any set logged since it: every set restarts the adaptive
    /// schedule, §9.8) is refused here; across devices the server's natural key `(program_id, prompt_at)` and its
    /// answered-prompt check keep one row.
    @discardableResult
    func log(_ entries: [GTGLogEntry], at date: Date, promptAt: Date? = nil) throws -> Int {
        var written = 0
        for entry in entries {
            let programId = entry.programId
            var descriptor = FetchDescriptor<GTGProgram>(predicate: #Predicate { $0.id == programId })
            descriptor.fetchLimit = 1
            guard let program = try modelContext.fetch(descriptor).first, program.deletedAt == nil else { continue }
            if let promptAt, try alreadyAnswered(programId: programId, promptAt: promptAt, at: date) { continue }
            modelContext.insert(GTGSet(programId: programId, exerciseId: program.exerciseId,
                                       reps: entry.reps, status: entry.status, at: date, promptAt: promptAt))
            written += 1
        }
        if written > 0 { try modelContext.save() }
        return written
    }

    private func alreadyAnswered(programId: UUID, promptAt: Date, at date: Date) throws -> Bool {
        // Answers come after their prompt, so only sets logged from the prompt on need checking.
        let since = promptAt.addingTimeInterval(-60)
        let sets = try modelContext.fetch(FetchDescriptor<GTGSet>(
            predicate: #Predicate { $0.programId == programId && $0.at >= since && $0.deletedAt == nil }))
        return sets.contains {
            $0.promptAt == promptAt
                || GTGSchedule.answersConflict(promptAt: promptAt, at: date, otherPromptAt: $0.promptAt, otherAt: $0.at)
        }
    }
}
