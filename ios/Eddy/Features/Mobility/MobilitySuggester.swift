import Foundation

struct MuscleDeficit: Equatable, Sendable {
    let muscleId: String
    let minutes: Double
    let target: Double
}

struct MobilitySuggestion: Equatable, Sendable {
    let templateId: String
    let templateName: String
    let deficits: [MuscleDeficit]
}

enum MobilitySuggester {
    /// Spec §7.2 stretching dose target (mirrors backend STRETCH_TARGET_MIN_7D).
    static let targetMin = 10.0

    /// `stretchMinutes` holds only goal muscles: the engine sends stretch_min_7d for nothing else.
    static func deficits(from stretchMinutes: [String: Double]) -> [MuscleDeficit] {
        stretchMinutes
            .filter { $0.value < targetMin }
            .map { MuscleDeficit(muscleId: $0.key, minutes: $0.value, target: targetMin) }
            .sorted { ($0.minutes, $0.muscleId) < ($1.minutes, $1.muscleId) }
    }

    /// The template whose focus muscles cover the most missing minutes. Ties go to catalog order.
    static func suggest(stretchMinutes: [String: Double], templates: [RoutineTemplate]) -> MobilitySuggestion? {
        let gaps = deficits(from: stretchMinutes)
        guard !gaps.isEmpty else { return nil }
        var best: (template: RoutineTemplate, score: Double)?
        for template in templates {
            let focus = Set(template.focusMuscles)
            let score = gaps.filter { focus.contains($0.muscleId) }.reduce(0) { $0 + ($1.target - $1.minutes) }
            if score > (best?.score ?? 0) { best = (template, score) }
        }
        guard let best else { return nil }
        return MobilitySuggestion(templateId: best.template.id, templateName: best.template.name, deficits: gaps)
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
