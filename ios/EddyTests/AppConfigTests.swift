import Foundation
import Testing
@testable import Eddy

struct AppConfigTests {
    @Test func debugBuildPointsAtLocalBackend() {
        #expect(AppConfig.apiBaseURL().absoluteString == "http://localhost:8787")
    }

    @Test func liveActivitiesAreDeclared() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true)
    }
}
