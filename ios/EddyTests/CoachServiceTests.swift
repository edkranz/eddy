import Foundation
import Testing
@testable import Eddy

/// GET /v1/coach: the coach's weekly schedule, limitations, tasks and notes, read-only in the app.
struct CoachServiceTests {
    static let json = """
        {"weekly_schedule":{"days":[
          {"weekday":1,"sessions":[{"kind":"strength","routine_id":"0192a000-0000-7000-8000-000000000001","start_time":"07:00","note":"Heavy"}]},
          {"weekday":3,"sessions":[{"kind":"run","run":{"v":1,"type":"easy","distance_km":8,"pace":{"from":"5:30","to":"5:50"},"description":"Steady"}},{"kind":"strength"}]},
          {"weekday":7,"sessions":[{"kind":"rest","note":"Walk"}]}]},
         "limitations":[{"id":"l1","area":"Left shoulder","muscle_ids":["shoulders"],"exercise_ids":[],"status":"active","rule":"No overhead pressing","started_on":"2026-10-01","resolved_on":null},
                        {"id":"l2","area":"Knee","muscle_ids":[],"exercise_ids":["squat"],"status":"watch","rule":"Keep depth shallow","started_on":"2026-09-01","resolved_on":null}],
         "coach_tasks":[{"id":"t1","title":"Retest bench","due_on":"2026-10-20","condition":null,"status":"open","outcome":null,"done_at":null,"due":true},
                        {"id":"t2","title":"Review the deload","due_on":null,"condition":"After week 4","status":"open","outcome":null,"done_at":null,"due":false}],
         "coach_notes":"Trains mornings."}
        """

    @Test func coachServiceDecodesTheResponse() throws {
        let coach = try JSONDecoder().decode(CoachSnapshot.self, from: Data(Self.json.utf8))
        #expect(coach.weeklySchedule.days.map(\.weekday) == [1, 3, 7])
        let monday = try #require(coach.weeklySchedule.days.first?.sessions.first)
        #expect(monday.kind == "strength")
        #expect(monday.routineId == "0192a000-0000-7000-8000-000000000001")
        #expect(monday.startTime == "07:00")
        #expect(monday.note == "Heavy")
        let run = try #require(coach.weeklySchedule.days[1].sessions.first?.run)
        #expect(run.type == "easy")
        #expect(run.distanceKm == 8)
        #expect(run.pace == CoachRun.Pace(from: "5:30", to: "5:50"))
        #expect(coach.weeklySchedule.days[1].sessions.count == 2)
        #expect(coach.limitations.map(\.area) == ["Left shoulder", "Knee"])
        #expect(coach.limitations[0].status == "active")
        #expect(coach.limitations[0].rule == "No overhead pressing")
        #expect(coach.limitations[1].exerciseIds == ["squat"])
        #expect(coach.coachTasks.map(\.title) == ["Retest bench", "Review the deload"])
        #expect(coach.coachTasks[0].dueOn == "2026-10-20")
        #expect(coach.coachTasks[0].due)
        #expect(coach.coachTasks[1].condition == "After week 4")
        #expect(coach.coachNotes == "Trains mornings.")
    }

    @Test func decodesAnEmptyCoach() throws {
        let coach = try JSONDecoder().decode(CoachSnapshot.self, from: Data(
            #"{"weekly_schedule":{"days":[]},"limitations":[],"coach_tasks":[],"coach_notes":null}"#.utf8))
        #expect(coach.weeklySchedule.days.isEmpty)
        #expect(coach.coachNotes == nil)
    }

    @Test func ignoresUnknownKindsAndFields() throws {
        let coach = try JSONDecoder().decode(CoachSnapshot.self, from: Data(
            #"{"weekly_schedule":{"days":[{"weekday":2,"sessions":[{"kind":"swim","extra":1}]}]},"limitations":[],"coach_tasks":[],"coach_notes":null,"future":true}"#.utf8))
        #expect(coach.weeklySchedule.days.first?.sessions.first?.kind == "swim")
    }

    @Test func liveServiceGetsV1Coach() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let calls = Locked<[String]>([])
        let session = MockURLProtocol.session { request, _ in
            calls.mutate { $0.append("\(request.httpMethod ?? "") \(request.url!.path)") }
            return (200, Data(Self.json.utf8))
        }
        let client = APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens)
        let coach = try await client.coach()
        #expect(coach.coachNotes == "Trains mornings.")
        #expect(calls.value == ["GET /v1/coach"])
        #expect(Endpoints.coach().path == "/v1/coach")
    }

    @Test func checkInPostsTheStatusToTheLimitation() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let calls = Locked<[String]>([])
        let session = MockURLProtocol.session { request, _ in
            calls.mutate { $0.append("\(request.httpMethod ?? "") \(request.url!.path)") }
            return (200, Data(#"{"limitation":{}}"#.utf8))
        }
        let client = APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens)
        try await client.checkIn(limitationId: "l1", status: "watch")
        #expect(calls.value == ["POST /v1/coach/limitations/l1/check-in"])
    }

    @Test func aLimitationIsDueACheckInOnlyWhenTheServerSaysSo() throws {
        let due = try JSONDecoder().decode(CoachLimitation.self, from: Data(
            #"{"id":"l1","area":"Knee","muscle_ids":[],"exercise_ids":[],"status":"active","rule":"r","started_on":"2026-10-01","resolved_on":null,"check_in_due":true}"#.utf8))
        let older = try JSONDecoder().decode(CoachLimitation.self, from: Data(
            #"{"id":"l2","area":"Knee","muscle_ids":[],"exercise_ids":[],"status":"active","rule":"r","started_on":"2026-10-01","resolved_on":null}"#.utf8))
        #expect(due.isCheckInDue)
        #expect(!older.isCheckInDue)
    }

    @Test func describesASession() {
        let routines = ["0192a000-0000-7000-8000-000000000001": "Upper A"]
        let strength = CoachSlot(kind: "strength", routineId: "0192a000-0000-7000-8000-000000000001", run: nil, startTime: "07:00", note: "Heavy")
        #expect(strength.title(routineNames: routines) == "Upper A")
        #expect(strength.details == ["07:00", "Heavy"])
        #expect(CoachSlot(kind: "strength", routineId: "gone", run: nil, startTime: nil, note: nil).title(routineNames: routines) == "Strength")
        let run = CoachSlot(kind: "run", routineId: nil,
                            run: CoachRun(type: "easy", distanceKm: 8, durationMin: nil, pace: .init(from: "5:30", to: "5:50"),
                                          hrZone: nil, description: nil, notes: nil), startTime: nil, note: nil)
        #expect(run.title(routineNames: routines) == "Easy run")
        #expect(run.details == ["8 km", "5:30–5:50 /km"])
        #expect(CoachSlot(kind: "rest", routineId: nil, run: nil, startTime: nil, note: nil).title(routineNames: [:]) == "Rest")
    }

    @Test func aDayListsOneLinePerSession() {
        let routines = ["0192a000-0000-7000-8000-000000000001": "Upper A"]
        let strength = CoachSlot(kind: "strength", routineId: "0192a000-0000-7000-8000-000000000001", run: nil, startTime: "07:00", note: "Heavy day")
        #expect(strength.line(routineNames: routines) == "Upper A · 07:00 · Heavy day")
        let rest = CoachSlot(kind: "rest", routineId: nil, run: nil, startTime: nil, note: nil)
        #expect(rest.line(routineNames: routines) == "Rest")
    }

    @MainActor @Test func taskDatesReadAsDatesAndSayOverdueOrDueToday() {
        let utc = TimeZone(identifier: "UTC")!
        func task(_ dueOn: String?, due: Bool, condition: String? = nil) -> CoachTaskItem {
            CoachTaskItem(id: "t", title: "T", dueOn: dueOn, condition: condition, status: "open", outcome: nil, doneAt: nil, due: due)
        }
        let medium = { (day: String) in
            let f = DateFormatter()
            f.dateStyle = .medium; f.timeStyle = .none; f.timeZone = utc
            return f.string(from: PlanTime.localDay(day, timeZone: utc)!)
        }
        #expect(CoachView.details(task("2026-10-20", due: true), today: "2026-10-21", timeZone: utc)
            == ["Due \(medium("2026-10-20")) · overdue"])
        #expect(CoachView.details(task("2026-10-21", due: true), today: "2026-10-21", timeZone: utc) == ["Due today"])
        #expect(CoachView.details(task("2026-10-27", due: false, condition: "After week 4"), today: "2026-10-21", timeZone: utc)
            == ["Due \(medium("2026-10-27"))", "When: After week 4"])
        #expect(!CoachView.details(task("2026-10-27", due: false), today: "2026-10-21", timeZone: utc)[0].contains("2026-10-27"))
    }
}
