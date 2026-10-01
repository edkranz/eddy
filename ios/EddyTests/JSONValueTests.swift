import Foundation
import Testing
@testable import Eddy

struct JSONValueTests {
    @Test func roundTripsEveryKind() throws {
        let text = #"{"a":null,"b":true,"c":3,"d":2.5,"e":"x","f":[1,"y"],"g":{"h":false}}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value.objectValue?["a"] == .null)
        #expect(value.objectValue?["b"] == .bool(true))
        #expect(value.objectValue?["c"] == .number(3))
        #expect(value.objectValue?["d"] == .number(2.5))
        #expect(value.objectValue?["f"] == .array([.number(1), .string("y")]))
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(again == value)
    }

    @Test func integersEncodeWithoutFraction() throws {
        let data = try JSONEncoder().encode(JSONValue.number(120))
        #expect(String(data: data, encoding: .utf8) == "120")
    }

    @Test func boolIsNotDecodedAsNumber() throws {
        let v = try JSONDecoder().decode(JSONValue.self, from: Data("true".utf8))
        #expect(v == .bool(true))
        #expect(v.intValue == nil)
    }

    @Test func rowAccessors() {
        let row: Row = [
            "name": .string("Bench"), "sort": .number(2), "flag": .number(1),
            "at": .string("2026-09-30T10:00:00.000Z"), "id": .string("0192a000-0000-7000-8000-000000000001"),
        ]
        #expect(row.string("name") == "Bench")
        #expect(row.int("sort") == 2)
        #expect(row.bool("flag") == true)                 // 0/1 tolerated
        #expect(row.date("at") == t0)
        #expect(row.uuid("id")?.wireString == "0192a000-0000-7000-8000-000000000001")
        #expect(row.string("missing") == nil)
        #expect(throws: RowError.missing("missing")) { try row.requireString("missing") }
    }

    @Test func jsonColumnAcceptsValueOrEncodedString() {
        let asValue: Row = ["m": .array([.object(["muscle_id": .string("chest"), "role": .string("primary")])])]
        let asString: Row = ["m": .string(#"[{"muscle_id":"chest","role":"primary"}]"#)]
        let expected = [ExerciseMuscle(muscleId: "chest", role: .primary)]
        #expect(asValue.json("m", as: [ExerciseMuscle].self) == expected)
        #expect(asString.json("m", as: [ExerciseMuscle].self) == expected)
        #expect(Row().json("m", as: [ExerciseMuscle].self) == nil)
    }

    @Test func encodesCodableIntoTree() throws {
        let v = try JSONValue.encode(PlateSpec(kg: 20, count: 2))
        #expect(v == .object(["kg": .number(20), "count": .number(2)]))
        #expect(try v.decode(PlateSpec.self) == PlateSpec(kg: 20, count: 2))
    }
}
