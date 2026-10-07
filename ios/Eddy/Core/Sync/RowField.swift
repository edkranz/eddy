import Foundation

/// M2 name for M1's row error, so `RowFieldError.missing("id")` and `RowError.missing("id")` are the same value.
typealias RowFieldError = RowError

/// Typed access to sync rows for M2 code (contracts §3: snake_case keys, ISO-8601 UTC with milliseconds).
/// A thin adapter over M1's `Row` accessors and `ISO8601`, so both read and write rows identically.
enum RowField {
    static func iso(_ date: Date) -> JSONValue { .from(date) }
    static func isoOrNull(_ date: Date?) -> JSONValue { .from(date) }
    static func id(_ uuid: UUID) -> JSONValue { .string(uuid.wireString) }

    static func string(_ row: Row, _ key: String) -> String? { row.string(key) }

    static func double(_ row: Row, _ key: String) -> Double? {
        if case .string(let text)? = row[key] { return Double(text) }
        return row.double(key)
    }

    static func int(_ row: Row, _ key: String) -> Int? { double(row, key).flatMap { Int(exactly: $0.rounded()) } }
    static func date(_ row: Row, _ key: String) -> Date? { row.date(key) }
    static func uuid(_ row: Row, _ key: String) throws -> UUID { try row.requireUUID(key) }
}
