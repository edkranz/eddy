import Foundation
import Testing
@testable import Eddy

struct WeeklyStatsTests {
    let sydney = EddyCalendar.calendar(timeZoneId: "Australia/Sydney")
    let exercises: [String: StatExercise] = [
        "bench": StatExercise(category: "strength", muscles: [
            MuscleShare(muscleId: "chest", role: "primary"),
            MuscleShare(muscleId: "triceps", role: "secondary"),
            MuscleShare(muscleId: "front_delts", role: "secondary"),
        ]),
        "plank": StatExercise(category: "calisthenics", muscles: [MuscleShare(muscleId: "abs", role: "primary")]),
        "hamstring-stretch": StatExercise(category: "stretch", muscles: [MuscleShare(muscleId: "hamstrings", role: "primary")]),
    ]

    private func at(_ iso: String) -> Date { try! RepoFixtures.isoDate(iso) }

    @Test func countsFractionalHardSetsOnly() {
        let wed = at("2026-09-01T22:00:00.000Z") // Wed 2 Sep, Sydney
        let sets = [
            StatSet(exerciseId: "bench", at: wed, type: "normal", rir: 2),
            StatSet(exerciseId: "bench", at: wed, type: "failure", rir: 0),
            StatSet(exerciseId: "bench", at: wed, type: "normal", rir: nil),      // missing RIR counts as 2
            StatSet(exerciseId: "bench", at: wed, type: "normal", rir: 5),        // not hard
            StatSet(exerciseId: "bench", at: wed, type: "warmup", rir: 4),        // warm-up
            StatSet(exerciseId: "plank", at: wed, type: "normal", rir: 3),        // holds count
            StatSet(exerciseId: "hamstring-stretch", at: wed, type: "normal", rir: 0),
            StatSet(exerciseId: "unknown", at: wed, type: "normal", rir: 1),
        ]
        let result = WeeklyStats.compute(sets: sets, exercises: exercises, workoutStarts: [wed], weekOf: wed, calendar: sydney)
        #expect(result.setsPerMuscle["chest"] == 3)
        #expect(result.setsPerMuscle["triceps"] == 1.5)
        #expect(result.setsPerMuscle["front_delts"] == 1.5)
        #expect(result.setsPerMuscle["abs"] == 1)
        #expect(result.setsPerMuscle["hamstrings"] == nil)
        #expect(result.hardSets == 4)
    }

    @Test func usesTheLocalWeekAcrossTheDaylightSavingChange() {
        let sundayLate = at("2026-10-04T12:30:00.000Z")  // Sun 4 Oct 23:30 AEDT → week of 28 Sep
        let mondayEarly = at("2026-10-04T13:30:00.000Z") // Mon 5 Oct 00:30 AEDT → next week
        let sets = [
            StatSet(exerciseId: "bench", at: sundayLate, type: "normal", rir: 2),
            StatSet(exerciseId: "bench", at: mondayEarly, type: "normal", rir: 2),
        ]
        let week = WeeklyStats.compute(sets: sets, exercises: exercises, workoutStarts: [sundayLate, mondayEarly],
                                       weekOf: at("2026-09-30T00:00:00.000Z"), calendar: sydney)
        #expect(EddyCalendar.dayKey(week.weekStart, calendar: sydney) == "2026-09-28")
        #expect(week.setsPerMuscle["chest"] == 1)
        #expect(week.trainingDays == 1)
    }

    @Test func trainingDaysAreDistinctLocalDays() {
        let morning = at("2026-09-01T21:00:00.000Z") // Wed 07:00
        let evening = at("2026-09-02T08:00:00.000Z") // Wed 18:00
        let friday = at("2026-09-03T22:00:00.000Z")  // Fri 08:00
        let result = WeeklyStats.compute(sets: [], exercises: exercises, workoutStarts: [morning, evening, friday],
                                         weekOf: morning, calendar: sydney)
        #expect(result.trainingDays == 2)
        #expect(result.workouts == 3)
    }
}
