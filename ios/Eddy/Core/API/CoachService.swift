import Foundation

/// GET /v1/coach: the coach's records, read-only in the app (Settings › Agent › Coach).
struct CoachSnapshot: Decodable, Equatable, Sendable {
    var weeklySchedule: CoachWeek
    var limitations: [CoachLimitation]
    var coachTasks: [CoachTaskItem]
    var coachNotes: String?

    enum CodingKeys: String, CodingKey {
        case weeklySchedule = "weekly_schedule"
        case limitations
        case coachTasks = "coach_tasks"
        case coachNotes = "coach_notes"
    }
}

/// The template week: a weekday (1 = Monday … 7 = Sunday) appears once, with one to four sessions.
struct CoachWeek: Decodable, Equatable, Sendable {
    var days: [CoachDay]
}

struct CoachDay: Decodable, Equatable, Sendable, Identifiable {
    var weekday: Int
    var sessions: [CoachSlot]
    var id: Int { weekday }
}

/// One session of a weekday. `kind` is `strength`, `run` or `rest`; a kind this build doesn't know still decodes.
struct CoachSlot: Decodable, Equatable, Sendable {
    var kind: String
    var routineId: String?
    var run: CoachRun?
    var startTime: String?
    var note: String?

    enum CodingKeys: String, CodingKey {
        case kind, run, note
        case routineId = "routine_id"
        case startTime = "start_time"
    }
}

/// A run slot's target: the RunDoc fields.
struct CoachRun: Decodable, Equatable, Sendable {
    struct Pace: Decodable, Equatable, Sendable {
        var from: String
        var to: String
    }

    var type: String
    var distanceKm: Double?
    var durationMin: Double?
    var pace: Pace?
    var hrZone: Int?
    var description: String?
    var notes: String?

    enum CodingKeys: String, CodingKey {
        case type, pace, description, notes
        case distanceKm = "distance_km"
        case durationMin = "duration_min"
        case hrZone = "hr_zone"
    }
}

/// What the athlete is working around. `status` is `watch` or `active` (resolved ones aren't listed).
struct CoachLimitation: Decodable, Equatable, Sendable, Identifiable {
    var id: String
    var area: String
    var muscleIds: [String]
    var exerciseIds: [String]
    var status: String
    var rule: String
    var startedOn: String
    var resolvedOn: String?
    /// Not updated for a week: the app asks how it is going. Absent from an older server.
    var checkInDue: Bool?

    var isCheckInDue: Bool { checkInDue ?? false }

    enum CodingKeys: String, CodingKey {
        case id, area, status, rule
        case checkInDue = "check_in_due"
        case muscleIds = "muscle_ids"
        case exerciseIds = "exercise_ids"
        case startedOn = "started_on"
        case resolvedOn = "resolved_on"
    }
}

/// An open task the coach set itself: due on a date, when a condition holds, or both.
struct CoachTaskItem: Decodable, Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var dueOn: String?
    var condition: String?
    var status: String
    var outcome: String?
    var doneAt: String?
    /// Has a `due_on` on or before today (overdue counts).
    var due: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, condition, status, outcome, due
        case dueOn = "due_on"
        case doneAt = "done_at"
    }
}

/// POST /v1/coach/limitations/:id/check-in: how a limitation is going. `active` (still bad), `watch` (getting better)
/// or `resolved` (healed).
struct LimitationCheckInBody: Encodable, Sendable {
    var status: String
}

protocol CoachAPI: Sendable {
    func coach() async throws -> CoachSnapshot
    func checkIn(limitationId: String, status: String) async throws
}

extension APIClient: CoachAPI {
    func coach() async throws -> CoachSnapshot {
        try await send(Endpoints.coach())
    }

    func checkIn(limitationId: String, status: String) async throws {
        _ = try await sendData(Endpoints.limitationCheckIn(id: limitationId, status: status))
    }
}

// MARK: Display

extension CoachSlot {
    /// "Upper A" for a strength slot naming a routine this phone has, else "Strength"; "Easy run"; "Rest".
    func title(routineNames: [String: String]) -> String {
        switch kind {
        case "strength": routineId.flatMap { routineNames[$0.lowercased()] ?? routineNames[$0] } ?? "Strength"
        case "run": run.map { "\($0.type.capitalized) run" } ?? "Run"
        case "rest": "Rest"
        default: kind.capitalized
        }
    }

    /// The session on one line, so a day with two sessions reads as two: "Upper A · 07:00 · Heavy day".
    func line(routineNames: [String: String]) -> String {
        ([title(routineNames: routineNames)] + details).joined(separator: " · ")
    }

    /// Lines under the title: the time, what a run asks for, the coach's note.
    var details: [String] {
        var lines: [String] = []
        if let startTime { lines.append(startTime) }
        if let run {
            if let km = run.distanceKm { lines.append("\(km.formatted(.number.precision(.fractionLength(0...1)))) km") }
            if let minutes = run.durationMin { lines.append("\(minutes.formatted(.number.precision(.fractionLength(0...1)))) min") }
            if let pace = run.pace { lines.append("\(pace.from)–\(pace.to) /km") }
            if let zone = run.hrZone { lines.append("Zone \(zone)") }
            if let description = run.description { lines.append(description) }
            if let notes = run.notes { lines.append(notes) }
        }
        if let note { lines.append(note) }
        return lines
    }
}

extension CoachDay {
    static let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    var name: String { (1...7).contains(weekday) ? Self.names[weekday - 1] : "Day \(weekday)" }
}
