import Foundation

/// A JSON value. Sync rows are `[String: JSONValue]` so the engine stays table-agnostic.
enum JSONValue: Sendable, Equatable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

extension JSONValue: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: JSONValue].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n.rounded() == n, abs(n) < 9_007_199_254_740_992 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

// MARK: - Typed accessors

extension JSONValue {
    var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    var doubleValue: Double? { if case .number(let n) = self { n } else { nil } }
    var intValue: Int? { if case .number(let n) = self { Int(exactly: n.rounded()) } else { nil } }
    var boolValue: Bool? {
        switch self {
        case .bool(let b): b
        case .number(let n): n != 0   // tolerate 0/1 from D1
        default: nil
        }
    }
    var arrayValue: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
    var objectValue: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
    var isNull: Bool { self == .null }

    // Builders used by toRow().
    static func from(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
    static func from(_ d: Double?) -> JSONValue { d.map(JSONValue.number) ?? .null }
    static func from(_ i: Int?) -> JSONValue { i.map { .number(Double($0)) } ?? .null }
    static func from(_ b: Bool) -> JSONValue { .bool(b) }
    static func from(_ date: Date?) -> JSONValue { date.map { .string(ISO8601.string(from: $0)) } ?? .null }
    static func from(_ uuid: UUID?) -> JSONValue { uuid.map { .string($0.wireString) } ?? .null }

    /// Encodes any Codable value (e.g. a TemplateDoc) into a JSONValue tree.
    static func encode<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    /// Decodes this JSONValue tree into a Codable type.
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder().encode(self)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// A sync row: snake_case column name → value.
typealias Row = [String: JSONValue]

enum RowError: Error, Equatable {
    case missing(String)
    case invalid(String)
}

extension Dictionary where Key == String, Value == JSONValue {
    func string(_ key: String) -> String? { self[key]?.stringValue }
    func double(_ key: String) -> Double? { self[key]?.doubleValue }
    func int(_ key: String) -> Int? { self[key]?.intValue }
    func bool(_ key: String) -> Bool? { self[key]?.boolValue }
    func date(_ key: String) -> Date? { self[key]?.stringValue.flatMap(ISO8601.date(from:)) }
    func uuid(_ key: String) -> UUID? { self[key]?.stringValue.flatMap(UUID.init(uuidString:)) }

    func requireString(_ key: String) throws -> String {
        guard let v = string(key) else { throw RowError.missing(key) }
        return v
    }
    func requireUUID(_ key: String) throws -> UUID {
        guard let v = uuid(key) else { throw RowError.missing(key) }
        return v
    }
    func requireDate(_ key: String) throws -> Date {
        guard let v = date(key) else { throw RowError.missing(key) }
        return v
    }
    /// Decodes a JSON column. Accepts a real JSON value, or a JSON string (as stored in D1 TEXT).
    func json<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let v = self[key], !v.isNull else { return nil }
        if case .string(let s) = v, let data = s.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(T.self, from: data) {
            return decoded
        }
        return try? v.decode(T.self)
    }
}
