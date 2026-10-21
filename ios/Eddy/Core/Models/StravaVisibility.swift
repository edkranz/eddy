import Foundation

/// What Eddy sends to Strava, each with its own visibility (#27 - Strava visibility per type). Raw values are the keys
/// of `preferences.strava_visibility`, as the server reads them (backend/src/strava/visibility.ts).
enum StravaKind: String, CaseIterable, Identifiable, Sendable {
    case strength
    case mobility
    /// A workout whose every working set is a max test (the GTG screen's "Max test" logs one).
    case maxTest = "max_test"
    /// A grease-the-groove day, uploaded as one activity once the day ends.
    case gtg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strength: "Workouts"
        case .mobility: "Mobility and stretching"
        case .maxTest: "Max tests"
        case .gtg: "Grease the groove"
        }
    }
}

/// How one kind goes to Strava. Strava's API cannot make an activity private ("Only Me"): that follows the athlete's
/// default privacy in Strava.
enum StravaVisibility: String, CaseIterable, Identifiable, Sendable {
    /// Uploaded and shown in followers' feeds (the default).
    case feed
    /// Uploaded, then hidden from followers' home feeds (Strava's "mute"); still on the athlete's profile.
    case hidden
    /// Not uploaded.
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feed: "Show in feed"
        case .hidden: "Hide from home feed"
        case .off: "Don't upload"
        }
    }
}
