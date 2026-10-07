import Foundation

/// Build and launch configuration.
enum AppConfig {
    static let productionAPIBaseURL = URL(string: "https://api.eddy.au")!
    /// `wrangler dev` on the Mac. Only the Simulator can reach it as localhost.
    static let localAPIBaseURL = URL(string: "http://localhost:8787")!

    /// Launch argument (`-eddy-api-base-url <url>`) and environment variable that override the API base URL,
    /// for UI tests or a device pointed at a Mac on the LAN.
    static let apiBaseURLArgument = "-eddy-api-base-url"
    static let apiBaseURLEnvironmentKey = "EDDY_API_BASE_URL"

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    static func apiBaseURL(processInfo: ProcessInfo = .processInfo) -> URL {
        apiBaseURL(arguments: processInfo.arguments, environment: processInfo.environment,
                   isDebug: isDebugBuild, isSimulator: isSimulator)
    }

    /// Override first, then localhost for Debug Simulator builds, otherwise production. A Debug build on a
    /// physical iPhone uses production: localhost there is the phone itself.
    static func apiBaseURL(arguments: [String], environment: [String: String],
                           isDebug: Bool, isSimulator: Bool) -> URL {
        if let i = arguments.firstIndex(of: apiBaseURLArgument), i + 1 < arguments.count,
           let url = validURL(arguments[i + 1]) {
            return url
        }
        if let raw = environment[apiBaseURLEnvironmentKey], let url = validURL(raw) { return url }
        return isDebug && isSimulator ? localAPIBaseURL : productionAPIBaseURL
    }

    /// The backend's public page on connecting an AI agent over MCP (`GET /docs/mcp`).
    static func agentSetupURL(base: URL = apiBaseURL()) -> URL {
        base.appending(path: "docs/mcp")
    }

    /// False in free (Personal Team) signing builds: their profiles cannot carry the Sign in with Apple entitlement.
    static var supportsSignInWithApple: Bool {
        #if FREE_SIGNING
        false
        #else
        true
        #endif
    }

    /// The dev sign-in button (POST /v1/auth/dev) only makes sense against a local backend.
    static var showsDevSignIn: Bool { showsDevSignIn(isDebug: isDebugBuild, isSimulator: isSimulator) }

    static func showsDevSignIn(isDebug: Bool, isSimulator: Bool) -> Bool { isDebug && isSimulator }

    private static func validURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme, scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return url
    }

    /// Launch argument that makes the app use an in-memory store, skip auth and seed fixtures.
    static let uiTestingArgument = "-eddy-ui-testing"

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains(uiTestingArgument) }
}
