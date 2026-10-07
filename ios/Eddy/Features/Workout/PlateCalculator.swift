import Foundation

/// Result of loading a barbell.
struct PlateLoad: Equatable, Sendable {
    /// Plates for ONE side, heaviest first.
    var perSide: [Double]
    /// Bar plus both sides.
    var totalKg: Double
    /// target − total. Positive when the target cannot be reached exactly; negative when below the bar.
    var remainderKg: Double
    var isExact: Bool { abs(remainderKg) < 0.001 }
}

/// Picks plates per side from a limited inventory. Exhaustive search (inventories are tiny),
/// maximising the loaded weight without exceeding the target, then minimising the plate count.
/// Works in grams to avoid floating-point drift (1.25 kg plates).
enum PlateCalculator {
    static func load(targetKg: Double, barKg: Double, plates: [PlateSpec]) -> PlateLoad {
        let targetSide = Int(safely: ((targetKg - barKg) / 2 * 1000).rounded(.down)) ?? 0
        guard targetSide > 0 else {
            return PlateLoad(perSide: [], totalKg: barKg, remainderKg: targetKg - barKg)
        }
        let kinds = plates
            .filter { $0.kg > 0 && $0.count > 0 }
            .map { (grams: Int(($0.kg * 1000).rounded()), count: $0.count) }
            .sorted { $0.grams > $1.grams }
        var suffixCapacity = [Int](repeating: 0, count: kinds.count + 1)
        for i in stride(from: kinds.count - 1, through: 0, by: -1) {
            suffixCapacity[i] = suffixCapacity[i + 1] + kinds[i].grams * kinds[i].count
        }

        var bestLoaded = 0
        var bestPlates: [Int] = []
        var current: [Int] = []

        func search(_ i: Int, _ remaining: Int) {
            let loaded = targetSide - remaining
            if loaded > bestLoaded || (loaded == bestLoaded && current.count < bestPlates.count) {
                bestLoaded = loaded
                bestPlates = current
            }
            if remaining == 0 || i == kinds.count { return }
            // Cannot beat the best even using every remaining plate.
            if loaded + min(remaining, suffixCapacity[i]) < bestLoaded { return }
            if bestLoaded == targetSide && current.count >= bestPlates.count { return }
            let kind = kinds[i]
            let maxN = min(kind.count, remaining / kind.grams)
            for n in stride(from: maxN, through: 0, by: -1) {
                current.append(contentsOf: repeatElement(kind.grams, count: n))
                search(i + 1, remaining - n * kind.grams)
                current.removeLast(n)
            }
        }
        search(0, targetSide)

        let perSide = bestPlates.map { Double($0) / 1000 }
        let total = barKg + 2 * perSide.reduce(0, +)
        return PlateLoad(perSide: perSide, totalKg: total, remainderKg: ((targetKg - total) * 1000).rounded() / 1000)
    }
}
