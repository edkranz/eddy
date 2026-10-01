import Foundation
import SwiftData

/// Local-only record of a row the server rejected on push (contracts §5 `rejected`).
///
/// The row itself stays on the device with `needsSync` cleared, so it is not re-sent on every sync.
/// Editing the row (`touch`) marks it dirty again; the next push retries it, and this entry is removed
/// once the server accepts it (or updated if it is rejected again). Settings shows the count.
@Model
final class RejectedChange {
    /// "table/id".
    @Attribute(.unique) var key: String
    var table: String
    var rowId: String
    var reason: String
    var rejectedAt: Date

    init(table: String, rowId: String, reason: String, rejectedAt: Date = .now) {
        self.key = Self.key(table: table, id: rowId)
        self.table = table; self.rowId = rowId; self.reason = reason; self.rejectedAt = rejectedAt
    }

    static func key(table: String, id: String) -> String { "\(table)/\(id)" }

    static func find(table: String, id: String, in context: ModelContext) throws -> RejectedChange? {
        let key = key(table: table, id: id)
        var d = FetchDescriptor<RejectedChange>(predicate: #Predicate { $0.key == key })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}
