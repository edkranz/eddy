import Foundation

/// RFC 9562 UUID version 7: 48-bit Unix epoch milliseconds, then random bits.
/// IDs sort by creation time, which keeps SQLite primary-key inserts cheap.
enum UUIDv7 {
    static func make(at date: Date = .now) -> UUID {
        let millis = UInt64(max(0, date.timeIntervalSince1970 * 1000))
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<6 {
            bytes[i] = UInt8((millis >> (8 * (5 - i))) & 0xFF)
        }
        var rng = SystemRandomNumberGenerator()
        for i in 6..<16 {
            bytes[i] = UInt8.random(in: 0...255, using: &rng)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x70   // version 7
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 4122 variant
        let t = (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                 bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])
        return UUID(uuid: t)
    }

    /// Lowercase string form, as used on the wire.
    static func string(at date: Date = .now) -> String {
        make(at: date).wireString
    }
}

extension UUID {
    /// Lowercase form used in every REST body and sync row.
    var wireString: String { uuidString.lowercased() }
}
