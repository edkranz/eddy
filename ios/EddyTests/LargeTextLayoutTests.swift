import SwiftUI
import Testing
import UIKit
@testable import Eddy

/// Layouts that must hold at the default and the accessibility text sizes: the button pair grows instead of
/// overlapping what follows, inputs widen for their figures, and the set table fits a 375 pt phone.
@MainActor
struct LargeTextLayoutTests {
    static func size(_ view: some View, width: CGFloat, typeSize: DynamicTypeSize = .large) -> CGSize {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, typeSize))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    // MARK: Buttons

    private func pair() -> some View {
        EddyButtonPair {
            EddyButton("Start") {}
        } secondary: {
            EddyButton("Skip", kind: .secondary) {}
        }
    }

    @Test func buttonPairIsOneRowAtTheDefaultSize() {
        #expect(Self.size(pair(), width: 335).height == EddyLayout.minTap)
    }

    @Test(arguments: [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5])
    func buttonPairStacksAndGrowsAtAccessibilitySizes(typeSize: DynamicTypeSize) {
        let start = Self.size(EddyButton("Start") {}, width: 335, typeSize: typeSize).height
        let skip = Self.size(EddyButton("Skip", kind: .secondary) {}, width: 335, typeSize: typeSize).height
        // Stacked, 6 pt apart: tall enough for both, so nothing below is overlapped.
        #expect(Self.size(pair(), width: 335, typeSize: typeSize).height >= start + skip + 6)
    }

    @Test func aLongButtonPairStacksRatherThanTruncating() {
        let suggestion = MobilitySuggestion(templateId: "t", templateName: "Hip Opener Flow", deficits: [])
        let short = MobilitySuggestion(templateId: "t", templateName: "Hips", deficits: [])
        let card = { (s: MobilitySuggestion) in
            MobilitySuggestionCard(suggestion: s, muscleName: { $0 }, onStart: {}, onDismiss: {})
        }
        #expect(Self.size(card(short), width: 335).height == EddyLayout.minTap)
        #expect(Self.size(card(suggestion), width: 335).height >= EddyLayout.minTap * 2 + 6)
    }

    // MARK: Chips and warnings

    /// A one-letter weekday chip (GTG editor) is still a 44 × 44 pt target.
    @Test func chipsAreAtLeastATapTarget() {
        let chip = Self.size(EddyChip(title: "M", isSelected: false) {}, width: 300)
        #expect(chip.width >= EddyLayout.minTap)
        #expect(chip.height >= EddyLayout.minTap)
    }

    /// The warning's "!" box grows with its glyph.
    @Test func warningBangScalesWithText() {
        #expect(Self.size(EddyBang(), width: 300).width == 14)
        #expect(Self.size(EddyBang(), width: 300, typeSize: .accessibility3).width > 14)
    }

    // MARK: Inputs

    /// A number field widens for its figure at large sizes instead of clipping it.
    @Test func numericFieldWidensForItsFigureAtAccessibilitySizes() {
        let field = NumericField(placeholder: "kg", initial: "102.5") { _ in }
        let text = Text("102.5").font(.eddy(.data))
        let needed = Self.size(text, width: 300, typeSize: .accessibility5).width
        #expect(Self.size(field, width: 300, typeSize: .accessibility5).width >= needed)
    }

    // MARK: Set table

    func row(tracking: TrackingType, typeSize: DynamicTypeSize = .large) throws -> CGSize {
        let context = try makeContext()
        let session = try WorkoutSession.startEmpty(in: context)
        let set = WorkoutSet(workoutExerciseId: UUID(), sort: 0)
        set.addedKg = 20
        set.weightKg = 102.5
        set.reps = 12
        set.rir = 2
        let view = SetRowView(set: set, label: "1", tracking: tracking, previous: nil,
                              formatter: UnitFormatter(system: .metric), bands: [], idSuffix: "0-0",
                              session: session, showRIR: true, onCompleted: {})
        return Self.size(view, width: Self.rowWidth, typeSize: typeSize)
    }

    /// A 375 pt phone (iPhone SE, mini) less the 20 pt gutters.
    static let rowWidth: CGFloat = 335

    @Test(arguments: [TrackingType.weightReps, .bodyweightReps, .repsPerSide, .distanceDuration])
    func setRowFitsA375PointPhoneWithRIR(tracking: TrackingType) throws {
        #expect(try row(tracking: tracking).width <= Self.rowWidth)
    }

    @Test(arguments: [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5])
    func setRowFitsAtAccessibilitySizes(typeSize: DynamicTypeSize) throws {
        #expect(try row(tracking: .bodyweightReps, typeSize: typeSize).width <= Self.rowWidth)
        #expect(try row(tracking: .weightReps, typeSize: typeSize).width <= Self.rowWidth)
    }
}
