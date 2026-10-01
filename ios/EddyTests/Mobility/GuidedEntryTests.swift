import Foundation
import SwiftData
import Testing
@testable import Eddy

@Suite struct GuidedEntryPolicyTests {
    @Test func followAlongNeedsATimedItem() throws {
        let mixed = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"barbell-bench-press","sets":[{"type":"normal","reps_min":5}]}]},{"kind":"cooldown","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":45}]}]}]}"#)
        let strength = try templateDoc(#"{"v":1,"guided":true,"blocks":[{"kind":"main","items":[{"exercise_id":"barbell-bench-press","sets":[{"type":"normal","reps_min":5}]},{"exercise_id":"pushups","sets":[{"type":"normal","reps_min":10}]}]}]}"#)
        #expect(GuidedEntryPolicy.showsFollowAlong(mixed, lookup: stubLookup))
        #expect(!GuidedEntryPolicy.showsFollowAlong(strength, lookup: stubLookup))
        #expect(!GuidedEntryPolicy.startsGuided(strength, lookup: stubLookup))
    }

    @Test func onlyGuidedDocsStartInThePlayer() throws {
        let guided = try templateDoc(#"{"v":1,"guided":true,"blocks":[{"kind":"main","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":45}]}]}]}"#)
        let plain = try templateDoc(#"{"v":1,"blocks":[{"kind":"main","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":45}]}]}]}"#)
        let off = try templateDoc(#"{"v":1,"guided":false,"blocks":[{"kind":"main","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":45}]}]}]}"#)
        #expect(GuidedEntryPolicy.startsGuided(guided, lookup: stubLookup))
        #expect(!GuidedEntryPolicy.startsGuided(plain, lookup: stubLookup))
        #expect(!GuidedEntryPolicy.startsGuided(off, lookup: stubLookup))
    }
}

@MainActor @Suite struct RoutineTemplateInstallerTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try EddySchema.makeContainer(inMemory: true)
    }

    func template(_ id: String, _ name: String) throws -> RoutineTemplate {
        let json = #"{"id":"\#(id)","name":"\#(name)","description":"About ten minutes.","focus_muscles":["glutes"],"doc":{"v":1,"guided":true,"blocks":[{"kind":"main","items":[{"exercise_id":"pigeon-stretch","sets":[{"type":"normal","hold_s":40}]}]}]}}"#
        return try JSONDecoder().decode(RoutineTemplate.self, from: Data(json.utf8))
    }

    @Test func installCreatesTheMobilityFolderOnceAndQueuesSync() throws {
        let a = try RoutineTemplateInstaller.install(try template("hip-opener-10-min", "10-min hip opener"), in: context)
        let b = try RoutineTemplateInstaller.install(try template("shoulders-t-spine", "Shoulders & T-spine"), in: context)
        let folders = try context.fetch(FetchDescriptor<RoutineFolder>())
        #expect(folders.map(\.name) == ["Mobility"])
        let folderId: UUID? = folders.first?.id
        #expect(a.folderId == folderId)
        #expect(b.folderId == folderId)
        #expect(a.sort == 0)
        #expect(b.sort == 1)
        #expect(a.doc.guided == true)
        #expect(a.notes == "About ten minutes.")
        #expect(a.needsSync && b.needsSync && folders[0].needsSync)
    }

    @Test func isInstalledTracksTheCopyAndIgnoresDeletedOnes() throws {
        let t = try template("hip-opener-10-min", "10-min hip opener")
        #expect(!RoutineTemplateInstaller.isInstalled(t, in: context))
        let routine = try RoutineTemplateInstaller.install(t, in: context)
        #expect(RoutineTemplateInstaller.isInstalled(t, in: context))
        routine.deletedAt = .now
        routine.touch()
        try context.save()
        #expect(!RoutineTemplateInstaller.isInstalled(t, in: context))
    }
}
