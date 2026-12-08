import Foundation
import Testing

/// The tab roots pin their title in the navigation bar: a large title scrolled up behind the bar items
/// (#20 - The title for all menus except home is not sticky to top).
struct TabTitleTests {
    private static let roots = [
        "Train/TrainView.swift", "Body/BodyView.swift", "History/Views/HistoryView.swift", "Fuel/Views/FuelView.swift",
    ]

    @Test func tabRootsUseAnInlineTitle() throws {
        let features = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Eddy/Features")
        for root in Self.roots {
            let source = try String(contentsOf: features.appendingPathComponent(root), encoding: .utf8)
            #expect(source.contains(".navigationBarTitleDisplayMode(.inline)"), "\(root) must pin its title")
        }
    }

    /// Train and Body show a big title that rides in the top bar with the chips (#61).
    @Test func trainAndBodyPinTheirBigTitle() throws {
        let features = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Eddy/Features")
        for (root, title) in [("Train/TrainView.swift", "Train"), ("Body/BodyView.swift", "Body")] {
            let source = try String(contentsOf: features.appendingPathComponent(root), encoding: .utf8)
            #expect(source.contains("EddyPinnedTitle(\"\(title)\")"), "\(root) must pin its big title")
        }
    }
}
