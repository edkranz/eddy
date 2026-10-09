import SwiftUI
import Testing
@testable import Eddy

/// The shared bindings (Core/Util/Bindings.swift).
@MainActor
struct BindingsTests {
    /// Box so a test can read back what the binding wrote.
    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    @Test func isPresentFollowsTheOptionalAndClearsItOnDismiss() {
        let box = Box<String?>("key")
        let presented = Binding(get: { box.value }, set: { box.value = $0 }).isPresent
        #expect(presented.wrappedValue)
        presented.wrappedValue = true
        #expect(box.value == "key")
        presented.wrappedValue = false
        #expect(box.value == nil)
        #expect(!presented.wrappedValue)
    }

    @Test func timeOfDayRoundTripsTheMinutes() {
        let box = Box(7 * 60 + 30)
        let time = Binding(get: { box.value }, set: { box.value = $0 }).timeOfDay
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time.wrappedValue)
        #expect(parts.hour == 7 && parts.minute == 30)
        time.wrappedValue = Calendar.current.date(bySettingHour: 21, minute: 5, second: 0, of: .now)!
        #expect(box.value == 21 * 60 + 5)
    }
}
