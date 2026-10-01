import Foundation

/// Build-time configuration read from Info.plist (populated from Config/Base.xcconfig).
enum AppConfig {
    static func apiBaseURL(bundle: Bundle = .main) -> URL {
        guard let raw = bundle.object(forInfoDictionaryKey: "EddyAPIBaseURL") as? String,
              let url = URL(string: raw), url.scheme != nil else {
            return URL(string: "https://api.eddy.au")!
        }
        return url
    }

    /// Launch argument that makes the app use an in-memory store, skip auth and seed fixtures.
    static let uiTestingArgument = "-eddy-ui-testing"

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains(uiTestingArgument) }
}
