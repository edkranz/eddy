import Foundation

/// Mirrors the server default (engine/cardio.ts defaultHrMax): 208 − 0.7 × age.
enum HRParams {
    static func estimatedMax(birthYear: Int?, now: Date = .now) -> Double? {
        guard let birthYear else { return nil }
        let age = Calendar(identifier: .gregorian).component(.year, from: now) - birthYear
        guard (10...100).contains(age) else { return nil }
        return 208 - 0.7 * Double(age)
    }

    static func estimatedMaxPrompt(birthYear: Int?, now: Date = .now) -> String {
        guard let value = estimatedMax(birthYear: birthYear, now: now) else { return "Set birth year" }
        return "Auto: \(Int(value.rounded()))"
    }

    /// Typed values outside these ranges are typos; the field clears instead of skewing every run's load.
    static func plausibleRest(_ bpm: Double?) -> Double? { bpm.flatMap { (25...120).contains($0) ? $0 : nil } }
    static func plausibleMax(_ bpm: Double?) -> Double? { bpm.flatMap { (100...240).contains($0) ? $0 : nil } }
    static func plausibleBirthYear(_ year: Int?, now: Date = .now) -> Int? {
        guard let year else { return nil }
        let thisYear = Calendar(identifier: .gregorian).component(.year, from: now)
        return (1900...thisYear).contains(year) ? year : nil
    }
}
