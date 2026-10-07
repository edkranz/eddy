import CoreGraphics
import Testing
import UIKit
@testable import Eddy

/// The UIKit body map: taps land on the right muscle at any zoom and pan, names only appear when zoomed,
/// panning only when zoomed, and the map draws (in grey) before any training state exists.
@MainActor
struct BodyMapScrollViewTests {
    static let mappings = BodyMapArtworkTests.canonical.map {
        MuscleMapping(id: $0, name: $0.replacingOccurrences(of: "_", with: " ").capitalized,
                      regionIds: ["front:\($0)", "back:\($0)"].filter { BodyMapIndex.parse($0) != nil })
    }

    private func makeMap(recovery: [String: Double] = [:], options: BodyMapOptions = BodyMapOptions())
        -> BodyMapScrollView {
        let view = BodyMapScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 372))
        let index = BodyMapIndex(muscles: Self.mappings)
        let names = Dictionary(uniqueKeysWithValues: Self.mappings.map { ($0.id, $0.name) })
        view.update(index: index, names: names, recovery: recovery, selected: [], options: options)
        view.layoutIfNeeded()
        return view
    }

    /// Where an artwork point is on screen (in the scroll view's coordinates) at the current zoom and pan.
    private func screenPoint(_ artPoint: CGPoint, side: BodyMapSide, in view: BodyMapScrollView) -> CGPoint {
        view.contentView.convert(view.contentLayout.toView(artPoint, side: side), to: view)
    }

    /// Zooms to `scale` and scrolls so `artPoint` sits at `screen` (in the visible bounds).
    private func zoom(_ view: BodyMapScrollView, to scale: CGFloat, keeping artPoint: CGPoint, side: BodyMapSide,
                      at screen: CGPoint) {
        view.setZoomScale(scale, animated: false)
        let content = view.contentLayout.toView(artPoint, side: side)
        let offset = CGPoint(x: content.x * scale - screen.x, y: content.y * scale - screen.y)
        let maxX = view.contentSize.width - view.bounds.width, maxY = view.contentSize.height - view.bounds.height
        view.contentOffset = CGPoint(x: min(max(offset.x, 0), maxX), y: min(max(offset.y, 0), maxY))
        view.layoutIfNeeded()
    }

    @Test func tapsSelectTheMuscleUnderTheFingerAt1x() throws {
        let view = makeMap()
        let chest = try #require(BodyMapFigure.front.region("chest"))
        #expect(view.muscles(at: screenPoint(chest.label, side: .front, in: view)) == ["chest"])
        let lats = try #require(BodyMapFigure.back.region("lats"))
        #expect(view.muscles(at: screenPoint(lats.label, side: .back, in: view)) == ["lats"])
        #expect(view.muscles(at: CGPoint(x: 2, y: 2)).isEmpty)
    }

    @Test func tapsAreMappedThroughZoomAndPan() throws {
        let view = makeMap()
        let lats = try #require(BodyMapFigure.back.region("lats"))
        zoom(view, to: 3, keeping: lats.label, side: .back, at: CGPoint(x: 120, y: 200))
        #expect(view.zoomScale == 3)
        #expect(view.contentOffset != .zero)
        let screen = screenPoint(lats.label, side: .back, in: view)
        // The visible point (bounds minus contentOffset) is where the finger is.
        #expect(abs(screen.x - view.contentOffset.x - 120) < 1 && abs(screen.y - view.contentOffset.y - 200) < 1)
        #expect(view.muscles(at: screen) == ["lats"])
        // A small muscle at full zoom.
        let serratus = try #require(BodyMapFigure.front.region("serratus"))
        zoom(view, to: 4, keeping: serratus.label, side: .front, at: CGPoint(x: 195, y: 186))
        #expect(view.muscles(at: screenPoint(serratus.label, side: .front, in: view)) == ["serratus"])
    }

    @Test func panningIsOnlyEnabledWhenZoomedIn() {
        let view = makeMap()
        #expect(!view.panGestureRecognizer.isEnabled)
        view.setZoomScale(2, animated: false)
        #expect(view.panGestureRecognizer.isEnabled)
        view.setZoomScale(1, animated: false)
        #expect(!view.panGestureRecognizer.isEnabled)
        #expect(view.maximumZoomScale == 4 && view.minimumZoomScale == 1 && view.bouncesZoom)
    }

    @Test func namesAppearOnlyOnceZoomedIn() throws {
        let view = makeMap()
        #expect(view.visibleLabelTexts.isEmpty)
        let chest = try #require(BodyMapFigure.front.region("chest"))
        zoom(view, to: 3, keeping: chest.label, side: .front, at: CGPoint(x: 195, y: 186))
        view.updateLabels(animated: false)
        #expect(view.visibleLabelTexts.contains("Chest"))
        // Labels stay 11 pt on screen: counter-scaled against the zoom.
        view.setZoomScale(1, animated: false)
        view.updateLabels(animated: false)
        #expect(view.visibleLabelTexts.isEmpty)
    }

    @Test func drawsNeutralUntilTrainingStateArrivesThenRecolours() {
        let view = makeMap()
        // No data yet: the theme's `muted` token (Grey Ledger §8).
        #expect(view.fillColor(ofRegion: "chest", side: .front) == EddyPalette.light.tokens.muted.cgColor())
        let index = BodyMapIndex(muscles: Self.mappings)
        view.update(index: index, names: [:], recovery: ["chest": 40], selected: [], options: BodyMapOptions())
        #expect(view.fillColor(ofRegion: "chest", side: .front) == RecoveryColor.cgColor(for: 40))
    }

    /// Each theme fills with its own ramp stops and its own `muted`.
    @Test func fillsFollowThePalette() {
        let view = makeMap()
        let index = BodyMapIndex(muscles: Self.mappings)
        for palette in [EddyPalette.book, .light, .dark] {
            view.update(index: index, names: [:], recovery: ["chest": 40], selected: [], options: BodyMapOptions(),
                        palette: palette)
            #expect(view.fillColor(ofRegion: "chest", side: .front)
                == RecoveryColor.cgColor(for: 40, stops: palette.recovery))
            #expect(view.fillColor(ofRegion: "biceps", side: .front) == palette.tokens.muted.cgColor())
        }
    }

    @Test func nonInteractiveMapIgnoresTouches() {
        let view = makeMap(options: BodyMapOptions(interactive: false, showsLabels: false))
        #expect(!view.isUserInteractionEnabled)
    }
}
