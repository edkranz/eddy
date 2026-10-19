import CoreText
import SwiftUI
import Testing
import UIKit

/// A lock screen Live Activity gets at most 160 pt; taller content is cut off (spec §7.12). These lay out the real
/// lock screen views (compiled into this test bundle from EddyWidgets and Shared) in JetBrains Mono at the default and
/// the largest Dynamic Type sizes, on the narrowest lock screen (iPhone SE and mini) and a wide one.
@MainActor
struct LiveActivityLayoutTests {
    static let limit: CGFloat = 160
    static let widths: [CGFloat] = [343, 370]
    /// Past xLarge the lock screen caps the type, so the accessibility sizes must measure the same as xLarge.
    static let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxxLarge, .accessibility5]

    init() {
        LayoutFonts.register()
    }

    static func height(_ view: some View, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// The tallest layout over `widths` × `sizes`; logs each size's height at the narrowest width.
    static func tallest(_ view: some View, _ name: String) -> CGFloat {
        let bySize = sizes.map { "\($0): \(height(view, width: widths[0], size: $0).rounded(.up))" }
        print("Live Activity height, \(name): " + bySize.joined(separator: ", "))
        return widths.flatMap { width in sizes.map { height(view, width: width, size: $0) } }.max() ?? 0
    }

    // MARK: Workout

    static let attributes = WorkoutActivityAttributes(workoutId: "w1", workoutName: "Push A", startedAt: .now)

    static func workout(_ phase: WorkoutActivityAttributes.ContentState.Phase,
                        nextSetId: String? = "s3") -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            phase: phase, exerciseName: "Dips - Chest Version", setLabel: "Set 3/4",
            target: "80 kg × 6–8 @ RIR 2", previous: "Last: 80 kg × 8", nextUp: "Next: Barbell Row · 60 kg × 8",
            nextSetId: nextSetId,
            restEndsAt: phase == .resting ? Date.now.addingTimeInterval(90) : nil,
            restRemainingS: phase == .restPaused ? 84 : nil, restTotalS: 120,
            completedSets: 10, totalSets: 18, restAdjustS: 30,
            summary: phase == .finished ? "52 min · 18 sets · 6,420 kg" : nil, startsExercise: false)
    }

    static func workoutHeight(_ state: WorkoutActivityAttributes.ContentState, _ name: String) -> CGFloat {
        tallest(WorkoutLockScreen(attributes: attributes, state: state, isStale: false), name)
    }

    @Test func workoutReadyFits() {
        let height = Self.workoutHeight(Self.workout(.ready), "workout ready")
        #expect(height <= Self.limit)
    }

    @Test func workoutRestingFits() {
        let height = Self.workoutHeight(Self.workout(.resting), "workout resting")
        #expect(height <= Self.limit)
    }

    @Test func workoutRestPausedFits() {
        let height = Self.workoutHeight(Self.workout(.restPaused), "workout rest paused")
        #expect(height <= Self.limit)
    }

    @Test func workoutAllDoneAndFinishedFit() {
        let allDone = Self.workoutHeight(Self.workout(.ready, nextSetId: nil), "workout all sets done")
        let finished = Self.workoutHeight(Self.workout(.finished), "workout finished")
        #expect(allDone <= Self.limit)
        #expect(finished <= Self.limit)
    }

    @Test func typeIsCappedAtXLarge() {
        let view = WorkoutLockScreen(attributes: Self.attributes, state: Self.workout(.ready), isStale: false)
        let xLarge = Self.height(view, width: 343, size: .xLarge)
        #expect(Self.height(view, width: 343, size: .accessibility5) == xLarge)
        #expect(Self.height(view, width: 343, size: .large) <= xLarge)
    }

    // MARK: GTG

    static func gtg(programs count: Int, finished: Bool = false) -> GTGDayActivityNow {
        let names = ["Pull-ups", "Push-ups", "Pistol squats"]
        let state = GTGDayAttributes.ContentState(
            programs: (0..<count).map { index in
                GTGDayAttributes.Program(id: "p\(index)", name: names[index], repsPerSet: 5, setsToday: 4,
                                         repsToday: 20, targetSets: 9, stillFit: 3)
            },
            nextPromptAt: Date.now.addingTimeInterval(2_700), heldUntil: nil, holdReason: nil,
            finishedSummary: finished ? "No more prompts today · 4 sets · 20 reps" : nil)
        return GTGDayActivityNow.make(state, isStale: false)
    }

    static func gtgHeight(_ now: GTGDayActivityNow, _ name: String) -> CGFloat {
        tallest(GTGDayLockScreen(now: now, timeZone: .current), name)
    }

    @Test(arguments: [1, 2, 3])
    func gtgFits(programs: Int) {
        let height = Self.gtgHeight(Self.gtg(programs: programs), "GTG with \(programs) program(s)")
        #expect(height <= Self.limit)
    }

    @Test(arguments: [1, 2, 3])
    func gtgFinishedFits(programs: Int) {
        let height = Self.gtgHeight(Self.gtg(programs: programs, finished: true),
                                    "GTG finished with \(programs) program(s)")
        #expect(height <= Self.limit)
    }
}

/// This bundle has no app around it, so no `UIAppFonts`: register the bundled JetBrains Mono faces by hand.
@MainActor
enum LayoutFonts {
    private static var registered = false

    static func register() {
        guard !registered else { return }
        registered = true
        let bundle = Bundle(for: BundleToken.self)
        for weight in EddyWeight.allCases {
            guard UIFont(name: weight.postScriptName, size: 12) == nil,
                  let url = bundle.url(forResource: weight.rawValue, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static var allRegistered: Bool {
        EddyWeight.allCases.allSatisfy { UIFont(name: $0.postScriptName, size: 12) != nil }
    }
}

private final class BundleToken {}

@MainActor
struct LayoutFontsTests {
    @Test func jetBrainsMonoIsAvailable() {
        LayoutFonts.register()
        #expect(LayoutFonts.allRegistered)
    }
}
