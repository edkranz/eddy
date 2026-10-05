import Foundation

/// Response of /v1/auth/apple, /v1/auth/key, /v1/auth/refresh and /v1/auth/dev.
struct AuthTokens: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresIn: Int
    var userId: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token"
        case expiresIn = "expires_in", userId = "user_id"
    }
}

struct AppleSignInBody: Encodable, Sendable {
    var identityToken: String
    var email: String?
    enum CodingKeys: String, CodingKey { case identityToken = "identity_token", email }
}

struct AccessKeySignInBody: Encodable, Sendable {
    var apiKey: String
    enum CodingKeys: String, CodingKey { case apiKey = "api_key" }
}

struct RefreshBody: Encodable, Sendable {
    var refreshToken: String
    enum CodingKeys: String, CodingKey { case refreshToken = "refresh_token" }
}

struct DevSignInBody: Encodable, Sendable {
    var appleSub: String
    enum CodingKeys: String, CodingKey { case appleSub = "apple_sub" }
}

/// One change in either direction of /v1/sync.
struct SyncChange: Codable, Equatable, Sendable {
    var table: String
    var row: Row
}

struct SyncRequest: Codable, Equatable, Sendable {
    var cursor: Int
    var changes: [SyncChange]
}

struct SyncRejection: Codable, Equatable, Sendable {
    var table: String
    var id: String
    var reason: String
}

struct SyncResponse: Codable, Equatable, Sendable {
    var cursor: Int
    var hasMore: Bool
    var changes: [SyncChange]
    var rejected: [SyncRejection]

    enum CodingKeys: String, CodingKey { case cursor, hasMore = "has_more", changes, rejected }
}

/// GET /v1/reference?since=. Only `version` is present when the client is current.
struct ReferencePayload: Decodable, Sendable {
    var version: Int
    var muscles: [Row]?
    var exercises: [Row]?
    // M5 skill trees.
    var skills: [SkillDTO]?
    var skillSteps: [SkillStepDTO]?
    var skillStepPrereqs: [SkillStepPrereqDTO]?
    // M9 AFCD reference foods (empty until the AFCD import has been built).
    var foods: [FoodDTO]?

    enum CodingKeys: String, CodingKey {
        case version, muscles, exercises, skills, foods
        case skillSteps = "skill_steps"
        case skillStepPrereqs = "skill_step_prereqs"
    }

    var skillPayload: SkillReferencePayload {
        SkillReferencePayload(skills: skills, skillSteps: skillSteps, skillStepPrereqs: skillStepPrereqs)
    }
}

struct SubstituteDTO: Codable, Equatable, Sendable {
    var exerciseId: String
    var name: String
    var score: Double
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", name, score }
}

struct SubstitutesResponse: Codable, Sendable {
    var substitutes: [SubstituteDTO]
}

struct HevySuggestion: Codable, Equatable, Hashable, Sendable {
    var exerciseId: String
    var name: String
    var score: Double
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", name, score }
}

struct HevyUnmatched: Codable, Equatable, Sendable {
    var hevyName: String
    var suggestions: [HevySuggestion]
    enum CodingKeys: String, CodingKey { case hevyName = "hevy_name", suggestions }
}

struct HevyPreview: Codable, Equatable, Sendable {
    var importId: String
    var workouts: Int
    var sets: Int
    var unmatched: [HevyUnmatched]
    enum CodingKeys: String, CodingKey { case importId = "import_id", workouts, sets, unmatched }
}

struct HevyCommitBody: Codable, Equatable, Sendable {
    var importId: String
    var mappings: [String: String]
    enum CodingKeys: String, CodingKey { case importId = "import_id", mappings }
}

struct HevyCommitResult: Codable, Equatable, Sendable {
    var importedWorkouts: Int
    var skippedDuplicates: Int
    enum CodingKeys: String, CodingKey { case importedWorkouts = "imported_workouts", skippedDuplicates = "skipped_duplicates" }
}
