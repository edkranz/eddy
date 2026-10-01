import SwiftUI

/// Settings → Acknowledgements (spec §4): every third-party source the app ships with.
struct AcknowledgementsView: View {
    struct Entry: Identifiable {
        let name: String
        let detail: String
        let url: String
        var id: String { name }
    }

    static let entries: [Entry] = [
        Entry(name: "free-exercise-db", detail: "Exercise library by yuhonas — Unlicense",
              url: "https://github.com/yuhonas/free-exercise-db"),
        Entry(name: "ExerciseDB", detail: "Exercise GIFs — free for non-commercial use with attribution",
              url: "https://oss.exercisedb.dev"),
        Entry(name: "MuscleMap", detail: "Body heatmap by Melih Colpan — MIT License",
              url: "https://github.com/melihcolpan/MuscleMap"),
    ]

    var body: some View {
        List(Self.entries) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.headline)
                Text(entry.detail).font(.subheadline).foregroundStyle(.secondary)
                if let url = URL(string: entry.url) {
                    Link(entry.url, destination: url).font(.footnote)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Acknowledgements")
    }
}
