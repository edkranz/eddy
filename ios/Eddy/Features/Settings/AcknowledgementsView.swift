import SwiftUI

/// Settings → Acknowledgements (spec §4): every third-party source the app ships with.
struct AcknowledgementsView: View {
    struct Entry: Identifiable {
        let name: String
        let detail: String
        let url: String
        /// Full licence text where the licence requires it to ship with the app (MIT, FSANZ notice).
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

    /// A licence notice bundled under Resources/Licenses (e.g. `AFCD-NOTICE`, written by `pnpm seed:build`).
    static func bundledText(_ resource: String, bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: resource, withExtension: "txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static let entries: [Entry] = [
        Entry(name: "free-exercise-db", detail: "Exercise library by yuhonas — Unlicense",
              url: "https://github.com/yuhonas/free-exercise-db"),
        Entry(name: "ExerciseDB", detail: "Exercise GIFs — free for non-commercial use with attribution",
              url: "https://oss.exercisedb.dev"),
        // M9 protein. The FSANZ licence requires its URL and the Limitation of Data Statement with every copy.
        Entry(name: "Australian Food Composition Database (AFCD)",
              detail: "Built-in food protein values by Food Standards Australia New Zealand (FSANZ), Release 3 — "
                  + "FSANZ Data User Licence (based on CC BY-SA 3.0 AU). FSANZ does not endorse Eddy.",
              url: "https://www.foodstandards.gov.au/science-data/monitoringnutrients/afcd/datauserlicenceagreement",
              license: bundledText("AFCD-NOTICE")),
        Entry(name: "Open Food Facts",
              detail: "Barcode and packaged-food data © Open Food Facts contributors — Open Database License (ODbL)",
              url: "https://world.openfoodfacts.org"),
        Entry(name: "USDA FoodData Central",
              detail: "Fallback food data by the U.S. Department of Agriculture — CC0 1.0 (public domain)",
              url: "https://fdc.nal.usda.gov"),
        Entry(name: "MuscleMap", detail: "Body map artwork derived from MuscleMap by Melih Colpan — MIT License",
              url: "https://github.com/melihcolpan/MuscleMap", license: muscleMapLicense),
        // Grey Ledger typeface. OFL 1.1: the copyright notice and licence ship with the font.
        Entry(name: "JetBrains Mono", detail: "Typeface by JetBrains — SIL Open Font License 1.1",
              url: "https://github.com/JetBrains/JetBrainsMono", license: bundledText("JetBrainsMono-OFL")),
    ]

    var body: some View {
        List {
            EddyListSection {
                ForEach(Self.entries) { entry in
                    // The link and the licence are more than text: they stack under the row in its detail style.
                    VStack(alignment: .leading, spacing: 2) {
                        EddyRow(entry.name, subtitle: entry.detail)
                        if let url = URL(string: entry.url) {
                            Link(entry.url, destination: url).eddyRowDetail().foregroundStyle(.ink).underline()
                        }
                        if let license = entry.license {
                            DisclosureGroup("License") {
                                Text(license).foregroundStyle(.ink2).textSelection(.enabled)
                            }
                            .eddyRowDetail()
                            .foregroundStyle(.ink)
                        }
                    }
                }
            }
        }
        .eddyList()
        .navigationTitle("Acknowledgements")
        .diagnosticsScreen("Acknowledgements")
    }
}
