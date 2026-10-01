import Foundation
import Testing
@testable import Eddy

struct UUIDv7Tests {
    @Test func versionAndVariantBits() {
        let s = UUIDv7.string()
        let chars = Array(s)
        #expect(chars[14] == "7")                       // version nibble
        #expect("89ab".contains(chars[19]))             // RFC 4122 variant
        #expect(s == s.lowercased())
        #expect(s.count == 36)
    }

    @Test func encodesTimestampMillis() {
        let date = Date(timeIntervalSince1970: 1_790_000_000.123)
        let hex = UUIDv7.string(at: date).replacingOccurrences(of: "-", with: "").prefix(12)
        #expect(UInt64(hex, radix: 16) == 1_790_000_000_123)
    }

    @Test func sortsByCreationTime() {
        let a = UUIDv7.string(at: Date(timeIntervalSince1970: 1_000))
        let b = UUIDv7.string(at: Date(timeIntervalSince1970: 1_001))
        #expect(a < b)
    }

    @Test func uniqueWithinSameMillisecond() {
        let now = Date.now
        let ids = Set((0..<1000).map { _ in UUIDv7.string(at: now) })
        #expect(ids.count == 1000)
    }
}

struct ISO8601Tests {
    @Test func formatsUTCWithMillis() {
        let d = Date(timeIntervalSince1970: 1_790_000_000.123)
        #expect(ISO8601.string(from: d) == "2026-09-21T14:13:20.123Z")
    }

    @Test func parsesWithAndWithoutMillis() throws {
        let withMillis = try #require(ISO8601.date(from: "2026-09-30T21:04:05.123Z"))
        #expect(abs(withMillis.timeIntervalSince1970 - 1_790_802_245.123) < 0.0005)
        #expect(ISO8601.date(from: "2026-09-30T21:04:05Z")?.timeIntervalSince1970 == 1_790_802_245)
        #expect(ISO8601.date(from: "not a date") == nil)
    }

    @Test func roundTripsEveryMillisecond() throws {
        for ms in stride(from: 0, to: 1000, by: 7) {
            let text = String(format: "2026-09-30T21:04:05.%03dZ", ms)
            let date = try #require(ISO8601.date(from: text))
            #expect(ISO8601.string(from: date) == text)
        }
    }

    @Test func localDateUsesTimeZone() {
        let d = ISO8601.date(from: "2026-09-30T20:00:00.000Z")!
        #expect(ISO8601.localDate(d, timeZone: TimeZone(identifier: "Australia/Sydney")!) == "2026-10-01")
        #expect(ISO8601.localDate(d, timeZone: .gmt) == "2026-09-30")
    }
}
