import Foundation
import SwiftData
@testable import Eddy

@MainActor
enum HealthTestSupport {
    /// The app's full schema, in memory (so the tests also prove `EddySchema` registers the M6 model).
    static func container() throws -> ModelContainer {
        try EddySchema.makeContainer(inMemory: true)
    }

    /// A fresh, empty UserDefaults suite per test.
    static func defaults() -> UserDefaults {
        let name = "eddy.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
