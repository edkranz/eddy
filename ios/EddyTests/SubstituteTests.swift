import Foundation
import SwiftData
import Testing
@testable import Eddy

@MainActor
struct SubstituteTests {
    let bench = ExerciseFacts(id: "bench", name: "Bench", category: "strength", equipment: ["barbell"],
                              primary: ["chest"], secondary: ["triceps", "front_delts"])
    let candidates = [
        ExerciseFacts(id: "db-bench", name: "DB Bench", category: "strength", equipment: ["dumbbell"], primary: ["chest"], secondary: ["triceps"]),
        ExerciseFacts(id: "pushups", name: "Pushups", category: "strength", equipment: [], primary: ["chest"], secondary: ["triceps", "front_delts"]),
        ExerciseFacts(id: "dips", name: "Dips", category: "calisthenics", equipment: ["dip_bars"], primary: ["chest", "triceps"], secondary: []),
        ExerciseFacts(id: "squat", name: "Squat", category: "strength", equipment: ["barbell"], primary: ["quads"], secondary: []),
        ExerciseFacts(id: "bench", name: "Bench", category: "strength", equipment: ["barbell"], primary: ["chest"], secondary: []),
    ]

    @Test func scoresBySharedMusclesAndExcludesSelf() {
        let result = SubstituteFinder.local(for: bench, candidates: candidates, availableEquipment: nil)
        #expect(result.map(\.exerciseId) == ["pushups", "db-bench", "dips"])
        #expect(result[0].score == 1.6)
    }

    @Test func filtersByProfileEquipmentButKeepsBodyweight() {
        let result = SubstituteFinder.local(for: bench, candidates: candidates, availableEquipment: ["dumbbell"])
        #expect(result.map(\.exerciseId) == ["pushups", "db-bench"])
    }

    @Test func serviceFallsBackToLocalWhenOffline() async throws {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench", equipment: ["barbell"], muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "pushups", name: "Pushups", muscles: [.init(muscleId: "chest", role: .primary)]))
        try context.save()
        let offline = SubstitutesService(api: OfflineSubstitutesAPI(), context: context)
        let result = await offline.substitutes(for: "bench", profileId: nil)
        #expect(result.offline)
        #expect(result.items.map(\.exerciseId) == ["pushups"])

        let online = SubstitutesService(api: FixedSubstitutesAPI(), context: context)
        let remote = await online.substitutes(for: "bench", profileId: nil)
        #expect(!remote.offline)
        #expect(remote.items.map(\.exerciseId) == ["server-pick"])
    }
}

struct OfflineSubstitutesAPI: SubstitutesAPI {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] { throw APIError.transport("offline") }
}

struct FixedSubstitutesAPI: SubstitutesAPI {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] {
        [SubstituteDTO(exerciseId: "server-pick", name: "Server pick", score: 0.9)]
    }
}
