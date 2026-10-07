import Testing
@testable import Eddy

/// VoiceOver on the checkbox (Grey Ledger §7.3): the state is read once, as the value.
@MainActor
struct CheckboxAccessibilityTests {
    @Test func setRowsReadDoneOrNotDone() {
        #expect(EddyCheckbox.spokenValue(isOn: true, value: nil) == "done")
        #expect(EddyCheckbox.spokenValue(isOn: false, value: nil) == "not done")
    }

    /// The GTG tick logs a set on every tap: it reads "logged" for a moment and no value while it waits.
    @Test func theGTGTickReadsNoValueWhileIdle() {
        #expect(EddyCheckbox.spokenValue(isOn: false, value: "") == "")
        #expect(EddyCheckbox.spokenValue(isOn: true, value: "logged") == "logged")
    }
}
