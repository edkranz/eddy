import Foundation
import SwiftData
import Testing
@testable import Eddy

/// Rest days and planned runs (rest-and-run spec §3, §6): the kind, the per-kind docs and the new sync columns.
@MainActor
struct PlanKindTests {
    let context: ModelContext

    init() throws {
        context = ModelContext(try EddySchema.makeContainer(inMemory: true))
    }

    static func json(_ s: String) -> JSONValue {
        (try? JSONDecoder().decode(JSONValue.self, from: Data(s.utf8))) ?? .null
    }

    static let runJSON = #"{"v":1,"type":"easy","distance_km":8,"duration_min":45,"pace":{"from":"5:15","to":"5:30"},"description":"Conversational","notes":"Flat route"}"#
    static let restJSON = #"{"v":1,"note":"Walk 30 min, mobility optional"}"#

    func row(kind: String?, doc: String, activityId: String? = nil, matchLocked: JSONValue? = nil,
             id: UUID = UUID(), updatedAt: String = "2026-10-08T01:00:00.000Z") -> Row {
        var row: Row = [
            "id": .string(id.wireString),
            "date": .string("2026-10-08"),
            "name": .string("Plan"),
            "status": .string("planned"),
            "created_by": .string("claude"),
            "doc": Self.json(doc),
            "engine_warnings": .array([]),
            "created_at": .string("2026-10-08T00:00:00.000Z"),
            "updated_at": .string(updatedAt),
            "deleted_at": .null,
            "server_seq": .number(9),
        ]
        if let kind { row["kind"] = .string(kind) }
        if let activityId { row["activity_id"] = .string(activityId) }
        if let matchLocked { row["match_locked"] = matchLocked }
        return row
    }

    func applied(_ row: Row) throws -> PlannedWorkout {
        try PlannedWorkout.apply(row: row, in: context)
        let id = try row.requireUUID("id")
        return try #require(try PlannedWorkout.find(id: id, in: context))
    }

    // MARK: Decoding per kind

    @Test func aRowWithoutAKindIsAStrengthPlan() throws {
        let plan = try applied(row(kind: nil, doc: PlannedWorkoutSyncTests.docJSON))
        #expect(plan.kindValue == .strength)
        #expect(plan.templateDoc?.allItems.count == 1)
        #expect(plan.runDoc == nil)
        #expect(plan.restDoc == nil)
        #expect(plan.matchLocked == false)
        #expect(plan.activityId == nil)
    }

    @Test func aRunPlanDecodesItsRunDoc() throws {
        let plan = try applied(row(kind: "run", doc: Self.runJSON))
        #expect(plan.kindValue == .run)
        #expect(plan.templateDoc == nil)   // never decoded as a TemplateDoc
        let doc = try #require(plan.runDoc)
        #expect(doc.runType == .easy)
        #expect(doc.title == "Easy run")
        #expect(doc.distanceKm == 8)
        #expect(doc.durationMin == 45)
        #expect(doc.pace == RunDoc.Pace(from: "5:15", to: "5:30"))
        #expect(doc.description == "Conversational")
        #expect(doc.notes == "Flat route")
        #expect(doc.hasTarget)
    }

    @Test func aRestPlanDecodesItsNote() throws {
        let plan = try applied(row(kind: "rest", doc: Self.restJSON))
        #expect(plan.kindValue == .rest)
        #expect(plan.restDoc?.trimmedNote == "Walk 30 min, mobility optional")
        #expect(plan.templateDoc == nil)
        let bare = try applied(row(kind: "rest", doc: #"{"v":1}"#))
        #expect(bare.restDoc?.trimmedNote == nil)
    }

    /// A kind a newer server adds is kept (so it round-trips) but not displayable; nothing decodes it.
    @Test func anUnknownKindIsKeptButNotDisplayable() throws {
        let plan = try applied(row(kind: "swim", doc: #"{"v":1,"laps":40}"#))
        #expect(plan.kind == "swim")
        #expect(plan.kindValue == nil)
        #expect(plan.templateDoc == nil)
        #expect(plan.runDoc == nil)
        #expect(plan.restDoc == nil)
        #expect(plan.toRow()["kind"] == .string("swim"))
        #expect(TodayPlanner.groups(on: "2026-10-08", from: [plan]).isEmpty)
    }

    @Test func malformedRunDocsDoNotCrash() throws {
        // Not an object at all.
        #expect(try applied(row(kind: "run", doc: "[1,2]")).runDoc == nil)
        #expect(try applied(row(kind: "run", doc: "null")).runDoc == nil)
        // Wrong field types read as absent; the rest of the doc survives.
        let odd = try #require(try applied(row(kind: "run", doc: #"{"type":"tempo","distance_km":"eight","duration_min":30,"pace":"fast","hr_zone":"2"}"#)).runDoc)
        #expect(odd.runType == .tempo)
        #expect(odd.distanceKm == nil)
        #expect(odd.durationMin == 30)
        #expect(odd.pace == nil)
        #expect(odd.hrZone == nil)
        // An unknown type is kept and titled "Run".
        let fartlek = try #require(try applied(row(kind: "run", doc: #"{"type":"fartlek","duration_min":40}"#)).runDoc)
        #expect(fartlek.runType == nil)
        #expect(fartlek.title == "Run")
        // A strength doc under a run kind decodes as a run without targets.
        let strength = try #require(try applied(row(kind: "run", doc: PlannedWorkoutSyncTests.docJSON)).runDoc)
        #expect(!strength.hasTarget)
    }

    @Test func runTypeTitles() {
        let titles = RunDoc.RunType.allCases.map { RunDoc(type: $0).title }
        #expect(titles == ["Easy run", "Recovery run", "Tempo run", "Intervals", "Long run", "Race"])
    }

    // MARK: Sync columns

    @Test func matchColumnsApplyAndPushAsTheContractSays() throws {
        let activity = UUID().wireString
        let plan = try applied(row(kind: "run", doc: Self.runJSON, activityId: activity, matchLocked: .number(1)))
        #expect(plan.activityId == activity)
        #expect(plan.matchLocked)
        let out = plan.toRow()
        #expect(out["kind"] == .string("run"))
        #expect(out["activity_id"] == .string(activity))
        #expect(out["match_locked"] == .number(1))   // INTEGER 0/1, not a JSON bool

        // A newer row clears the match (the server unmatched a deleted activity); a bool is tolerated.
        let cleared = try applied(row(kind: "run", doc: Self.runJSON, activityId: nil, matchLocked: .bool(false),
                                      id: plan.id, updatedAt: "2026-10-08T02:00:00.000Z").merging(["activity_id": .null]) { $1 })
        #expect(cleared.activityId == nil)
        #expect(cleared.matchLocked == false)
        #expect(cleared.toRow()["match_locked"] == .number(0))
    }

    @Test func aNewPlanPushesStrengthAndNoMatch() {
        let plan = PlannedWorkout(date: "2026-10-08", name: "Push", docData: Data("{}".utf8))
        let row = plan.toRow()
        #expect(row["kind"] == .string("strength"))
        #expect(row["activity_id"] == .null)
        #expect(row["match_locked"] == .number(0))
    }

    // MARK: Contract version

    /// Spec §3.1: pulls for clients below 4 leave run and rest plans out. 5 (open-issues batch): this build reads
    /// `max_test_interval_days`, which an older build dropped, so it re-pulls once and sends 5. 6 (backlog batch):
    /// the exercise settings table and the new columns.
    @Test func theSyncContractIsVersionSixAndTravelsInTheRequest() throws {
        #expect(SyncEngine.contractVersion == 6)
        let request = SyncRequest(cursor: 3, changes: [])
        #expect(request.contract == 6)
        let text = String(data: try #require(Endpoints.sync(request).body), encoding: .utf8) ?? ""
        #expect(text.contains(#""contract":6"#))
    }
}
