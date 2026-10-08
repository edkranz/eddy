import Foundation

/// A built-in mobility routine bundled in reference.json (`routine_templates`, M7). Never stored in D1.
struct RoutineTemplate: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let description: String
    let focusMuscles: [String]
    let doc: TemplateDoc

    enum CodingKeys: String, CodingKey {
        case id, name, description, doc
        case focusMuscles = "focus_muscles"
    }
}

enum RoutineTemplateCatalog {
    private struct Envelope: Decodable {
        let routineTemplates: [RoutineTemplate]?
        enum CodingKeys: String, CodingKey { case routineTemplates = "routine_templates" }
    }

    static func decode(_ data: Data) throws -> [RoutineTemplate] {
        try JSONDecoder().decode(Envelope.self, from: data).routineTemplates ?? []
    }

    static func loadBundled(_ bundle: Bundle = .main) -> [RoutineTemplate] {
        guard let url = bundle.url(forResource: "reference", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? decode(data)) ?? []
    }

    /// Parsed once per launch.
    static let bundled: [RoutineTemplate] = loadBundled()
}
