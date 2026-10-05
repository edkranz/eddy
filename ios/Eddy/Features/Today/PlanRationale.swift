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

struct PlanRationaleView: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        let parts = PlanRationale.paragraphs(text)
        VStack(alignment: .leading, spacing: 4) {
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in Text(p) }
                }
            } else {
                Text(parts.joined(separator: " ")).lineLimit(2)
            }
            if PlanRationale.isLong(text) {
                Button(expanded ? "Less" : "More") { withAnimation(.snappy) { expanded.toggle() } }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("rationaleMore")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
