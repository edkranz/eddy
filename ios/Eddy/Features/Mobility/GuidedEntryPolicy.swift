import Foundation

enum GuidedEntryPolicy {
    /// "Follow along" appears on any routine or plan with at least one guidable (timed) item.
    static func showsFollowAlong(_ doc: TemplateDoc, lookup: (String) -> GuidedExerciseInfo?) -> Bool {
        GuidedPlanBuilder.hasGuidableItems(doc, lookup: lookup)
    }

    /// Docs marked `guided: true` open the player directly from their primary Start button.
    static func startsGuided(_ doc: TemplateDoc, lookup: (String) -> GuidedExerciseInfo?) -> Bool {
        doc.guided == true && GuidedPlanBuilder.hasGuidableItems(doc, lookup: lookup)
    }
}
