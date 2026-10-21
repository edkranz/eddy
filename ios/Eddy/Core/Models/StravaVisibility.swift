import Foundation

/// What happens to one kind of activity when it goes to Strava (`preferences.strava_visibility.<kind>`).
enum StravaVisibility: String, CaseIterable, Sendable {
    /// Uploaded and shown on the home feed (the default).
    case feed
    /// Uploaded, then hidden from the home feed.
    case hidden
    /// Not uploaded.
    case off

    var title: String {
        switch self {
        case .feed: "Show in feed"
        case .hidden: "Hide from home feed"
        case .off: "Don't upload"
        }
    }
}

/// The kinds of activity Eddy uploads, each with its own visibility.
enum StravaUploadKind: String, CaseIterable, Identifiable, Sendable {
    case strength, mobility, gtg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strength: "Workouts"
        case .mobility: "Mobility and stretching"
        case .gtg: "Grease the groove"
        }
    }
}

extension UserSettings {
    static let stravaVisibilityKey = "strava_visibility"

    /// `preferences.strava_visibility.<kind>`: a value this build doesn't know (or none) reads as `feed`, as the server does.
    func stravaVisibility(for kind: StravaUploadKind) -> StravaVisibility {
        guard case .object(let prefs)? = try? JSONDecoder().decode(JSONValue.self, from: preferences),
              case .object(let chosen)? = prefs[Self.stravaVisibilityKey],
              case .string(let raw)? = chosen[kind.rawValue] else { return .feed }
        return StravaVisibility(rawValue: raw) ?? .feed
    }
}
