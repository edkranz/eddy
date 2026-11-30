import SwiftUI

/// What changed, newest version first. Shown once after an update (a sheet from `RootView`) and from
/// Settings › About › What's new, which lists every version.
struct WhatsNewView: View {
    let releases: [Changelog.Release]

    var body: some View {
        List {
            if releases.isEmpty {
                EddyListSection {
                    EddyRow("Nothing to show yet", isQuiet: true)
                }
            }
            ForEach(releases) { release in
                EddyListSection(release.date.isEmpty ? "Version \(release.version)" : "Version \(release.version) · \(release.date)") {
                    ForEach(release.sections) { section in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title).eddyText(.headline)
                            ForEach(section.items, id: \.self) { item in
                                Text("• \(item)").eddyText(.body).foregroundStyle(.ink2)
                            }
                        }
                    }
                }
            }
        }
        .eddyList()
        .navigationTitle("What’s new")
        .diagnosticsScreen("What's new")
    }
}

/// The sheet after an update.
struct WhatsNewSheet: View {
    let releases: [Changelog.Release]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WhatsNewView(releases: releases)
                .toolbar { EddyConfirmItem("Done", identifier: "whatsNewDone") { dismiss() } }
        }
    }
}
