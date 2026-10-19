import Foundation

/// A GTG program's sets today, as the Today card and the GTG day Live Activity show them (spec §4 C).
enum GTGProgressText {
    /// "3 done · 3 more fit · 9 planned" once the sets that still fit today can no longer reach the plan; otherwise
    /// "4/9 sets", or "4 sets" without a plan.
    static func sets(done: Int, stillFit: Int?, planned: Int?) -> String {
        guard let planned, planned > 0 else { return "\(done) \(done == 1 ? "set" : "sets")" }
        if let stillFit, stillFit > 0, done + stillFit < planned {
            return "\(done) done · \(stillFit) more fit · \(planned) planned"
        }
        return "\(done)/\(planned) sets"
    }
}
