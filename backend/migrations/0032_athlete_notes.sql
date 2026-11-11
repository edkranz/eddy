-- #43 - Athlete form notes: the athlete's standing note on how they perform an exercise right now, on the synced
-- per-exercise settings row. athlete_note_at is when the athlete last wrote it; athlete_note_ack_at is when the coach
-- last acknowledged it (a note is "new" while ack is NULL or older than athlete_note_at). Per-session notes are
-- workout_exercises.notes. All additive; NULL = no note.
ALTER TABLE user_exercise_settings ADD COLUMN athlete_note TEXT;
ALTER TABLE user_exercise_settings ADD COLUMN athlete_note_at TEXT;
ALTER TABLE user_exercise_settings ADD COLUMN athlete_note_ack_at TEXT;
