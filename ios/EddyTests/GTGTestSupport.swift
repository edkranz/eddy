import Foundation
import SwiftData
@testable import Eddy

enum GTGTestSupport {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!

    /// The app's full schema, in memory.
    @MainActor
    static func container() throws -> ModelContainer {
        let container = try EddySchema.makeContainer(inMemory: true)
        TestContainers.keep(container)
        return container
    }

    /// Parses "2026-10-03T15:00:00Z".
    static func utc(_ string: String) -> Date {
        try! Date.ISO8601FormatStyle().parse(string)
    }
}
