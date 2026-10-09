import SwiftUI

/// Claude's reason for a plan: collapsed to two lines with "More", paragraphs spaced when expanded.
enum PlanRationale {
    /// Each non-empty line is a paragraph (Claude writes one thought per line or per blank-line block).
    static func paragraphs(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// True when the text is unlikely to fit in two lines, so the view offers "More".
    static func isLong(_ text: String) -> Bool {
        let parts = paragraphs(text)
        return parts.count > 1 || (parts.first?.count ?? 0) > 90
    }
}

/// The plan's reason as `–` lines in `ink2` (a dash, not the link chevron `›`): two lines with "More", every paragraph
/// when expanded.
struct PlanRationaleView: View {
    let text: String
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let parts = PlanRationale.paragraphs(text)
        VStack(alignment: .leading, spacing: 6) {
            if expanded {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in line(p, limit: nil) }
            } else {
                line(parts.joined(separator: " "), limit: 2)
            }
            if PlanRationale.isLong(text) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
                } label: {
                    // The 44 pt frame inside the label, so the whole of it is the hit area.
                    Text(expanded ? "Less" : "More")
                        .eddyText(.label)
                        .frame(minWidth: EddyLayout.minTap, minHeight: EddyLayout.minTap, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.ink)
                .accessibilityIdentifier("rationaleMore")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ text: String, limit: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("–").eddyText(.body).foregroundStyle(.ink2).accessibilityHidden(true)
            Text(text).eddyText(.body).foregroundStyle(.ink2).lineLimit(limit)
        }
    }
}
