import Foundation
import Testing
@testable import Eddy

struct AppConfigTests {
    private let local = "http://localhost:8787"
    private let prod = "https://api.eddy.au"

    private func url(_ arguments: [String] = [], _ environment: [String: String] = [:],
                     debug: Bool, simulator: Bool) -> String {
        AppConfig.apiBaseURL(arguments: arguments, environment: environment,
                             isDebug: debug, isSimulator: simulator).absoluteString
    }

    @Test func debugSimulatorBuildPointsAtLocalBackend() {
        #expect(AppConfig.apiBaseURL().absoluteString == local)   // the test host is a Debug simulator build
        #expect(url(debug: true, simulator: true) == local)
    }

    @Test func physicalDeviceAndReleaseBuildsUseTheRealAPI() {
        #expect(url(debug: true, simulator: false) == prod)
        #expect(url(debug: false, simulator: true) == prod)
        #expect(url(debug: false, simulator: false) == prod)
    }

    @Test func launchArgumentAndEnvironmentOverrideTheBaseURL() {
        #expect(url(["-eddy-api-base-url", "http://10.0.0.5:8787"], debug: true, simulator: false) == "http://10.0.0.5:8787")
        #expect(url([], ["EDDY_API_BASE_URL": "http://127.0.0.1:9000"], debug: false, simulator: false) == "http://127.0.0.1:9000")
        #expect(url(["-eddy-api-base-url", "http://a:1"], ["EDDY_API_BASE_URL": "http://b:2"], debug: true, simulator: true) == "http://a:1")
        // Unusable overrides are ignored.
        #expect(url(["-eddy-api-base-url"], debug: true, simulator: false) == prod)
        #expect(url([], ["EDDY_API_BASE_URL": "not a url"], debug: true, simulator: true) == local)
    }

    @Test func agentSetupPageLivesOnTheAPIOrigin() {
        #expect(AppConfig.agentSetupURL(base: URL(string: prod)!).absoluteString == "https://api.eddy.au/docs/mcp")
        #expect(AppConfig.agentSetupURL(base: URL(string: "\(prod)/")!).absoluteString == "https://api.eddy.au/docs/mcp")
        #expect(AppConfig.agentSetupURL().absoluteString == "\(local)/docs/mcp")
    }

    @Test func devSignInIsOnlyOfferedInDebugSimulatorBuilds() {
        #expect(AppConfig.showsDevSignIn(isDebug: true, isSimulator: true))
        #expect(!AppConfig.showsDevSignIn(isDebug: true, isSimulator: false))
        #expect(!AppConfig.showsDevSignIn(isDebug: false, isSimulator: true))
        #expect(AppConfig.showsDevSignIn)
    }

    @Test func liveActivitiesAreDeclared() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true)
    }
}
