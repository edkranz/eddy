import Foundation

/// The coaching agent's notes: Markdown in the synced `user_settings.preferences.coach_notes`, written by the agent over
/// MCP (`set_training_preferences`) and readable and editable in Settings › Agent › Coach notes.
enum CoachNotes {
    /// The server's cap on a write (backend/src/shared/coach.ts: `COACH_LIMITS.coachNotes`), counted like JavaScript's
    /// `String.length`: in UTF-16 code units. Notes stored before the cap can be longer and still load.
    static let maxLength = 3_000
    static let preferenceKey = "coach_notes"

    /// The length the server checks.
    static func length(_ text: String) -> Int { text.utf16.count }

    /// Whether `text` can be saved: within the cap, or no longer than the notes the editor opened with (so an old,
    /// over-cap note can be trimmed without first getting under the cap).
    static func fits(_ text: String, openedWith original: String? = nil) -> Bool {
        let n = length(text)
        return n <= maxLength || n <= length(original ?? "")
    }

    /// For notes that fit only because they are no longer than before (`fits`) but are still over the cap: the server
    /// takes them from the app, but the coach's own writes are refused until they fit. Nil otherwise. Without
    /// `openedWith`, `text` is the saved notes.
    static func stillOverCaption(_ text: String, openedWith original: String? = nil) -> String? {
        guard length(text) > maxLength, fits(text, openedWith: original ?? text) else { return nil }
        return "Still over \(maxLength.formatted()): your coach can't save these notes until they fit."
    }

    /// The notes in a preferences JSON object, or nil when there are none (missing, not a string, or blank).
    static func read(fromPreferences data: Data) -> String? {
        guard case .object(let prefs)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .string(let notes)? = prefs[preferenceKey],
              !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return notes
    }

    /// True when the stored notes moved on from the ones the editor opened with, so saving would overwrite the
    /// agent's (or another device's) newer text. Missing and blank notes count as the same.
    static func changedWhileEditing(startedFrom original: String?, current: String?) -> Bool {
        (original ?? "") != (current ?? "")
    }

    enum SaveAction: Equatable {
        /// The draft is what's stored, or wasn't edited: nothing to write.
        case unchanged
        case save
        /// The stored notes changed since the editor opened: ask before overwriting them.
        case confirmOverwrite
    }

    /// What Save does with `draft`, given the notes the editor opened with and the ones stored now.
    static func saveAction(draft: String, startedFrom original: String?, current: String?) -> SaveAction {
        // No edits: saving must not put the old text back over newer notes.
        if draft == (current ?? "") || draft == (original ?? "") { return .unchanged }
        return changedWhileEditing(startedFrom: original, current: current) ? .confirmOverwrite : .save
    }
}

enum CoachNotesError: Error, Equatable {
    case tooLong(length: Int)
}

extension UserSettings {
    /// `preferences.coach_notes`, or nil when there are none.
    var coachNotes: String? { CoachNotes.read(fromPreferences: preferences) }
}
