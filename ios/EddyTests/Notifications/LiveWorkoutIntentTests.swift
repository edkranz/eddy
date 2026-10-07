import Foundation
import Testing
@testable import Eddy

@MainActor
@Suite struct LiveWorkoutIntentTests {
    /// Finding: after a cold background launch for a lock-screen button the permission snapshot was still the
    /// default (no Time Sensitive) until a view refreshed it, so the rest-over alert lost Time Sensitive.
    @Test func anIntentReadsThePermissionsBeforeSchedulingTheRest() async {
        let center = FakeGTGCenter()
        center.timeSensitive = true
        let app = AppModel(uiTesting: true, defaults: makeDefaults(), gtgCenter: center)
        #expect(app.restAlertConfig().timeSensitive == false)

        await app.toggleRestPause(workoutId: UUID().uuidString)

        #expect(app.restAlertConfig().timeSensitive == true)
    }
}
