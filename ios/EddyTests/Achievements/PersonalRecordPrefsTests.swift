import Foundation
import Testing
@testable import Eddy

@Suite struct PersonalRecordPrefsTests {
    @Test func personalRecordsDefaultOnAndRoundTripKeepingUnknownKeys() throws {
        #expect(NotificationPrefs().personalRecords)
        #expect(NotificationPrefs(json: Data(#"{"live_workout":{"personal_records":"no"}}"#.utf8)).personalRecords)
        let raw = Data(#"{"live_workout":{"future_flag":1,"personal_records":true}}"#.utf8)
        var prefs = NotificationPrefs(json: raw)
        prefs.personalRecords = false
        let merged = prefs.merged(into: raw)
        let live = try #require(try JSONDecoder().decode(JSONValue.self, from: merged).objectValue?["live_workout"]?.objectValue)
        #expect(live["personal_records"] == .bool(false))
        #expect(live["future_flag"] == .number(1))
        #expect(!NotificationPrefs(json: merged).personalRecords)
    }

    @Test func theMasterSwitchGatesTheNotification() {
        var prefs = NotificationPrefs()
        #expect(prefs.sendsPersonalRecords)
        prefs.enabled = false
        #expect(!prefs.sendsPersonalRecords)
        prefs.enabled = true
        prefs.personalRecords = false
        #expect(!prefs.sendsPersonalRecords)
    }

    @Test func thePRSoundShips() {
        #expect(Bundle.main.url(forResource: EddySound.prHit.rawValue, withExtension: "wav") != nil)
    }
}
