import Foundation

struct MuscleShare: Sendable, Equatable {
    var muscleId: String
    var role: String
}

struct StatExercise: Sendable, Equatable {
    var category: String
    var muscles: [MuscleShare]
}

struct StatSet: Sendable, Equatable {
    var exerciseId: String
    /// Workout start time.
    var at: Date
    var type: String
    var rir: Int?
}

struct WeeklyStatsResult: Sendable, Equatable {
    var weekStart: Date
    var setsPerMuscle: [String: Double]
    var hardSets: Int
    var trainingDays: Int
    var workouts: Int
}

/// spec §7.2 volume rules, per calendar week in the user's timezone.
enum WeeklyStats {
    static let excludedCategories: Set<String> = ["stretch", "mobility", "cardio"]

    static func roleWeight(_ role: String) -> Double {
        switch role {
        case "primary": return 1
        case "secondary": return 0.5
        default: return 0
        }
    }

    static func isHardSet(type: String, rir: Int?) -> Bool {
        type != "warmup" && (rir ?? E1RM.defaultRIR) <= 4
    }

    static func compute(sets: [StatSet], exercises: [String: StatExercise], workoutStarts: [Date],
                        weekOf date: Date, calendar: Calendar) -> WeeklyStatsResult {
        let start = EddyCalendar.weekStart(of: date, calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
        let inWeek = { (d: Date) in d >= start && d < end }

        var perMuscle: [String: Double] = [:]
        var hardSets = 0
        for set in sets where inWeek(set.at) && isHardSet(type: set.type, rir: set.rir) {
            guard let exercise = exercises[set.exerciseId], !excludedCategories.contains(exercise.category) else { continue }
            hardSets += 1
            for share in exercise.muscles {
                let weight = roleWeight(share.role)
                if weight > 0 { perMuscle[share.muscleId, default: 0] += weight }
            }
        }

        let starts = workoutStarts.filter(inWeek)
        let days = Set(starts.map { EddyCalendar.dayKey($0, calendar: calendar) })
        return WeeklyStatsResult(weekStart: start, setsPerMuscle: perMuscle, hardSets: hardSets,
                                 trainingDays: days.count, workouts: starts.count)
    }
}
