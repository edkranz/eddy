import SwiftUI

/// Spec §6: "Max test due ›" on a GTG program once its last max test is older than its interval (or it has none).
/// Tapping it opens the max-test sheet; the 50% suggestion row follows the test.
struct GTGMaxTestDueRow: View {
    let exerciseId: String
    let exerciseName: String
    let intervalDays: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            EddyRow("Max test due", subtitle: "Test your \(exerciseName) max: every \(intervalDays) days")
        }
        .buttonStyle(.eddyLink())
        .accessibilityIdentifier("gtgMaxTestDue-\(exerciseId)")
    }
}
