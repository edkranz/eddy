import SwiftUI

/// Reads the path data written by ios/scripts/bodymap/generate.py: absolute `M x y`, `L x y`,
/// `C x1 y1 x2 y2 x y` and `Z`, every token separated by a space. Returns nil for anything else.
enum BodyMapPathParser {
    static func parse(_ d: String) -> Path? {
        var tokens = d.split(separator: " ")[...]
        guard !tokens.isEmpty else { return nil }
        var path = Path()
        var started = false

        func numbers(_ n: Int) -> [CGFloat]? {
            guard tokens.count >= n else { return nil }
            var out: [CGFloat] = []
            out.reserveCapacity(n)
            for _ in 0..<n {
                guard let v = Double(tokens.removeFirst()) else { return nil }
                out.append(CGFloat(v))
            }
            return out
        }

        while let command = tokens.popFirst() {
            switch command {
            case "M":
                guard let v = numbers(2) else { return nil }
                path.move(to: CGPoint(x: v[0], y: v[1]))
                started = true
            case "L":
                guard started, let v = numbers(2) else { return nil }
                path.addLine(to: CGPoint(x: v[0], y: v[1]))
            case "C":
                guard started, let v = numbers(6) else { return nil }
                path.addCurve(to: CGPoint(x: v[4], y: v[5]), control1: CGPoint(x: v[0], y: v[1]),
                              control2: CGPoint(x: v[2], y: v[3]))
            case "Z":
                guard started else { return nil }
                path.closeSubpath()
            default:
                return nil
            }
        }
        return path
    }
}
