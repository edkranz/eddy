import SwiftUI

/// Which screens are up, for a bug report: the selected tab and every screen tagged `.diagnosticsScreen(_:)` that has
/// appeared and not yet disappeared, in the order they appeared. A pushed screen hides the one under it (that one
/// disappears); a sheet leaves it up, so the screen under a sheet stays in the list before it.
@MainActor
final class ScreenTracker {
    static let shared = ScreenTracker()

    struct Entry: Equatable {
        let id: UUID
        let name: String
    }

    private(set) var visible: [Entry] = []
    /// `AppTab.rawValue` of the selected tab (`MainTabView`).
    var selectedTab: String?

    /// The screen that appeared last and is still up.
    var current: String? { visible.last?.name }

    func appeared(_ id: UUID, name: String) {
        visible.removeAll { $0.id == id }
        visible.append(Entry(id: id, name: name))
        Breadcrumbs.add(.screen, name)
    }

    func disappeared(_ id: UUID) {
        visible.removeAll { $0.id == id }
    }
}

private struct DiagnosticsScreenModifier: ViewModifier {
    let name: String
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ScreenTracker.shared.appeared(id, name: name) }
            .onDisappear { ScreenTracker.shared.disappeared(id) }
    }
}

extension View {
    /// Names this screen in bug reports (`ScreenTracker`) and leaves a breadcrumb each time it appears. A fixed name
    /// ("Exercise"), not the content's ("Bench Press").
    func diagnosticsScreen(_ name: String) -> some View {
        modifier(DiagnosticsScreenModifier(name: name))
    }
}
