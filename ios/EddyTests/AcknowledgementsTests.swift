import Testing
@testable import Eddy

struct AcknowledgementsTests {
    /// MIT requires the copyright notice and the permission notice to ship with the app.
    /// The body map artwork is derived from MuscleMap's paths (the package itself is no longer linked).
    @Test func muscleMapShipsItsMITNotice() throws {
        let entry = try #require(AcknowledgementsView.entries.first { $0.name == "MuscleMap" })
        #expect(entry.detail.contains("derived from"))
        let license = try #require(entry.license)
        #expect(license.contains("Copyright (c) 2026 Melih Colpan"))
        #expect(license.contains("Permission is hereby granted, free of charge"))
        #expect(license.contains("The above copyright notice and this permission notice shall be included"))
        #expect(license.contains("THE SOFTWARE IS PROVIDED \"AS IS\""))
    }

    @Test func listsEveryBundledDataSource() {
        #expect(AcknowledgementsView.entries.map(\.name) == [
            "free-exercise-db", "ExerciseDB", "Australian Food Composition Database (AFCD)",
            "Open Food Facts", "USDA FoodData Central", "MuscleMap", "JetBrains Mono",
        ])
        let off = AcknowledgementsView.entries.first { $0.name == "Open Food Facts" }
        #expect(off?.detail.contains("Open Database License") == true)
    }

    /// FSANZ licence: the licence URL and the Limitation of Data Statement accompany the data, verbatim.
    @Test func afcdShipsItsNoticeWithTheLimitationStatement() throws {
        let entry = try #require(AcknowledgementsView.entries.first { $0.name.hasPrefix("Australian Food") })
        let text = try #require(entry.license)
        #expect(text.contains("Limitation of Data Statement: There are limitations associated with food composition databases."))
        #expect(text.contains("https://www.foodstandards.gov.au/science-data/monitoringnutrients/afcd/datauserlicenceagreement"))
        #expect(text.contains("may not be appropriate for use in other countries"))
    }

    /// OFL 1.1: the font's copyright notice and the licence travel with it.
    @Test func jetBrainsMonoShipsTheOFL() throws {
        let entry = try #require(AcknowledgementsView.entries.first { $0.name == "JetBrains Mono" })
        let text = try #require(entry.license)
        #expect(text.contains("Copyright 2020 The JetBrains Mono Project Authors"))
        #expect(text.contains("SIL OPEN FONT LICENSE Version 1.1"))
    }
}
