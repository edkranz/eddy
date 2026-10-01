import MuscleMap
import SwiftUI

/// BodyMapView backed by MuscleMap 1.6.x (MIT). Sub-groups are shown so front delts,
/// serratus and hip flexors get their own colour.
struct MuscleMapBodyView: BodyMapView {
    let side: BodyMapSide
    let female: Bool
    let index: MuscleMapIndex
    let recovery: [String: Double]
    let onSelect: ([String]) -> Void

    init(side: BodyMapSide, female: Bool, muscles: [MuscleMapping], recovery: [String: Double],
         onSelect: @escaping ([String]) -> Void) {
        self.side = side
        self.female = female
        self.index = MuscleMapIndex(muscles: muscles)
        self.recovery = recovery
        self.onSelect = onSelect
    }

    var body: some View {
        coloured()
            .onMuscleSelected { muscle, _ in
                let ids = index.canonicalMuscles(tappedRegion: muscle.rawValue, side: side)
                if !ids.isEmpty { onSelect(ids) }
            }
            .aspectRatio(0.55, contentMode: .fit)
            .accessibilityLabel("\(side.title) body recovery map")
    }

    private func coloured() -> MuscleMap.BodyView {
        var view = MuscleMap.BodyView(gender: female ? .female : .male, side: side == .front ? .front : .back)
            .showSubGroups()
        for (region, pct) in index.fills(side: side, recovery: recovery).sorted(by: { $0.key < $1.key }) {
            guard let muscle = MuscleMap.Muscle(rawValue: region) else { continue }
            view = view.highlight(muscle, color: RecoveryColor.color(for: pct))
        }
        return view
    }
}
