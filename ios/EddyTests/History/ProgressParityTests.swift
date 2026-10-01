import Foundation
import Testing
@testable import Eddy

private struct ProgressFixture: Decodable {
    struct Case: Decodable {
        let name: String
        let trackingType: String
        let bwFactor: Double?
        let timezone: String
        let bodyweights: [Weight]
        let sets: [FixtureSet]
        let expected: Expected
    }
    struct Weight: Decodable { let at: String; let kg: Double }
    struct FixtureSet: Decodable {
        let setId: String
        let workoutId: String
        let startedAt: String
        let type: String
        let weightKg: Double?
        let addedKg: Double?
        let assistKg: Double?
        let reps: Int?
        let holdS: Double?
        let rir: Int?
    }
    struct Expected: Decodable {
        let e1rm: [Point]
        let bestSets: [Best]
        let prs: [PR]
        let volume: [Volume]
    }
    struct Point: Decodable { let at: String; let value: Double; let approximate: Bool }
    struct Best: Decodable, Equatable { let workoutId: String; let setId: String; let e1rm: Double? }
    struct PR: Decodable, Equatable { let kind: String; let value: Double; let setId: String; let weightKg: Double?; let reps: Int? }
    struct Volume: Decodable { let week: String; let kg: Double }
    let cases: [Case]
}

struct ProgressParityTests {
    @Test func matchesTheSharedBackendFixture() throws {
        let fixture = try RepoFixtures.decode(ProgressFixture.self, "backend/src/engine/__fixtures__/progress.json")
        #expect(fixture.cases.count == 4)
        for c in fixture.cases {
            let input = ProgressInput(
                trackingType: c.trackingType,
                bwFactor: c.bwFactor,
                timeZoneId: c.timezone,
                bodyweights: try c.bodyweights.map { BodyweightPoint(at: try RepoFixtures.isoDate($0.at), kg: $0.kg) },
                sets: try c.sets.map {
                    ProgressSetInput(setId: $0.setId, workoutId: $0.workoutId, startedAt: try RepoFixtures.isoDate($0.startedAt),
                                     type: $0.type, weightKg: $0.weightKg, addedKg: $0.addedKg, assistKg: $0.assistKg,
                                     reps: $0.reps, holdS: $0.holdS, rir: $0.rir)
                })
            let result = ProgressCalculator.compute(input)
            let expectedAts = try c.expected.e1rm.map { try RepoFixtures.isoDate($0.at) }

            #expect(result.e1rm.map(\.at) == expectedAts, "\(c.name)")
            #expect(result.e1rm.map(\.value) == c.expected.e1rm.map(\.value), "\(c.name)")
            #expect(result.e1rm.map(\.approximate) == c.expected.e1rm.map(\.approximate), "\(c.name)")
            #expect(result.bestSets.map { ProgressFixture.Best(workoutId: $0.workoutId, setId: $0.setId, e1rm: $0.e1rm) } == c.expected.bestSets, "\(c.name)")
            #expect(result.prs.map { ProgressFixture.PR(kind: $0.kind.rawValue, value: $0.value, setId: $0.setId, weightKg: $0.weightKg, reps: $0.reps) } == c.expected.prs, "\(c.name)")
            #expect(result.volume.map(\.week) == c.expected.volume.map(\.week), "\(c.name)")
            #expect(result.volume.map(\.kg) == c.expected.volume.map(\.kg), "\(c.name)")
        }
    }

    @Test func emptyInputGivesEmptyResult() {
        let result = ProgressCalculator.compute(ProgressInput(trackingType: "weight_reps", bwFactor: nil, timeZoneId: "UTC", bodyweights: [], sets: []))
        #expect(result == .empty)
    }
}
