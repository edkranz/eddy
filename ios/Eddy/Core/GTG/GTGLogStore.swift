import Foundation
import SwiftData

/// Writes GTG sets on its own ModelContext. Safe to call from the notification delegate
/// when the app was launched in the background. Programs deleted (or wiped by sign-out) since the
/// notification was scheduled log nothing, so no orphan rows and no rows for another account.
@ModelActor
actor GTGLogStore {
    @discardableResult
    func log(_ entries: [GTGLogEntry], at date: Date) throws -> Int {
        var written = 0
        for entry in entries {
            let programId = entry.programId
            var descriptor = FetchDescriptor<GTGProgram>(predicate: #Predicate { $0.id == programId })
            descriptor.fetchLimit = 1
            guard let program = try modelContext.fetch(descriptor).first, program.deletedAt == nil else { continue }
            modelContext.insert(GTGSet(programId: programId, exerciseId: program.exerciseId,
                                       reps: entry.reps, status: entry.status, at: date))
            written += 1
        }
        if written > 0 { try modelContext.save() }
        return written
    }
}
