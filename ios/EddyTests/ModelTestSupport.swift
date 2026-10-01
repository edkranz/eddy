import Foundation
import SwiftData
@testable import Eddy

/// A fresh in-memory store per test.
@MainActor
func makeContext() throws -> ModelContext {
    let container = try EddySchema.makeContainer(inMemory: true)
    let context = ModelContext(container)
    context.autosaveEnabled = false
    TestContainers.keep(container)   // a ModelContext does not keep its container alive
    return context
}

@MainActor
enum TestContainers {
    private static var containers: [ModelContainer] = []
    static func keep(_ c: ModelContainer) { containers.append(c) }
}
