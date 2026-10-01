import SwiftUI

/// Settings → Acknowledgements (spec §4): every third-party source the app ships with.
struct AcknowledgementsView: View {
    struct Entry: Identifiable {
        let name: String
        let detail: String
        let url: String
        /// Full licence text where the licence requires it to ship with the app (MIT).
        var license: String? = nil
        var id: String { name }
    }

    static let muscleMapLicense = """
        MIT License

        Copyright (c) 2026 Melih Colpan

        Permission is hereby granted, free of charge, to any person obtaining a copy \
        of this software and associated documentation files (the "Software"), to deal \
        in the Software without restriction, including without limitation the rights \
        to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
        copies of the Software, and to permit persons to whom the Software is \
        furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all \
        copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
        IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
        FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
        AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
        LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
        OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
        SOFTWARE.
        """

    static let entries: [Entry] = [
        Entry(name: "free-exercise-db", detail: "Exercise library by yuhonas — Unlicense",
              url: "https://github.com/yuhonas/free-exercise-db"),
        Entry(name: "ExerciseDB", detail: "Exercise GIFs — free for non-commercial use with attribution",
              url: "https://oss.exercisedb.dev"),
        Entry(name: "MuscleMap", detail: "Body heatmap by Melih Colpan — MIT License",
              url: "https://github.com/melihcolpan/MuscleMap", license: muscleMapLicense),
    ]

    var body: some View {
        List(Self.entries) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.headline)
                Text(entry.detail).font(.subheadline).foregroundStyle(.secondary)
                if let url = URL(string: entry.url) {
                    Link(entry.url, destination: url).font(.footnote)
                }
                if let license = entry.license {
                    DisclosureGroup("License") {
                        Text(license).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .font(.footnote)
                }
            }
        }
        .navigationTitle("Acknowledgements")
    }
}
