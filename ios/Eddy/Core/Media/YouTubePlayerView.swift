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
          window.eddyPlayer = new YT.Player('player', { width: '100%', height: '100%', videoId: '\(videoId)',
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

/// Keeps the web view of each opened clip alive after its pane closes, so reopening it does not wait for YouTube to
/// load again. A clip is paused while nobody shows it and dropped `ttl` after it was last released.
@MainActor
final class YouTubePlayerCache {
    static let shared = YouTubePlayerCache()

    /// One loaded clip. The entry holds the coordinator because a web view only keeps its delegates weakly.
    final class Entry {
        let view: WKWebView
        let coordinator: YouTubePlayerView.Coordinator
        var evictTask: Task<Void, Never>?
        var inUse = 0
        init(view: WKWebView, coordinator: YouTubePlayerView.Coordinator) {
            self.view = view
            self.coordinator = coordinator
        }
    }

    let ttl: Duration
    private let makeEntry: @MainActor (_ videoId: String, _ startS: Int?, _ endS: Int?) -> Entry?
    private(set) var entries: [String: Entry] = [:]

    init(ttl: Duration = .seconds(300),
         makeEntry: @escaping @MainActor (String, Int?, Int?) -> Entry? = YouTubePlayerCache.makeWebEntry) {
        self.ttl = ttl
        self.makeEntry = makeEntry
    }

    static func key(videoId: String, startS: Int?, endS: Int?) -> String {
        "\(videoId)|\(startS ?? 0)|\(endS ?? 0)"
    }

    var cachedKeys: Set<String> { Set(entries.keys) }

    /// The loaded player for a clip (reused when still cached, else created and loaded), cancelling any pending drop.
    func acquire(videoId: String, startS: Int?, endS: Int?) -> Entry? {
        let key = Self.key(videoId: videoId, startS: startS, endS: endS)
        if let entry = entries[key] {
            entry.evictTask?.cancel()
            entry.evictTask = nil
            entry.inUse += 1
            Self.run(entry.view, "window.eddyPlayer && eddyPlayer.playVideo()")
            return entry
        }
        guard let entry = makeEntry(videoId, startS, endS) else { return nil }
        entry.inUse = 1
        entries[key] = entry
        return entry
    }

    /// The pane closed: pause the clip and drop it after `ttl` unless it is acquired again first.
    func release(videoId: String, startS: Int?, endS: Int?) {
        let key = Self.key(videoId: videoId, startS: startS, endS: endS)
        guard let entry = entries[key] else { return }
        entry.inUse = max(0, entry.inUse - 1)
        guard entry.inUse == 0 else { return }
        Self.run(entry.view, "window.eddyPlayer && eddyPlayer.pauseVideo()")
        entry.evictTask?.cancel()
        entry.evictTask = Task { [weak self, ttl] in
            try? await Task.sleep(for: ttl)
            guard !Task.isCancelled else { return }
            self?.evict(key)
        }
    }

    private func evict(_ key: String) {
        guard let entry = entries[key], entry.inUse == 0 else { return }
        entry.evictTask = nil
        entries[key] = nil
    }

    private static func run(_ view: WKWebView, _ script: String) {
        view.evaluateJavaScript(script, completionHandler: nil)
    }

    static func makeWebEntry(videoId: String, startS: Int?, endS: Int?) -> Entry? {
        guard let html = YouTubeEmbed.html(videoId: videoId, startS: startS, endS: endS) else { return nil }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []   // muted autoplay; the user taps to unmute
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        let coordinator = YouTubePlayerView.Coordinator()
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        view.accessibilityIdentifier = "youtubePlayer"
        view.loadHTMLString(html, baseURL: YouTubeEmbed.baseURL)
        return Entry(view: view, coordinator: coordinator)
    }
}

/// Plays a YouTube clip inline (muted autoplay) with YouTube's own controls. Nothing is downloaded or cached by Eddy;
/// the loaded player is kept for a few minutes after the pane closes (see `YouTubePlayerCache`).
struct YouTubePlayerView: UIViewRepresentable {
    let videoId: String
    var startS: Int?
    var endS: Int?

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// The caller gives each clip its own identity (`.id(videoId)`), so a view never has to switch clips.
    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        context.coordinator.key = (videoId, startS, endS)
        if let entry = YouTubePlayerCache.shared.acquire(videoId: videoId, startS: startS, endS: endS) {
            entry.view.removeFromSuperview()
            entry.view.frame = container.bounds
            entry.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(entry.view)
            context.coordinator.acquired = true
        }
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {}

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        guard coordinator.acquired, let key = coordinator.key else { return }
        coordinator.acquired = false
        view.subviews.forEach { $0.removeFromSuperview() }
        YouTubePlayerCache.shared.release(videoId: key.0, startS: key.1, endS: key.2)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var key: (String, Int?, Int?)?
        var acquired = false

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
