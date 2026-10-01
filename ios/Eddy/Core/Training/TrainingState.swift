import Foundation

/// Mirror of backend/src/shared/training-state.ts (spec §7.6). snake_case on the wire.
struct TrainingState: Codable, Equatable, Sendable {
    var asOf: Date
    var paramsVersion: Int
    var muscles: [MuscleState]
    var exercisesNext: [ExerciseNext]
    var skills: [SkillState]
    var activities7d: Activities7d?
    var protein: ProteinState?
    var gtg: [GtgState]
    var equipmentProfileToday: String?

    enum CodingKeys: String, CodingKey {
        case asOf = "as_of", paramsVersion = "params_version", muscles
        case exercisesNext = "exercises_next", skills, activities7d = "activities_7d", protein, gtg
        case equipmentProfileToday = "equipment_profile_today"
    }

    struct MuscleState: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var recoveryPct: Double
        var readyAt: Date?
        var weeklyHardSets: Double
        var targetMin: Double
        var targetMax: Double
        var stretchMin7d: Double?

        enum CodingKeys: String, CodingKey {
            case id, recoveryPct = "recovery_pct", readyAt = "ready_at", weeklyHardSets = "weekly_hard_sets"
            case targetMin = "target_min", targetMax = "target_max", stretchMin7d = "stretch_min_7d"
        }
    }

    enum Trend: String, Codable, Sendable { case up, flat, down }

    struct DeloadFlag: Codable, Equatable, Sendable { var reasons: [String] }

    struct NextTarget: Codable, Equatable, Sendable {
        enum Action: String, Codable, Sendable {
            case increaseLoad = "increase_load", addRep = "add_rep", addHold = "add_hold"
            case reduceAssist = "reduce_assist", repeatSame = "repeat", nextProgression = "next_progression"
            case unknown
            init(from decoder: Decoder) throws {
                let raw = try decoder.singleValueContainer().decode(String.self)
                self = Action(rawValue: raw) ?? .unknown
            }
        }
        var action: Action
        var weightKg: Double?
        var addedKg: Double?
        var assistKg: Double?
        var reps: [Int]?
        var holdS: [Double]?
        var repsMin: Int?
        var repsMax: Int?
        var rirTarget: Int

        enum CodingKeys: String, CodingKey {
            case action, weightKg = "weight_kg", addedKg = "added_kg", assistKg = "assist_kg", reps
            case holdS = "hold_s", repsMin = "reps_min", repsMax = "reps_max", rirTarget = "rir_target"
        }
    }

    struct ExerciseNext: Codable, Equatable, Sendable, Identifiable {
        var exerciseId: String
        var lastPerformedAt: Date
        var e1rmTrend: Trend?
        var nextTarget: NextTarget?
        var deloadFlag: DeloadFlag?
        var id: String { exerciseId }

        enum CodingKeys: String, CodingKey {
            case exerciseId = "exercise_id", lastPerformedAt = "last_performed_at", e1rmTrend = "e1rm_trend"
            case nextTarget = "next_target", deloadFlag = "deload_flag"
        }
    }

    struct SkillState: Codable, Equatable, Sendable {
        var skillId: String
        var currentStep: String?
        var progressPct: Double
        var readyToAdvance: Bool
        var stalled: Bool
        enum CodingKeys: String, CodingKey {
            case skillId = "skill_id", currentStep = "current_step", progressPct = "progress_pct"
            case readyToAdvance = "ready_to_advance", stalled
        }
    }

    struct Activities7d: Codable, Equatable, Sendable {
        var runKm: Double
        var runMin: Double
        var lastHardRunAt: Date?
        enum CodingKeys: String, CodingKey { case runKm = "run_km", runMin = "run_min", lastHardRunAt = "last_hard_run_at" }
    }

    struct ProteinState: Codable, Equatable, Sendable {
        var todayG: Double
        var targetG: Double?
        var avg7dG: Double
        enum CodingKeys: String, CodingKey { case todayG = "today_g", targetG = "target_g", avg7dG = "avg_7d_g" }
    }

    /// M8: one active GTG program's local-day totals and the engine's pre-session warning (null when none).
    struct GtgState: Codable, Equatable, Sendable {
        var programId: String
        var exerciseId: String?
        var setsToday: Int
        var repsToday: Int
        var warning: String?
        enum CodingKeys: String, CodingKey {
            case programId = "program_id", exerciseId = "exercise_id", setsToday = "sets_today", repsToday = "reps_today", warning
        }
    }

    // MARK: - Coding

    /// M1's `ISO8601` parser: milliseconds or whole seconds, UTC.
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let date = ISO8601.date(from: raw) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad ISO-8601 date \(raw)"))
        }
        return decoder
    }

    static func decode(_ data: Data) throws -> TrainingState {
        try makeDecoder().decode(TrainingState.self, from: data)
    }
}
