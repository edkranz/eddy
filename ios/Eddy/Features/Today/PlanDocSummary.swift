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
        if let holdS, let s = Int(safely: holdS) { parts.append("\(s) s hold") }
        if let durationS, let s = Int(safely: durationS) { parts.append(durationS >= 120 ? "\(s / 60) min" : "\(s) s") }
        if let distanceM { parts.append(formatter.distance(meters: distanceM)) }
        if let weightKg { parts.append(formatter.format(kg: weightKg)) }
        if let addedKg { parts.append("+\(formatter.format(kg: addedKg))") }
        if let assistKg { parts.append("−\(formatter.format(kg: assistKg)) assist") }
        if showRIR, let rirTarget { parts.append("RIR \(rirTarget)") }
        return parts.isEmpty ? "1 set" : parts.joined(separator: " · ")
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
