import SwiftUI
import UIKit
import WebKit

/// The YouTube IFrame Player wrapper page (spec §5). The page is loaded with base URL https://api.eddy.au so the
/// embed sees an origin and Referer; without one YouTube refuses to play (errors 152/153).
enum YouTubeEmbed {
    static let baseURL = URL(string: "https://api.eddy.au/")!
    static let origin = "https://api.eddy.au"

    /// YouTube ids are 11 characters of [A-Za-z0-9_-]; anything else is rejected before it reaches the page.
    static func isValidId(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    /// Hevy-style demo: autoplays muted and inline, loops the start–end segment, and keeps YouTube's controls so a tap
    /// unmutes or goes full screen. `loop` + `playlist` is YouTube's loop switch; it restarts at 0, so the page seeks
    /// back to the segment start itself when the clip ends.
    static func html(videoId: String, startS: Int?, endS: Int?) -> String? {
        guard isValidId(videoId) else { return nil }
        let start = max(0, startS ?? 0)
        var vars = ["autoplay: 1", "mute: 1", "controls: 1", "playsinline: 1", "loop: 1", "playlist: '\(videoId)'",
                    "rel: 0", "fs: 1", "origin: '\(origin)'"]
        if start > 0 { vars.append("start: \(start)") }
        if let endS, endS > 0 { vars.append("end: \(endS)") }
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>html,body{margin:0;height:100%;background:#000}#player{position:absolute;inset:0;width:100%;height:100%}</style>
        </head><body><div id="player"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        function onYouTubeIframeAPIReady() {
          new YT.Player('player', { width: '100%', height: '100%', videoId: '\(videoId)',
            playerVars: { \(vars.joined(separator: ", ")) },
            events: {
              onReady: function (e) { e.target.mute(); e.target.playVideo(); },
              onStateChange: function (e) {
                if (e.data === YT.PlayerState.ENDED) { e.target.seekTo(\(start), true); e.target.playVideo(); }
              }
            } });
        }
        </script></body></html>
        """
    }

    private static let playerHosts = ["youtube.com", "youtube-nocookie.com", "ytimg.com", "google.com", "googlevideo.com",
                                      "gstatic.com", "doubleclick.net", "googleapis.com", "ggpht.com"]

    /// The wrapper page loads in the main frame; YouTube's own frames load inside it. Anything else (the YouTube
    /// logo, "Watch on YouTube") opens outside the app.
    static func allowsInPlayer(_ url: URL, mainFrame: Bool) -> Bool {
        if mainFrame { return url == baseURL }
        if url.scheme == "about" { return true }
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return playerHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

/// Plays a YouTube clip inline (muted autoplay) with YouTube's own controls. Nothing is downloaded or cached by Eddy.
struct YouTubePlayerView: UIViewRepresentable {
    let videoId: String
    var startS: Int?
    var endS: Int?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []   // muted autoplay; the user taps to unmute
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        view.accessibilityIdentifier = "youtubePlayer"
        load(into: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if context.coordinator.loadedId != videoId { load(into: view, coordinator: context.coordinator) }
    }

    private func load(into view: WKWebView, coordinator: Coordinator) {
        guard let html = YouTubeEmbed.html(videoId: videoId, startS: startS, endS: endS) else { return }
        coordinator.loadedId = videoId
        view.loadHTMLString(html, baseURL: YouTubeEmbed.baseURL)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var loadedId: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url else { return .cancel }
            let mainFrame = action.targetFrame?.isMainFrame ?? true
            if YouTubeEmbed.allowsInPlayer(url, mainFrame: mainFrame) { return .allow }
            if action.navigationType == .linkActivated || mainFrame { await UIApplication.shared.open(url) }
            return .cancel
        }

        /// target=_blank links (e.g. the YouTube logo) open in Safari or the YouTube app.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { UIApplication.shared.open(url) }
            return nil
        }
    }
}
