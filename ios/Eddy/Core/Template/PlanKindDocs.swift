import Foundation

/// What a plan is (`planned_workouts.kind`, rest-and-run spec §3.1). A row from a server without the column is a
/// strength session. A kind this build doesn't know is not displayable (`PlannedWorkout.kindValue` is nil).
enum PlanKind: String, Codable, Sendable, CaseIterable {
    case strength, run, rest
}

/// Swift mirror of the RunDoc zod schema (spec §3.2): a planned run's targets. Decoded leniently: a field of the wrong
/// type reads as absent instead of failing the whole doc, and an unknown `type` is kept (its title is "Run").
struct RunDoc: Codable, Equatable, Hashable, Sendable {
    enum RunType: String, CaseIterable, Sendable {
        case easy, recovery, tempo, intervals, long, race
    }

    /// Target pace in min:sec per km ("5:15").
    struct Pace: Codable, Equatable, Hashable, Sendable {
        var from: String
        var to: String
    }

    var v: Int = 1
    /// `RunType` raw value; kept as written so an unknown type still decodes.
    var type: String
    var distanceKm: Double?
    var durationMin: Double?
    var pace: Pace?
    var hrZone: Int?
    var description: String?
    var notes: String?

    init(type: RunType, distanceKm: Double? = nil, durationMin: Double? = nil, pace: Pace? = nil, hrZone: Int? = nil,
         description: String? = nil, notes: String? = nil) {
        self.type = type.rawValue
        self.distanceKm = distanceKm
        self.durationMin = durationMin
        self.pace = pace
        self.hrZone = hrZone
        self.description = description
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey {
        case v, type, pace, description, notes
        case distanceKm = "distance_km", durationMin = "duration_min", hrZone = "hr_zone"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 1
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? ""
        distanceKm = (try? c.decodeIfPresent(Double.self, forKey: .distanceKm)) ?? nil
        durationMin = (try? c.decodeIfPresent(Double.self, forKey: .durationMin)) ?? nil
        pace = (try? c.decodeIfPresent(Pace.self, forKey: .pace)) ?? nil
        hrZone = (try? c.decodeIfPresent(Int.self, forKey: .hrZone)) ?? nil
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? nil
        notes = (try? c.decodeIfPresent(String.self, forKey: .notes)) ?? nil
    }

    var runType: RunType? { RunType(rawValue: type) }

    /// The card's title: "Easy run", "Intervals", "Race".
    var title: String {
        switch runType {
        case .easy: "Easy run"
        case .recovery: "Recovery run"
        case .tempo: "Tempo run"
        case .intervals: "Intervals"
        case .long: "Long run"
        case .race: "Race"
        case nil: "Run"
        }
    }

    /// The spec's validity rule: at least one of a distance, a duration or a description.
    var hasTarget: Bool {
        distanceKm != nil || durationMin != nil || !(description ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Swift mirror of the RestDoc zod schema (spec §3.3).
struct RestDoc: Codable, Equatable, Hashable, Sendable {
    var v: Int = 1
    var note: String?

    init(note: String? = nil) {
        self.note = note
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 1
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? nil
    }

    /// The note, trimmed, or nil when empty.
    var trimmedNote: String? {
        let text = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// The figures of a Health run matched to a plan (`ImportedActivity`), as values.
struct RunActuals: Equatable, Hashable, Sendable {
    var distanceM: Double?
    var durationS: Double
    var hrAvg: Double?
}

extension ImportedActivity {
    var runActuals: RunActuals { RunActuals(distanceM: distanceM, durationS: duration, hrAvg: hrAvg) }
}

/// A run plan's text (Today's run card, notifications): targets and, once matched, the run against them. Pure, so
/// the card works it out once per plan and run, not on every redraw. Distances and paces follow the user's units.
enum RunFormat {
    static let metersPerMile = 1609.344

    /// "8 km · 45 min · 5:15–5:30/km", "8 km · Zone 2", or nil when the doc names no distance, time, pace or zone.
    static func targets(_ doc: RunDoc, units: UnitSystem) -> String? {
        let parts = targetParts(doc, units: units)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func targetParts(_ doc: RunDoc, units: UnitSystem) -> [String] {
        var parts: [String] = []
        if let km = doc.distanceKm { parts.append(distance(meters: km * 1000, units: units, maxFractionDigits: 1)) }
        if let minutes = doc.durationMin { parts.append("\(UnitFormatter.trim(minutes)) min") }
        if let pace = doc.pace, let range = paceRange(pace, units: units) { parts.append(range) }
        if let zone = doc.hrZone { parts.append("Zone \(zone)") }
        return parts
    }

    /// "Ran 8.2 km · 42:10 · 5:08/km" (with "· 152 bpm" when the plan targets a heart-rate zone).
    static func actual(_ run: RunActuals, doc: RunDoc?, units: UnitSystem) -> String {
        var parts: [String] = []
        if let meters = run.distanceM, meters > 0 { parts.append(distance(meters: meters, units: units, maxFractionDigits: 1)) }
        parts.append(clock(run.durationS))
        if let meters = run.distanceM, meters > 0, run.durationS > 0 {
            parts.append(pace(secondsPerKm: run.durationS / (meters / 1000), units: units))
        }
        if doc?.hrZone != nil, let hr = run.hrAvg, hr > 0 { parts.append("\(Int(hr.rounded())) bpm") }
        return "Ran " + parts.joined(separator: " · ")
    }

    /// "Planned 8 km · 45 min → Ran 8.2 km · 42:10 · 5:08/km"; just the run when the doc has no targets.
    static func comparison(_ doc: RunDoc?, run: RunActuals, units: UnitSystem) -> String {
        let ran = actual(run, doc: doc, units: units)
        guard let doc, let planned = targets(doc, units: units) else { return ran }
        return "Planned \(planned) → \(ran)"
    }

    /// "8 km", "8.2 km", "5 mi".
    static func distance(meters: Double, units: UnitSystem, maxFractionDigits: Int) -> String {
        units == .metric
            ? "\(UnitFormatter.trim(meters / 1000, maxFractionDigits: maxFractionDigits)) km"
            : "\(UnitFormatter.trim(meters / metersPerMile, maxFractionDigits: maxFractionDigits)) mi"
    }

    /// "42:10", "1:02:10".
    static func clock(_ seconds: Double) -> String {
        let total = Int(safely: seconds.rounded()) ?? 0
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "5:08/km" or "8:16/mi". Whole seconds, rounded down (308.5 s/km is 5:08).
    static func pace(secondsPerKm: Double, units: UnitSystem) -> String {
        let perUnit = units == .metric ? secondsPerKm : secondsPerKm * metersPerMile / 1000
        let total = Int(safely: perUnit.rounded(.down)) ?? 0
        return String(format: "%d:%02d", total / 60, total % 60) + (units == .metric ? "/km" : "/mi")
    }

    /// "5:15–5:30/km", "5:15/km" when both ends match, or nil when either end is not m:ss.
    static func paceRange(_ pace: RunDoc.Pace, units: UnitSystem) -> String? {
        guard let from = seconds(pace.from), let to = seconds(pace.to) else { return nil }
        let a = Self.pace(secondsPerKm: Double(from), units: units)
        let b = Self.pace(secondsPerKm: Double(to), units: units)
        let suffix = units == .metric ? "/km" : "/mi"
        let left = String(a.dropLast(suffix.count))
        return a == b ? a : "\(left)–\(b)"
    }

    /// "5:15" → 315; nil unless m:ss with 0–59 seconds.
    static func seconds(_ mss: String) -> Int? {
        let parts = mss.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 2, let m = Int(parts[0]), let s = Int(parts[1]), m >= 0, (0...59).contains(s)
        else { return nil }
        return m * 60 + s
    }
}
