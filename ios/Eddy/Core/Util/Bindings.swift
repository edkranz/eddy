import SwiftUI

/// An optional, for `Binding.isPresent` (a protocol, as an extension can't be generic over Optional's wrapped type).
protocol EddyOptional {
    static var none: Self { get }
    var isNone: Bool { get }
}

extension Optional: EddyOptional {
    var isNone: Bool { self == nil }
}

extension Binding where Value: EddyOptional {
    /// True while the optional holds something: an alert, dialog or sheet shown for a pending item
    /// (`isPresented: $pendingRevoke.isPresent`). Dismissed, it clears the item; nothing but the item opens it.
    var isPresent: Binding<Bool> {
        Binding<Bool>(get: { !wrappedValue.isNone }, set: { if !$0 { wrappedValue = .none } })
    }
}

extension Binding where Value == Int {
    /// A minute of the day (450 is 07:30) as the Date a time-only DatePicker edits: that wall-clock time today on the
    /// device's calendar, the one the picker shows it in, so the hour and minute come back as they were picked. Only
    /// the hour and minute are read back; the day and the time zone never reach the minutes.
    var timeOfDay: Binding<Date> {
        Binding<Date>(
            get: {
                let minutes = wrappedValue
                return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}
