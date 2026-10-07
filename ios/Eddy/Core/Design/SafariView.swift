import SafariServices
import SwiftUI

/// An in-app browser (`SFSafariViewController`) for a SwiftUI sheet, tinted with the palette's ink. It brings its own
/// Done button, so present it with `.ignoresSafeArea()` and no navigation stack.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .done
        controller.preferredControlTintColor = context.environment.eddyPalette.tokens.ink.uiColor
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
