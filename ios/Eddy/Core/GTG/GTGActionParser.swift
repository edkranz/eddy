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
    /// Watch and lock-screen dictation can write numbers as words.
    static let numberWords: [String: Int] = [
        "zero": 0, "none": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
    ]
    static let fillerWords: Set<String> = ["and", "rep", "reps"]

    /// Digits and number words in order; nil when any other word appears ("abc", "sixish").
    static func numbers(in text: String) -> [Int]? {
        let tokens = text.lowercased()
            .split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
            .map(String.init)
        var out: [Int] = []
        for token in tokens {
            if let n = Int(token) {
                out.append(n)
            } else if let n = numberWords[token] {
                out.append(n)
            } else if !fillerWords.contains(token) {
                return nil
            }
        }
        return out
    }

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
            guard let numbers = numbers(in: text), !numbers.isEmpty,
                  numbers.allSatisfy({ (0...maxReps).contains($0) }) else { return nil }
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
