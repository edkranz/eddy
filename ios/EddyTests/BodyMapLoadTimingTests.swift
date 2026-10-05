import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Eddy

/// Timings for the body map's first show (printed as "BODYMAP-TIMING …" lines in the test log).
@MainActor
@Suite(.serialized)
struct BodyMapLoadTimingTests {
    private func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    static let muscles = BodyMapArtworkTests.canonical.map {
        MuscleMapping(id: $0, name: $0, regionIds: ["front:\($0)", "back:\($0)"])
    }
    static let recovery = Dictionary(uniqueKeysWithValues: muscles.enumerated().map { ($1.id, Double($0 * 4)) })

    /// Host the map in a window, lay it out and force a full render, like the first frame on screen.
    private func show(_ view: some View, size: CGSize) throws -> Duration {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        return ContinuousClock().measure {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
            let host = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
            _ = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            window.isHidden = true
        }
    }

    @Test func firstShow() throws {
        let recoverySize = CGSize(width: 370, height: 352)
        let first = try show(AnatomyBodyMap(muscles: Self.muscles, recovery: Self.recovery), size: recoverySize)
        let mini = try show(AnatomyBodyMap(muscles: Self.muscles, recovery: Self.recovery,
                                       options: BodyMapOptions(interactive: false, showsLabels: false)),
                        size: CGSize(width: 126, height: 120))
        var warm: [Double] = []
        for _ in 0..<5 {
            try warm.append(ms(show(AnatomyBodyMap(muscles: Self.muscles, recovery: Self.recovery), size: recoverySize)))
        }
        print("BODYMAP-TIMING first-show recovery=\(ms(first)) today-mini=\(ms(mini)) warm-median=\(warm.sorted()[2]) ms")
    }

    @Test func figureBuild() {
        var runs: [Double] = []
        for _ in 0..<5 {
            runs.append(ms(ContinuousClock().measure {
                _ = BodyMapArt.makeFront()
                _ = BodyMapArt.makeBack()
            }))
        }
        print("BODYMAP-TIMING figure-build first=\(runs[0]) median=\(runs.sorted()[2]) ms")
    }

    @Test func hitTest() throws {
        let back = BodyMapFigure.back
        let rear = try #require(back.region("rear_delts"))
        let above = CGPoint(x: rear.label.x, y: rear.bounds.minY - 6)
        let direct = ContinuousClock().measure { _ = back.hitTest(rear.label, tolerance: 12) }
        let near = ContinuousClock().measure { _ = back.hitTest(above, tolerance: 12) }
        print("BODYMAP-TIMING hit-test direct=\(ms(direct)) near-miss=\(ms(near)) ms")
    }
}
