import Testing
@testable import Eddy

struct AcknowledgementsTests {
    /// MIT requires the copyright notice and the permission notice to ship with the app.
    @Test func muscleMapShipsItsMITNotice() throws {
        let entry = try #require(AcknowledgementsView.entries.first { $0.name == "MuscleMap" })
        let license = try #require(entry.license)
        #expect(license.contains("Copyright (c) 2026 Melih Colpan"))
        #expect(license.contains("Permission is hereby granted, free of charge"))
        #expect(license.contains("The above copyright notice and this permission notice shall be included"))
        #expect(license.contains("THE SOFTWARE IS PROVIDED \"AS IS\""))
    }
}
