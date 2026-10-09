import Foundation

/// Display text for a plan's TemplateDoc (M1's `TemplateDoc` is the decoder; this only adds labels).
typealias PlanDocSummary = TemplateDoc

extension TemplateDoc {
    /// Decodes synced TemplateDoc JSON; nil when it cannot be read.
    static func decode(_ data: Data) -> TemplateDoc? {
        try? JSONDecoder().decode(TemplateDoc.self, from: data)
    }
}

extension TemplateSet {
    /// For example "6–10 reps · 60 kg · RIR 2" or "warm-up · 8 reps · 40 kg". Loads use the user's units.
    func label(formatter: UnitFormatter, showRIR: Bool = true) -> String {
        var parts: [String] = []
        switch type {
        case .warmup: parts.append("warm-up")
        case .drop: parts.append("drop set")
        case .failure: parts.append("to failure")
        case .negative: parts.append("negative")
        case .normal: break
        }
        switch (repsMin, repsMax) {
        case let (min?, max?) where min != max: parts.append("\(min)–\(max) reps")
        case let (reps?, _), let (nil, reps?): parts.append("\(reps) reps")
        default: break
        }
        // A hold is a set's time, read as the hold timer shows it ("20 s", "1:30").
        if let holdS { parts.append("\(TimeText.short(holdS)) hold") }
        if let durationS { parts.append(Self.plannedDuration(durationS)) }
        if let distanceM { parts.append(formatter.distance(meters: distanceM)) }
        if let weightKg { parts.append(formatter.format(kg: weightKg)) }
        if let addedKg { parts.append("+\(formatter.format(kg: addedKg))") }
        if let assistKg { parts.append("−\(formatter.format(kg: assistKg)) assist") }
        if showRIR, let rirTarget { parts.append("RIR \(rirTarget)") }
        return parts.isEmpty ? "1 set" : parts.joined(separator: " · ")
    }

    /// How long a time-based item (a row, a ride, a skip) is planned to go: whole minutes in words like a session
    /// ("5 min", "1 h 15 min", `TimeText.duration`), since nobody plans cardio to the second. Under a minute, or off
    /// the minute ("1:30"), it stays a set's time (`TimeText.short`): `duration` would round it to "2 min".
    static func plannedDuration(_ seconds: Double) -> String {
        seconds >= 60 && seconds.truncatingRemainder(dividingBy: 60) == 0
            ? TimeText.duration(seconds) : TimeText.short(seconds)
    }
}

extension TemplateItem {
    /// Consecutive identical sets collapse into one line: "3 × 6–10 reps · 60 kg · RIR 2".
    func setLines(formatter: UnitFormatter, showRIR: Bool = true) -> [String] {
        var lines: [(spec: TemplateSet, count: Int)] = []
        for var spec in sets {
            if !showRIR { spec.rirTarget = nil }
            if let last = lines.last, last.spec == spec {
                lines[lines.count - 1].count += 1
            } else {
                lines.append((spec, 1))
            }
        }
        return lines.map { "\($0.count) × \($0.spec.label(formatter: formatter, showRIR: showRIR))" }
    }

    var setLines: [String] { setLines(formatter: UnitFormatter(system: .metric)) }
}
