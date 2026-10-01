import Foundation
import SwiftData
@testable import Eddy

@MainActor
enum FuelTestSupport {
    /// The app's full schema in memory. The container is also kept alive by `TestContainers`.
    static func make() throws -> (ModelContainer, ModelContext) {
        let container = try EddySchema.makeContainer(inMemory: true)
        TestContainers.keep(container)
        return (container, container.mainContext)
    }

    static let t0 = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21T13:33:20Z, whole seconds
}
