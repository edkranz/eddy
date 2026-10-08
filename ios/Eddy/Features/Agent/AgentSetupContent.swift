import Foundation

/// GET /v1/agent-setup: how to connect an AI agent to Eddy's MCP server. The backend renders its public page
/// (`/docs/mcp`) from the same content (backend/src/agent-setup/content.ts).
///
/// Text uses inline Markdown (`code`, **bold**, [links](…)). Snippets are templates: `{{MCP_URL}}` is the server URL,
/// `{{API_KEY}}` a key (one made on the setup screen, otherwise `apiKeyExample`). Methods and each client's setups are
/// in the server's order: the recommended sign-in (OAuth) first.
struct AgentSetupContent: Decodable, Equatable, Sendable {
    /// The response version this app reads; any other is treated as unreadable (the screen keeps its cached copy).
    static let supportedVersion = 1
    static let mcpURLPlaceholder = "{{MCP_URL}}"
    static let apiKeyPlaceholder = "{{API_KEY}}"

    let v: Int
    let mcpUrl: String
    let guideUrl: String
    let apiKeyExample: String
    let recommendedLabel: String
    /// One line for this screen (the web page leads with the longer `intro`).
    let tagline: String
    let intro: String
    let methods: [Method]
    let clients: [Client]
    let firstPrompts: [String]
    let promptTip: String?

    struct Method: Decodable, Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        let recommended: Bool
        let summary: String
        let blocks: [Block]

        var isOAuth: Bool { id == "oauth" }
        var isAPIKey: Bool { id == "api_key" }
    }

    struct Client: Decodable, Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        let setup: [Setup]
    }

    struct Setup: Decodable, Equatable, Sendable {
        let method: String
        let blocks: [Block]
    }

    /// One piece of a method's or client's instructions. A type this app doesn't know decodes as `unknown` and is
    /// skipped, so the server can add kinds without breaking older apps.
    enum Block: Decodable, Equatable, Sendable {
        case text(String)
        case note(String)
        case steps([String])
        case snippet(id: String, template: String)
        case unknown

        private enum CodingKeys: String, CodingKey { case type, text, items, id, template }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch try c.decode(String.self, forKey: .type) {
            case "text": self = .text(try c.decode(String.self, forKey: .text))
            case "note": self = .note(try c.decode(String.self, forKey: .text))
            case "steps": self = .steps(try c.decode([String].self, forKey: .items))
            case "snippet": self = .snippet(id: try c.decode(String.self, forKey: .id),
                                            template: try c.decode(String.self, forKey: .template))
            default: self = .unknown
            }
        }
    }

    enum DecodeError: Error, Equatable {
        case unsupportedVersion(Int)
    }

    static func decode(_ data: Data) throws -> AgentSetupContent {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let content = try decoder.decode(AgentSetupContent.self, from: data)
        guard content.v == supportedVersion else { throw DecodeError.unsupportedVersion(content.v) }
        return content
    }

    /// The recommended sign-in method (OAuth), else the first.
    var recommendedMethod: Method? { methods.first(where: \.recommended) ?? methods.first }
    var apiKeyMethod: Method? { methods.first(where: \.isAPIKey) }
    func method(_ id: String) -> Method? { methods.first { $0.id == id } }

    /// A template with the server URL and `apiKey` (or the example key) in place.
    func filled(_ template: String, apiKey: String?) -> String {
        template
            .replacingOccurrences(of: Self.mcpURLPlaceholder, with: mcpUrl)
            .replacingOccurrences(of: Self.apiKeyPlaceholder, with: apiKey ?? apiKeyExample)
    }

    /// The content's inline Markdown as styled text; plain text if it doesn't parse.
    static func inline(_ markdown: String) -> AttributedString {
        (try? AttributedString(markdown: markdown,
                               options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
    }
}
