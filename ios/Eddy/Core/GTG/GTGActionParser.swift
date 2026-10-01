import Foundation

enum GTGAction: Equatable, Sendable {
    case done
    case skip
    case otherReps(String)
}

struct GTGLogEntry: Equatable, Sendable {
    let programId: UUID
    let exerciseId: String
    let reps: Int
    let status: GTGSetStatus
}

enum GTGActionParser {
    static let maxReps = 200

    /// Entries to log, or nil when nothing should be logged (bad or ambiguous input).
    /// "Other reps…": one number applies to every program; otherwise one number per program, in order. 0 = skipped.
    static func entries(for action: GTGAction, programs: [GTGPromptProgram]) -> [GTGLogEntry]? {
        guard !programs.isEmpty else { return nil }
        switch action {
        case .done:
            return programs.map { GTGLogEntry(programId: $0.programId, exerciseId: $0.exerciseId, reps: $0.reps, status: .done) }
        case .skip:
            return programs.map { GTGLogEntry(programId: $0.programId, exerciseId: $0.exerciseId, reps: 0, status: .skipped) }
        case .otherReps(let text):
            let numbers = text.split(whereSeparator: { !$0.isASCII || !$0.isNumber }).compactMap { Int($0) }
            guard !numbers.isEmpty, numbers.allSatisfy({ (0...maxReps).contains($0) }) else { return nil }
            let reps: [Int]
            if numbers.count == 1 {
                reps = Array(repeating: numbers[0], count: programs.count)
            } else if numbers.count == programs.count {
                reps = numbers
            } else {
                return nil
            }
            return zip(programs, reps).map { program, count in
                GTGLogEntry(programId: program.programId, exerciseId: program.exerciseId,
                            reps: count, status: count == 0 ? .skipped : .done)
            }
        }
    }
}
