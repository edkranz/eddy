import Foundation

/// What changed in each released version: CHANGELOG.md, bundled as Resources/changelog.json by
/// `pnpm -C data changelog build` (the release script runs it). Newest release first.
struct Changelog: Decodable, Equatable, Sendable {
    struct Section: Decodable, Equatable, Sendable, Identifiable {
        let title: String
        let items: [String]
        var id: String { title }
    }

    struct Release: Decodable, Equatable, Sendable, Identifiable {
        let version: String
        let date: String
        let sections: [Section]
        var id: String { version }
    }

    let releases: [Release]

    static let empty = Changelog(releases: [])

    /// The bundled changelog; empty when the file is missing or unreadable.
    static func bundled(_ bundle: Bundle = .main) -> Changelog {
        guard let url = bundle.url(forResource: "changelog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let log = try? JSONDecoder().decode(Changelog.self, from: data) else { return .empty }
        return log
    }

    /// Numeric dotted-version order: "1.10.0" is newer than "1.9.0".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The releases to show after an update: those newer than the version last seen, up to the running one, newest
    /// first. A first launch (nothing seen yet) shows nothing: there is nothing "new" to someone who just installed.
    func unseen(lastSeen: String?, current: String) -> [Release] {
        guard let lastSeen else { return [] }
        return releases.filter { Self.isNewer($0.version, than: lastSeen) && !Self.isNewer($0.version, than: current) }
    }
}

/// Remembers the version whose changes the athlete has seen (a device setting: it survives sign-out).
enum WhatsNew {
    static let lastSeenKey = "eddy.whatsNew.lastSeenVersion"

    /// The running app's marketing version.
    static func currentVersion(_ bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// What to show now; also records the running version as seen, so it shows once.
    @discardableResult
    static func releasesToShow(changelog: Changelog = .bundled(), current: String = currentVersion(),
                               defaults: UserDefaults = .standard) -> [Changelog.Release] {
        let lastSeen = defaults.string(forKey: lastSeenKey)
        let releases = changelog.unseen(lastSeen: lastSeen, current: current)
        if lastSeen != current { defaults.set(current, forKey: lastSeenKey) }
        return releases
    }
}
