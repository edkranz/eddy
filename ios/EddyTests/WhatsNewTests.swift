import Foundation
import Testing
@testable import Eddy

struct WhatsNewTests {
    private func release(_ version: String) -> Changelog.Release {
        Changelog.Release(version: version, date: "2026-11-04",
                          sections: [.init(title: "Added", items: ["Item \(version)"])])
    }

    private var log: Changelog { Changelog(releases: [release("1.10.0"), release("1.2.0"), release("1.0.0")]) }

    private func defaults() -> UserDefaults {
        let suite = "WhatsNewTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    @Test func comparesVersionsNumerically() {
        #expect(Changelog.isNewer("1.10.0", than: "1.9.0"))
        #expect(!Changelog.isNewer("1.0.0", than: "1.0"))
        #expect(!Changelog.isNewer("1.0.0", than: "1.0.1"))
    }

    @Test func aFirstLaunchShowsNothing() {
        #expect(log.unseen(lastSeen: nil, current: "1.10.0").isEmpty)
    }

    @Test func anUpdateShowsEveryVersionSinceTheLastSeenOneUpToTheRunningOne() {
        #expect(log.unseen(lastSeen: "1.0.0", current: "1.2.0").map(\.version) == ["1.2.0"])
        #expect(log.unseen(lastSeen: "1.0.0", current: "1.10.0").map(\.version) == ["1.10.0", "1.2.0"])
        #expect(log.unseen(lastSeen: "1.10.0", current: "1.10.0").isEmpty)
    }

    @Test func showsOnceThenRemembersTheVersion() {
        let d = defaults()
        d.set("1.0.0", forKey: WhatsNew.lastSeenKey)
        #expect(WhatsNew.releasesToShow(changelog: log, current: "1.2.0", defaults: d).map(\.version) == ["1.2.0"])
        #expect(WhatsNew.releasesToShow(changelog: log, current: "1.2.0", defaults: d).isEmpty)
    }

    @Test func aFreshInstallRecordsTheVersionWithoutShowing() {
        let d = defaults()
        #expect(WhatsNew.releasesToShow(changelog: log, current: "1.2.0", defaults: d).isEmpty)
        #expect(d.string(forKey: WhatsNew.lastSeenKey) == "1.2.0")
    }

    @Test func theBundledChangelogDecodesAndHasTheShippedVersion() {
        let bundled = Changelog.bundled()
        #expect(bundled.releases.contains { $0.version == "1.0.0" })
    }

    @Test func theLastSeenVersionSurvivesAccountDeletion() {
        let d = defaults()
        d.set("1.2.0", forKey: WhatsNew.lastSeenKey)
        AccountDefaults.forgetAccount(in: d)
        #expect(d.string(forKey: WhatsNew.lastSeenKey) == "1.2.0")
    }
}
