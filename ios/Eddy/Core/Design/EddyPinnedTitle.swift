import SwiftUI

/// A tab's big title, pinned above its segment chips in the screen's top bar. It rides with the chips instead of
/// scrolling up behind the bar's buttons (#61 - the title goes through the buttons); the navigation bar's own title
/// stays empty. Train and Body show it.
struct EddyPinnedTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.eddy(.display))
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, EddyLayout.gutter)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}
