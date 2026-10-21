import Foundation
import SwiftData

/// Every synced model type, in push order (parents before children). Each milestone appends.
enum SyncRegistry {
    static let types: [any SyncRecord.Type] = [
        UserSettings.self,
        EquipmentProfile.self,
        Exercise.self,
        RoutineFolder.self,
        Routine.self,
        Workout.self,
        WorkoutExercise.self,
        WorkoutSet.self,
        BodyMeasurement.self,
        ProgressPhoto.self,
        MuscleOverride.self,
        ExerciseSettings.self,
        PlannedWorkout.self,
        SkillGoal.self,
        SkillMeasurement.self,
        ImportedActivity.self,
        GTGProgram.self,
        GTGSet.self,
        CustomFood.self,
        FoodLog.self,
        SavedMeal.self,
    ]

    static func type(forTable table: String) -> (any SyncRecord.Type)? {
        types.first { $0.tableName == table }
    }
}
