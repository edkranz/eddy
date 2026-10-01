import Foundation
import SwiftData

/// Copies a bundled template into the user's synced routines, inside a "Mobility" folder (M1's `RoutineStore`
/// touches and saves, so the copy syncs and Claude sees it through `list_routines`).
@MainActor
enum RoutineTemplateInstaller {
    static let folderName = "Mobility"

    static func isInstalled(_ template: RoutineTemplate, in context: ModelContext) -> Bool {
        guard let folder = existingFolder(in: context) else { return false }
        let routines = (try? RoutineStore(context: context).routines(in: folder.id)) ?? []
        return routines.contains { $0.name == template.name }
    }

    @discardableResult
    static func install(_ template: RoutineTemplate, in context: ModelContext) throws -> Routine {
        let store = RoutineStore(context: context)
        let folder = try existingFolder(in: context) ?? store.createFolder(name: folderName)
        return try store.createRoutine(name: template.name, folderId: folder.id, notes: template.description, doc: template.doc)
    }

    private static func existingFolder(in context: ModelContext) -> RoutineFolder? {
        ((try? RoutineStore(context: context).folders()) ?? []).first { $0.name == folderName }
    }
}
