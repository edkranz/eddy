import Foundation

extension Int {
    /// `Int(x)` traps on NaN, ±infinity and values outside Int's range, in Release too; typed or synced numbers can be
    /// any of those ("nan", 19 nines, a plan's unbounded hold). Nil instead. Truncates toward zero, like `Int(x)`.
    init?(safely x: Double) {
        guard x.isFinite, abs(x) < 1e15 else { return nil }
        self.init(x)
    }
}
