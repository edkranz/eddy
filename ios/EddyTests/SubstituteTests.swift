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

    @Test func substitutesSkipAvoidedAndHonourAlternatives() {
        // Avoided exercises are never suggested.
        let skipped = SubstituteFinder.local(for: bench, candidates: candidates, availableEquipment: nil, avoided: ["pushups"])
        #expect(skipped.map(\.exerciseId) == ["db-bench", "dips"])

        // An exercise is doable through an alternative set (the backend's isDoable).
        var row = ExerciseFacts(id: "ring-chest", name: "Ring Push-up", category: "calisthenics", equipment: ["rings"],
                                primary: ["chest"], secondary: [])
        row.equipmentAlternatives = [["dumbbell", "bench"], ["suspension_trainer"]]
        let all = candidates + [row]
        #expect(SubstituteFinder.local(for: bench, candidates: all, availableEquipment: ["suspension_trainer"])
            .map(\.exerciseId).contains("ring-chest"))
        #expect(!SubstituteFinder.local(for: bench, candidates: all, availableEquipment: ["dumbbell"])
            .map(\.exerciseId).contains("ring-chest"))
        #expect(SubstituteFinder.local(for: bench, candidates: all, availableEquipment: ["dumbbell", "bench"])
            .map(\.exerciseId).contains("ring-chest"))
        // `other` is an ordinary item now, not always there.
        let odd = ExerciseFacts(id: "odd", name: "Odd", category: "strength", equipment: ["other"], primary: ["chest"], secondary: [])
        #expect(!SubstituteFinder.local(for: bench, candidates: [odd], availableEquipment: ["dumbbell"]).map(\.exerciseId).contains("odd"))
        // The body-only spellings are free inside any set.
        let free = ExerciseFacts(id: "free", name: "Free", category: "strength", equipment: ["Body Only"], primary: ["chest"], secondary: [])
        #expect(SubstituteFinder.local(for: bench, candidates: [free], availableEquipment: []).map(\.exerciseId) == ["free"])
    }

    @Test func serviceSkipsAvoidedExercisesAndReadsAlternativesOffline() async throws {
        let context = try makeContext()
        context.insert(Exercise(id: "bench", name: "Bench", equipment: ["barbell"], muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "pushups", name: "Pushups", muscles: [.init(muscleId: "chest", role: .primary)]))
        context.insert(Exercise(id: "dips", name: "Dips", equipment: ["dip_bars"], muscles: [.init(muscleId: "chest", role: .primary)]))
        let rings = Exercise(id: "rings", name: "Ring push-up", equipment: ["rings"],
                             muscles: [.init(muscleId: "chest", role: .primary)])
        rings.equipmentAlternatives = [["suspension_trainer"]]
        context.insert(rings)
        context.insert(ExerciseSettings(exerciseId: "pushups", preference: .avoid))
        let profile = EquipmentProfile(name: "Home", equipment: ["suspension_trainer"])
        context.insert(profile)
        try context.save()
        let offline = SubstitutesService(api: OfflineSubstitutesAPI(), context: context)
        let result = await offline.substitutes(for: "bench", profileId: profile.id)
        #expect(result.items.map(\.exerciseId) == ["rings"])

        // A server list that predates the athlete's new "avoid" is filtered too.
        let stale = SubstitutesService(api: StaleSubstitutesAPI(), context: context)
        #expect(await stale.substitutes(for: "bench", profileId: nil).items.map(\.exerciseId) == ["dips"])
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

struct StaleSubstitutesAPI: SubstitutesAPI {
    func substitutes(exerciseId: String, profileId: UUID?) async throws -> [SubstituteDTO] {
        [SubstituteDTO(exerciseId: "pushups", name: "Pushups", score: 0.9), SubstituteDTO(exerciseId: "dips", name: "Dips", score: 0.5)]
    }
}
