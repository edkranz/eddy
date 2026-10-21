import Foundation

/// Swift mirror of the TemplateDoc zod schema (contracts §8). Stored in routines.doc and planned_workouts.doc.
struct TemplateDoc: Codable, Equatable, Hashable, Sendable {
    var v: Int = 1
    /// Deprecated and ignored: the follow-along player is gone, timed sets use the live workout's hold timer. Still
    /// decoded and encoded so older docs round-trip unchanged.
    var guided: Bool?
    /// The routine's (or plan's) default rest: items without their own `rest_s` use it, then Settings' default rest
    /// (`RestDefaults.resolve`).
    var restS: Int?
    var blocks: [TemplateBlock]

    init(guided: Bool? = nil, restS: Int? = nil, blocks: [TemplateBlock]) {
        self.v = 1
        self.guided = guided
        self.restS = restS
        self.blocks = blocks
    }

    enum CodingKeys: String, CodingKey {
        case v, guided, restS = "rest_s", blocks
    }

    /// The doc's `rest_s` bounds (the server's, like `default_rest_s`).
    static let restRange = 0...900

    /// A doc with a single empty main block. Not valid for the server until an item is added.
    static var empty: TemplateDoc { TemplateDoc(blocks: [TemplateBlock(kind: .main, items: [])]) }

    /// Every item across blocks, in display order.
    var allItems: [TemplateItem] { blocks.flatMap(\.items) }

    enum ValidationError: Error, Equatable {
        case unsupportedVersion(Int)
        case noBlocks
        case itemWithoutSets(exerciseId: String)
        case rirOutOfRange(Int)
        case restOutOfRange(Int)
    }

    /// Mirrors the zod constraints so the app never writes a doc the server would reject.
    func validate() throws {
        guard v == 1 else { throw ValidationError.unsupportedVersion(v) }
        guard !blocks.isEmpty else { throw ValidationError.noBlocks }
        if let restS, !Self.restRange.contains(restS) { throw ValidationError.restOutOfRange(restS) }
        for item in allItems {
            guard !item.sets.isEmpty else { throw ValidationError.itemWithoutSets(exerciseId: item.exerciseId) }
            for s in item.sets {
                if let r = s.rirTarget, !(0...5).contains(r) { throw ValidationError.rirOutOfRange(r) }
            }
        }
    }
}

/// Which rest a set gets: the item's own, else the routine's (or plan's) default, else Settings' default rest.
enum RestDefaults {
    static func resolve(item: Int?, routine: Int?, settings: Int) -> Int {
        item ?? routine ?? settings
    }

    /// The rest menus' choices, in seconds (0 = off).
    static let choices = [0, 30, 45, 60, 90, 120, 150, 180, 240, 300]

    /// "Off", "45 s", "2:00".
    static func label(_ seconds: Int) -> String {
        seconds == 0 ? "Off" : TimeText.short(Double(seconds))
    }
}

struct TemplateBlock: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable { case warmup, main, cooldown }
    var kind: Kind
    var items: [TemplateItem]
}

struct TemplateItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Local-only identity for SwiftUI lists; not encoded.
    var id = UUID()
    var exerciseId: String
    var superset: String?
    var restS: Int?
    var notes: String?
    var sets: [TemplateSet]

    init(exerciseId: String, superset: String? = nil, restS: Int? = nil, notes: String? = nil, sets: [TemplateSet]) {
        self.exerciseId = exerciseId
        self.superset = superset
        self.restS = restS
        self.notes = notes
        self.sets = sets
    }

    enum CodingKeys: String, CodingKey {
        case exerciseId = "exercise_id", superset, restS = "rest_s", notes, sets
    }

    static func == (a: TemplateItem, b: TemplateItem) -> Bool {
        a.exerciseId == b.exerciseId && a.superset == b.superset && a.restS == b.restS
            && a.notes == b.notes && a.sets == b.sets
    }
    func hash(into h: inout Hasher) {
        h.combine(exerciseId); h.combine(superset); h.combine(restS); h.combine(notes); h.combine(sets)
    }
}

struct TemplateSet: Codable, Equatable, Hashable, Sendable {
    var type: SetType
    var repsMin: Int?
    var repsMax: Int?
    /// This set's aim inside the range (double progression's per-set reps, e.g. 9/9/8), written by the coach.
    var repsTarget: Int?
    var weightKg: Double?
    var addedKg: Double?
    var assistKg: Double?
    var holdS: Double?
    /// The top of a hold range (`holdS` is the bottom); the engine's cap for a loaded hold.
    var holdSMax: Double?
    /// The coach scheduled a max test: copied to `WorkoutSet.isMaxTest` when the plan or routine starts.
    var maxTest: Bool?
    var durationS: Double?
    var distanceM: Double?
    var rirTarget: Int?

    init(type: SetType = .normal, repsMin: Int? = nil, repsMax: Int? = nil, weightKg: Double? = nil,
         addedKg: Double? = nil, assistKg: Double? = nil, holdS: Double? = nil, durationS: Double? = nil,
         distanceM: Double? = nil, rirTarget: Int? = nil, repsTarget: Int? = nil, holdSMax: Double? = nil,
         maxTest: Bool? = nil) {
        self.holdSMax = holdSMax; self.maxTest = maxTest
        self.type = type; self.repsMin = repsMin; self.repsMax = repsMax; self.repsTarget = repsTarget
        self.weightKg = weightKg
        self.addedKg = addedKg; self.assistKg = assistKg; self.holdS = holdS; self.durationS = durationS
        self.distanceM = distanceM; self.rirTarget = rirTarget
    }

    enum CodingKeys: String, CodingKey {
        case type
        case repsMin = "reps_min", repsMax = "reps_max", repsTarget = "reps_target", weightKg = "weight_kg", addedKg = "added_kg"
        case assistKg = "assist_kg", holdS = "hold_s", holdSMax = "hold_s_max", maxTest = "max_test", durationS = "duration_s", distanceM = "distance_m"
        case rirTarget = "rir_target"
    }
}

/// A model's decoded JSON column, kept while its bytes are unchanged (a plan's engine warnings: read by Today's plan
/// card and "This week" on every redraw). Main-context models only. The first stored property is an `Int` on purpose:
/// build 14 (Swift 6.4, -O) miscompiled a small class whose first stored property was a resilient type.
final class DecodedJSONMemo<Value: Decodable> {
    /// Decodes made (tests).
    private(set) var decodes = 0
    private var data: Data?
    private var value: Value?

    /// The decoded value, or `fallback` when the bytes do not decode.
    func value(for data: Data, fallback: Value) -> Value {
        if let cached = self.data, cached == data { return value ?? fallback }
        decodes += 1
        let decoded = try? JSONDecoder().decode(Value.self, from: data)
        self.data = data
        value = decoded
        return decoded ?? fallback
    }
}

/// A model's decoded `TemplateDoc`, kept while its JSON bytes are unchanged: views read a plan's or a routine's doc
/// several times per render, and decoding is far dearer than comparing the bytes. Main-context models only.
final class TemplateDocMemo {
    private var data: Data?
    private var doc: TemplateDoc?
    /// Decodes made (tests).
    private(set) var decodes = 0

    func doc(for data: Data) -> TemplateDoc? {
        if let cached = self.data, cached == data { return doc }
        decodes += 1
        let decoded = try? JSONDecoder().decode(TemplateDoc.self, from: data)
        self.data = data
        doc = decoded
        return decoded
    }
}
