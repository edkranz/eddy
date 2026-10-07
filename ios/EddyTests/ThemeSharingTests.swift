import Foundation
import Testing
@testable import Eddy

/// What the app root shares with the widget extension when Settings → Appearance changes.
@MainActor
struct ThemeSharingTests {
    private func suite() throws -> (UserDefaults, String) {
        let name = "eddy.tests.group.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func theAppSharesItsChoice() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(EddyThemeRoot.share(.dark, to: defaults, uiTesting: false))
        #expect(EddySharedAppearance.read(from: defaults) == .dark)
        // Unchanged: nothing to write, nothing to redraw.
        #expect(!EddyThemeRoot.share(.dark, to: defaults, uiTesting: false))
    }

    /// UI tests pick throwaway themes (`-eddy-appearance`); they must not reach the real App Group.
    @Test func uiTestsShareNothing() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!EddyThemeRoot.share(.dark, to: defaults, uiTesting: true))
        #expect(EddySharedAppearance.read(from: defaults) == nil)
    }
}
