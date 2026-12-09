import Foundation
import Testing
import UIKit
@testable import Eddy

private let at = Date(timeIntervalSince1970: 1_791_000_000)   // whole seconds: ISO 8601 drops fractions

private func crumbs(_ count: Int, length: Int = 20) -> [Breadcrumb] {
    (0..<count).map { i in
        Breadcrumb(at: at.addingTimeInterval(Double(i)), kind: .action,
                   message: "#\(i) " + String(repeating: "x", count: max(0, length - 4)))
    }
}

private func telemetry(breadcrumbs: [Breadcrumb] = crumbs(3), workout: BugTelemetry.Workout? = nil) -> BugTelemetry {
    BugTelemetry(
        capturedAt: at, trigger: .shake, screen: "Settings", action: "Set done: Bench Press set 2",
        app: .init(version: "1.0.0", build: "42", bundleId: "au.eddy.app", debugBuild: true),
        device: .init(model: "iPhone17,1", simulator: true, os: "iOS 26.2", locale: "en_AU",
                      timezone: "Australia/Sydney", interfaceStyle: "light", appearance: "book", dynamicType: "L",
                      lowPowerMode: false, network: "wifi", freeDiskMb: 1024),
        navigation: .init(selectedTab: "today", visible: ["Today", "Settings"], presentedDepth: 1,
                          liveWorkoutShown: false),
        activeWorkout: workout,
        sync: .init(signedIn: true, syncing: false, lastSyncedAt: at, lastError: nil, pendingChanges: 2,
                    rejectedChanges: 0),
        settings: .init(units: "metric", timeZone: "Australia/Sydney", tracksRir: true, defaultRestS: 120,
                        holdCountdownS: 5, notifications: "reminders gtg", notificationPermission: "authorized",
                        restAlert: "sound", workoutLiveActivity: true, sounds: true, haptics: true, shakeToReport: true),
        breadcrumbs: breadcrumbs)
}

private let liveWorkout = BugTelemetry.Workout(
    id: "0192a000-0000-7000-8000-000000000001", name: "Push", startedAt: at, elapsedS: 600, plannedWorkoutId: nil,
    minimised: false,
    exercises: [
        .init(name: "Bench Press", superset: "A", sets: [
            .init(type: "warmup", side: nil, done: true, skipped: false),
            .init(type: "normal", side: nil, done: false, skipped: false),
        ]),
        .init(name: "Row", superset: "A", sets: [.init(type: "normal", side: "left", done: false, skipped: true)]),
    ],
    setsDone: 4, setsTotal: 12, setsSkipped: 0, currentExercise: "Bench Press",
    currentExerciseIndex: 0, currentSet: "Set 2/4", supersets: ["A"],
    rest: .init(running: true, paused: false, remainingS: 75, totalS: 120), hold: nil,
    liveActivity: .init(enabledInSettings: true, allowedBySystem: true, active: true, id: "act-1"))

struct BreadcrumbRingTests {
    @Test func keepsTheLastCapacityInOrder() {
        var ring = BreadcrumbRing(capacity: 60)
        for crumb in crumbs(70) { ring.append(crumb) }
        #expect(ring.count == 60)
        #expect(ring.items.first?.message.hasPrefix("#10 ") == true)
        #expect(ring.items.last?.message.hasPrefix("#69 ") == true)
        #expect(ring.items.map(\.at) == ring.items.map(\.at).sorted())
    }

    @Test func belowCapacityKeepsEverythingOldestFirst() {
        var ring = BreadcrumbRing(capacity: 4)
        for crumb in crumbs(3) { ring.append(crumb) }
        #expect(ring.items.map { $0.message.prefix(2) } == ["#0", "#1", "#2"])
        ring.append(crumbs(5)[3])
        ring.append(crumbs(5)[4])
        #expect(ring.items.map { $0.message.prefix(2) } == ["#1", "#2", "#3", "#4"])
        ring.removeAll()
        #expect(ring.items.isEmpty)
    }

    @Test func messagesAreOneLineAndCut() {
        #expect(Breadcrumbs.clipped("a\nb") == "a b")
        let long = Breadcrumbs.clipped(String(repeating: "y", count: 500))
        #expect(long.count == Breadcrumbs.maxMessageLength)
        #expect(long.hasSuffix("…"))
    }
}

struct BugTelemetryTests {
    @Test func encodesSnakeCaseKeysAndRoundTrips() throws {
        let value = telemetry(workout: liveWorkout)
        let data = try value.encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["captured_at"] as? String == "2026-10-03T04:00:00Z")
        // The keys the issue renders readably (backend): screen, action, app, device, active_workout, breadcrumbs.
        #expect(object["screen"] as? String == "Settings")
        #expect(object["action"] as? String == "Set done: Bench Press set 2")
        #expect((object["app"] as? [String: Any])?["build"] as? String == "42")
        let device = try #require(object["device"] as? [String: Any])
        #expect(device["os"] as? String == "iOS 26.2")
        #expect(device["timezone"] as? String == "Australia/Sydney")
        #expect(device["locale"] as? String == "en_AU")
        #expect(device["free_disk_mb"] as? Int == 1024)
        #expect(device["low_power_mode"] as? Bool == false)
        let workout = try #require(object["active_workout"] as? [String: Any])
        #expect(workout["started_at"] as? String == "2026-10-03T04:00:00Z")
        let exercises = try #require(workout["exercises"] as? [[String: Any]])
        #expect((exercises.first?["sets"] as? [[String: Any]])?.count == 2)
        let crumb = try #require((object["breadcrumbs"] as? [[String: Any]])?.first)
        #expect(crumb["at"] as? String == "2026-10-03T04:00:00Z")
        #expect((crumb["message"] as? String)?.hasPrefix("#0") == true)
        #expect((workout["rest"] as? [String: Any])?["remaining_s"] as? Int == 75)
        #expect((workout["live_activity"] as? [String: Any])?["enabled_in_settings"] as? Bool == true)
        #expect((object["settings"] as? [String: Any])?["tracks_rir"] as? Bool == true)
        #expect(!String(decoding: data, as: UTF8.self).contains("capturedAt"))
        #expect(try BugTelemetry.makeDecoder().decode(BugTelemetry.self, from: data) == value)
    }

    @Test func aFullTrailFitsWithoutTrimming() throws {
        let full = telemetry(breadcrumbs: crumbs(Breadcrumbs.capacity, length: Breadcrumbs.maxMessageLength))
        let trimmed = full.trimmed()
        #expect(trimmed == full)
        #expect(try trimmed.encoded().count <= BugTelemetry.maxBytes)
    }

    @Test func trimsTheOldestBreadcrumbsToFit() throws {
        let big = telemetry(breadcrumbs: crumbs(60, length: 200))
        let limit = 6_000
        #expect(try big.encoded().count > limit)
        let trimmed = big.trimmed(toFit: limit)
        #expect(try trimmed.encoded().count <= limit)
        #expect(trimmed.breadcrumbs.last == big.breadcrumbs.last)
        #expect(trimmed.breadcrumbs.count + (trimmed.breadcrumbsTrimmed ?? 0) == 60)
        #expect(Array(big.breadcrumbs.suffix(trimmed.breadcrumbs.count)) == trimmed.breadcrumbs)
    }

    @Test func whatsSentListsEveryFieldAndTheTrail() {
        let sections = telemetry(workout: liveWorkout).sections(timeZone: TimeZone(identifier: "UTC")!)
        #expect(sections.map(\.title)
            == ["report", "app", "device", "navigation", "active_workout", "sync", "settings", "breadcrumbs"])
        #expect(sections[0].rows.contains(BugTelemetry.Row(key: "screen", value: "Settings")))
        let workout = sections.first { $0.title == "active_workout" }?.rows ?? []
        #expect(workout.contains(BugTelemetry.Row(key: "rest.remaining_s", value: "75")))
        #expect(workout.contains(BugTelemetry.Row(key: "supersets", value: "A")))
        #expect(workout.contains(BugTelemetry.Row(key: "exercises.0.name", value: "Bench Press")))
        #expect(workout.contains(BugTelemetry.Row(key: "exercises.1.sets.0",
                                                  value: "done=no side=left skipped=yes type=normal")))
        let navigation = sections.first { $0.title == "navigation" }?.rows ?? []
        #expect(navigation.contains(BugTelemetry.Row(key: "live_workout_shown", value: "no")))
        #expect(navigation.contains(BugTelemetry.Row(key: "visible", value: "Today, Settings")))
        let trail = sections.last?.rows ?? []
        #expect(trail.count == 3)
        #expect(trail.first?.key == "04:00:00")
        #expect(trail.first?.value.hasPrefix("action  #0") == true)
    }

    @Test func noWorkoutNoWorkoutSection() {
        #expect(!telemetry().sections().contains { $0.title == "active_workout" })
    }

    @Test func actionIsTheLastThingDoneNotAScreen() {
        let trail = [Breadcrumb(at: at, kind: .workout, message: "Rest started: 90 s"),
                     Breadcrumb(at: at, kind: .screen, message: "Settings"),
                     Breadcrumb(at: at, kind: .app, message: "Scene active")]
        #expect(TelemetryCollector.lastAction(trail) == "Rest started: 90 s")
        #expect(TelemetryCollector.lastAction([]) == nil)
    }
}

struct BugReportRequestTests {
    @Test func bodyCarriesTheKind() throws {
        let feature = BugReportRequest(title: "Dark chart", description: "d", telemetry: telemetry(), kind: .feature)
        let object = try #require(try JSONSerialization.jsonObject(with: feature.body()) as? [String: Any])
        #expect(object["kind"] as? String == "feature")
        let bug = BugReportRequest(title: "t", description: "d", telemetry: telemetry())
        #expect((try JSONSerialization.jsonObject(with: bug.body()) as? [String: Any])?["kind"] as? String == "bug")
    }

    @Test func titleIsTypedOrTheFirstLine() {
        #expect(BugReportRequest.title("  Rest timer stuck ", description: "x") == "Rest timer stuck")
        #expect(BugReportRequest.title("", description: "\n  \nTimer froze\nafter skip") == "Timer froze")
        #expect(BugReportRequest.title(" ", description: "  ") == "")
        let long = BugReportRequest.title("", description: String(repeating: "a", count: 300))
        #expect(long.count == BugReportRequest.maxTitle)
        #expect(long.hasSuffix("…"))
    }

    @Test func bodyCarriesSnakeCaseTelemetryWithinTheLimit() throws {
        let huge = telemetry(breadcrumbs: crumbs(2_000, length: 200))
        #expect(try huge.encoded().count > BugTelemetry.maxBytes)
        let request = BugReportRequest(title: "Stuck", description: "It stuck.", telemetry: huge)
        let object = try #require(try JSONSerialization.jsonObject(with: request.body()) as? [String: Any])
        #expect(object["title"] as? String == "Stuck")
        #expect(object["description"] as? String == "It stuck.")
        let sent = try #require(object["telemetry"] as? [String: Any])
        #expect(sent["trigger"] as? String == "shake")
        #expect((sent["breadcrumbs_trimmed"] as? Int ?? 0) > 0)
        // Re-encoded as the server receives it: the same encoder, so the same bytes.
        struct Sent: Decodable { let telemetry: BugTelemetry }
        let decoded = try BugTelemetry.makeDecoder().decode(Sent.self, from: request.body())
        #expect(try decoded.telemetry.encoded().count <= BugTelemetry.maxBytes)
    }

    @Test func decodesPostedAndQueued() throws {
        let posted = try JSONDecoder().decode(BugReportResponse.self, from: json([
            "id": "0192a000-0000-7000-8000-0000000000b1", "status": "posted", "issue_number": 17,
            "issue_url": "https://github.com/edkranz/eddy/issues/17",
        ]))
        #expect(posted.status == .posted)
        #expect(posted.issueNumber == 17)
        #expect(posted.issueURL?.absoluteString == "https://github.com/edkranz/eddy/issues/17")
        let queued = try JSONDecoder().decode(BugReportResponse.self, from: Data(
            #"{"id":"0192a000-0000-7000-8000-0000000000b2","status":"queued","issue_number":null,"issue_url":null}"#.utf8))
        #expect(queued.status == .queued)
        #expect(queued.issueNumber == nil)
        #expect(queued.issueURL == nil)
    }

    @Test func postsToBugReportsWithTheBearerToken() async throws {
        let tokens = InMemoryTokenStore(AuthTokens(accessToken: "A1", refreshToken: "R1", expiresIn: 900, userId: "u"))
        let session = MockURLProtocol.session { request, body in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.path == "/v1/bug-reports")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer A1")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any]
            #expect(sent?["title"] as? String == "Stuck")
            return (201, json(["id": "r1", "status": "posted", "issue_number": 9,
                               "issue_url": "https://github.com/edkranz/eddy/issues/9"]))
        }
        let client = APIClient(baseURL: URL(string: "http://localhost:8787")!, session: session, tokens: tokens)
        let response = try await client.sendBugReport(BugReportRequest(title: "Stuck", description: "d", telemetry: telemetry()))
        #expect(response.issueNumber == 9)
    }

    @Test func errorsSayWhatHappened() {
        #expect(BugReportModel.message(for: APIError.transport("offline")).hasPrefix("You're offline."))
        #expect(BugReportModel.message(for: APIError.server(status: 413, code: "too_large", message: "x")).contains("too large"))
        #expect(BugReportModel.message(for: APIError.server(status: 429, code: "rate_limited", message: "x")).hasPrefix("Too many"))
        #expect(BugReportModel.message(for: APIError.server(status: 400, code: "invalid", message: "Title is too long.")) == "Title is too long.")
    }
}

actor MockBugReportAPI: BugReportAPI {
    var error: Error?
    private(set) var sent: [BugReportRequest] = []

    init(error: Error? = nil) { self.error = error }
    func set(error: Error?) { self.error = error }

    func sendBugReport(_ request: BugReportRequest) async throws -> BugReportResponse {
        sent.append(request)
        if let error { throw error }
        return BugReportResponse(id: "r1", status: .queued)
    }
}

@MainActor
struct BugReportModelTests {
    @Test func theKindIsSentAndKeptWithTheDraft() async throws {
        let defaults = makeDefaults()
        let api = MockBugReportAPI(error: APIError.transport("offline"))
        let model = BugReportModel(telemetry: telemetry(), api: api, defaults: defaults)
        #expect(model.kind == .bug)
        model.kind = .feature
        model.details = "Show a four-week protein average"
        model.saveDraft()
        let reopened = BugReportModel(telemetry: telemetry(), api: api, defaults: defaults)
        #expect(reopened.kind == .feature)
        await api.set(error: nil)
        await reopened.send()
        #expect(try #require(await api.sent.last).kind == .feature)
    }

    @Test func aDraftFromBeforeKindsStillOpensAsABug() {
        let defaults = makeDefaults()
        defaults.set(Data(#"{"title":"Timer","description":"It froze"}"#.utf8), forKey: BugReportModel.draftKey)
        let model = BugReportModel(telemetry: telemetry(), api: MockBugReportAPI(), defaults: defaults)
        #expect(model.title == "Timer")
        #expect(model.details == "It froze")
        #expect(model.kind == .bug)
    }

    @Test func copyFollowsTheKind() {
        #expect(BugReportKind.allCases.map(\.choiceTitle) == ["Bug", "Feature suggestion"])
        #expect(BugReportKind.bug.navigationTitle == "Report a bug")
        #expect(BugReportKind.feature.navigationTitle == "Suggest a feature")
        #expect(BugReportKind.bug.detailsHeading == "What happened")
        #expect(BugReportKind.feature.detailsHeading == "What would you like?")
    }

    @Test func aFailedSendKeepsTheTextAndTheDraft() async throws {
        let defaults = makeDefaults()
        let api = MockBugReportAPI(error: APIError.transport("offline"))
        let model = BugReportModel(telemetry: telemetry(), api: api, defaults: defaults)
        model.details = "  Timer froze\nafter skip  "
        #expect(model.canSend)
        await model.send()
        #expect(model.result == nil)
        #expect(model.errorMessage?.hasPrefix("You're offline.") == true)
        #expect(model.details == "  Timer froze\nafter skip  ")

        // The draft comes back with the next report.
        let reopened = BugReportModel(telemetry: telemetry(), api: api, defaults: defaults)
        #expect(reopened.details == "  Timer froze\nafter skip  ")

        await api.set(error: nil)
        await reopened.send()
        #expect(reopened.result?.status == .queued)
        let request = try #require(await api.sent.last)
        #expect(request.title == "Timer froze")
        #expect(request.description == "Timer froze\nafter skip")
        #expect(defaults.data(forKey: BugReportModel.draftKey) == nil)
    }

    @Test func needsADescriptionWithinTheLimit() {
        let model = BugReportModel(telemetry: telemetry(), api: MockBugReportAPI(), defaults: makeDefaults())
        model.title = "Only a title"
        #expect(!model.canSend)
        model.details = String(repeating: "a", count: BugReportRequest.maxDescription + 1)
        #expect(model.isOverLimit)
        #expect(!model.canSend)
    }

    @Test func sentScreenSaysWhereTheReportWent() {
        let posted = BugReportResponse(id: "r", status: .posted, issueNumber: 12, issueURL: nil)
        #expect(BugReportView.sentTitle(posted) == "Issue #12")
        let queued = BugReportResponse(id: "r", status: .queued)
        #expect(BugReportView.sentTitle(queued) == "Saved")
        #expect(BugReportView.sentMessage(queued) == "It'll post when GitHub is reachable.")
    }
}

@MainActor
struct TelemetryCaptureTests {
    @Test func capturesTheLiveWorkoutAndSync() throws {
        let app = AppModel(uiTesting: true, defaults: makeDefaults())
        app.startEmptyWorkout()
        let session = try #require(app.activeSession)
        _ = try session.addExercise(UITestSeeder.benchId)
        let captured = TelemetryCollector.capture(app: app, trigger: .settings, now: session.workout.startedAt.addingTimeInterval(90))
        let workout = try #require(captured.activeWorkout)
        #expect(workout.id == session.workout.id.wireString)
        #expect(workout.elapsedS == 90)
        #expect(workout.exercises.count == 1)
        #expect(workout.setsTotal == session.sets(for: session.exercises[0]).count)
        #expect(workout.setsDone == 0)
        #expect(workout.currentExerciseIndex == 0)
        #expect(workout.rest.running == false)
        #expect(captured.sync.signedIn)
        #expect(!captured.settings.shakeToReport)
        #expect(captured.trigger == .settings)
        #expect(try captured.encoded().count <= BugTelemetry.maxBytes)
        app.discardActiveWorkout()
        #expect(TelemetryCollector.capture(app: app, trigger: .shake).activeWorkout == nil)
    }

    @Test func dynamicTypeReadsShort() {
        #expect(TelemetryCollector.dynamicType(.large) == "L")
        #expect(TelemetryCollector.dynamicType(.accessibilityMedium) == "AccessibilityM")
    }
}

@MainActor
struct SwipeToReportTests {
    @Test func installsOneThreeFingerSwipeOnAWindowOnce() {
        let window = UIWindow(frame: .zero)
        SwipeToReport.shared.install(on: window)
        SwipeToReport.shared.install(on: window)
        let swipes = (window.gestureRecognizers ?? []).compactMap { $0 as? ReportSwipeRecognizer }
        #expect(swipes.count == 1)
        #expect(swipes.first?.minimumNumberOfTouches == 3)
        #expect(swipes.first?.maximumNumberOfTouches == 3)
        #expect(swipes.first?.cancelsTouchesInView == false)
    }

    @Test func onlyAMostlySidewaysDragCounts() {
        #expect(SwipeToReport.isHorizontalSwipe(CGPoint(x: 90, y: 10)))
        #expect(SwipeToReport.isHorizontalSwipe(CGPoint(x: -90, y: 20)))
        #expect(!SwipeToReport.isHorizontalSwipe(CGPoint(x: 20, y: 5)))
        #expect(!SwipeToReport.isHorizontalSwipe(CGPoint(x: 80, y: 90)))
    }

    @Test func theReportWindowGetsNoSwipe() {
        let window = BugReportWindow(frame: .zero)
        SwipeToReport.shared.install(on: window)
        #expect((window.gestureRecognizers ?? []).isEmpty)
    }
}

@MainActor
struct ShakeSettingTests {
    @Test func shakeIsOffUntilTurnedOnAndAStoredChoiceStays() {
        let defaults = makeDefaults()
        #expect(BugReporter.shakeEnabled(defaults) == false)
        defaults.set(true, forKey: BugReporter.shakeKey)
        #expect(BugReporter.shakeEnabled(defaults) == true)
        defaults.set(false, forKey: BugReporter.shakeKey)
        #expect(BugReporter.shakeEnabled(defaults) == false)
    }
}
