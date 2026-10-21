import Foundation
import SwiftData

enum WorkoutEditError: Error, Equatable {
    case emptyName
    case endBeforeStart
    case invalidNumber(field: String)
    /// The exercise entry is no longer in the workout (deleted on another device, say).
    case entryGone

    var message: String {
        switch self {
        case .emptyName: return "Give the workout a name."
        case .endBeforeStart: return "The end time must be after the start time."
        case .invalidNumber(let field): return "Check the \(field) value."
        case .entryGone: return "This exercise is no longer in the workout."
        }
    }
}

/// Text fields for one set, in display units. Empty string = no value.
struct SetDraft: Equatable, Sendable {
    var weight = ""
    var assist = ""
    var reps = ""
    var rir = ""
    var hold = ""
}

extension SetDraft {
    init(_ set: WorkoutSet, trackingType: String, imperial: Bool) {
        func massText(_ kg: Double?) -> String {
            kg.map { NumberText.short(MeasureUnits.toDisplay($0, .mass, imperial: imperial), maxFractionDigits: 1) } ?? ""
        }
        self.init(
            weight: trackingType == TrackingTypes.bodyweightReps ? massText(set.addedKg) : massText(set.weightKg),
            assist: massText(set.assistKg),
            reps: set.reps.map { String($0) } ?? "",
            rir: set.rir.map { String($0) } ?? "",
            hold: set.holdS.map { NumberText.short($0, maxFractionDigits: 1) } ?? "")
    }
}

@MainActor
enum WorkoutEditor {
    /// Tombstones the workout, its workout exercises and all their sets (contracts §5 rule 7).
    static func delete(workoutId: UUID, in context: ModelContext, now: Date = .now) throws {
        let store = HistoryStore(context: context)
        guard let workout = try store.workout(id: workoutId) else { return }
        for wex in try store.workoutExercises(workoutId: workoutId) {
            for set in try store.sets(workoutExerciseId: wex.id) { set.markDeleted(at: now) }
            wex.markDeleted(at: now)
        }
        workout.markDeleted(at: now)
        try context.save()
    }

    /// Leaves a logged exercise out of progress, PRs and targets (or back in). The entry stays in the history list, the
    /// weekly stats and volume; the flag syncs like any other edit.
    static func setExcludedFromTrends(_ excluded: Bool, for wex: WorkoutExercise, in context: ModelContext,
                                      now: Date = .now) throws {
        guard wex.excludeFromTrends != excluded else { return }
        let before = (updatedAt: wex.updatedAt, needsSync: wex.needsSync)
        wex.excludeFromTrends = excluded
        wex.touch(at: now)
        do {
            try context.save()
        } catch {
            // Not saved: the entry reads as it was (without rolling back the context's other changes).
            wex.excludeFromTrends = !excluded
            wex.updatedAt = before.updatedAt
            wex.needsSync = before.needsSync
            throw error
        }
    }

    /// Workout detail's "Leave out of trends": the entry `workoutExerciseId` of `workoutId`. Throws `entryGone` when it is
    /// not there any more, and whatever the save throws.
    static func setExcludedFromTrends(_ excluded: Bool, workoutExerciseId: UUID, workoutId: UUID, in context: ModelContext,
                                      now: Date = .now) throws {
        guard let wex = try HistoryStore(context: context).workoutExercises(workoutId: workoutId)
            .first(where: { $0.id == workoutExerciseId }) else { throw WorkoutEditError.entryGone }
        try setExcludedFromTrends(excluded, for: wex, in: context, now: now)
    }

    static func deleteSet(_ set: WorkoutSet, in context: ModelContext, now: Date = .now) throws {
        set.markDeleted(at: now)
        try context.save()
    }

    static func updateDetails(_ workout: Workout, name: String, notes: String, startedAt: Date, endedAt: Date,
                              in context: ModelContext) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WorkoutEditError.emptyName }
        guard endedAt >= startedAt else { throw WorkoutEditError.endBeforeStart }
        workout.name = trimmed
        workout.notes = notes.isEmpty ? nil : notes
        workout.startedAt = startedAt
        workout.endedAt = endedAt
        workout.touch()
        try context.save()
    }

    /// Throws `invalidNumber` for the first bad field. Call for every draft before applying any.
    static func validate(_ draft: SetDraft) throws {
        _ = try parsed(draft, imperial: false)
    }

    /// Writes only fields that differ from `original`, so display rounding never changes stored values.
    static func apply(_ draft: SetDraft, original: SetDraft, to set: WorkoutSet, trackingType: String, imperial: Bool,
                      in context: ModelContext) throws {
        guard draft != original else { return }
        let values = try parsed(draft, imperial: imperial)
        if draft.weight != original.weight {
            if trackingType == TrackingTypes.bodyweightReps { set.addedKg = values.weight } else { set.weightKg = values.weight }
        }
        if draft.assist != original.assist { set.assistKg = values.assist }
        if draft.reps != original.reps { set.reps = values.reps }
        if draft.rir != original.rir {
            set.rir = values.rir
            set.rirEstimated = false
        }
        if draft.hold != original.hold { set.holdS = values.hold }
        set.touch()
        try context.save()
    }

    static func set(id: UUID, in context: ModelContext) throws -> WorkoutSet? {
        try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.id == id })).first
    }

    // MARK: - Parsing

    private struct Parsed {
        var weight: Double?
        var assist: Double?
        var reps: Int?
        var rir: Int?
        var hold: Double?
    }

    private static func parsed(_ draft: SetDraft, imperial: Bool) throws -> Parsed {
        Parsed(
            weight: try mass(draft.weight, field: "weight", imperial: imperial),
            assist: try mass(draft.assist, field: "assistance", imperial: imperial),
            reps: try integer(draft.reps, field: "reps", range: 0...1000),
            rir: try integer(draft.rir, field: "RIR", range: 0...5),
            hold: try seconds(draft.hold, field: "hold"))
    }

    private static func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    private static func mass(_ text: String, field: String, imperial: Bool) throws -> Double? {
        if isBlank(text) { return nil }
        guard let value = MeasureUnits.parse(text), value >= 0, value < 1000 else { throw WorkoutEditError.invalidNumber(field: field) }
        return MeasureUnits.toStorage(value, .mass, imperial: imperial)
    }

    private static func integer(_ text: String, field: String, range: ClosedRange<Int>) throws -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        guard let value = Int(trimmed), range.contains(value) else { throw WorkoutEditError.invalidNumber(field: field) }
        return value
    }

    private static func seconds(_ text: String, field: String) throws -> Double? {
        if isBlank(text) { return nil }
        guard let value = MeasureUnits.parse(text), value >= 0, value < 36_000 else { throw WorkoutEditError.invalidNumber(field: field) }
        return value
    }
}
