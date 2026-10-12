-- Strava strength files. A finished workout now goes to Strava as a JSON file (POST /uploads, data_type json) with
-- every working set and its Strava exercise_type, so Strava shows its strength log and muscle map; the name,
-- description and sport type go with it as upload fields, as on the manual activity before. The manual activity
-- (POST /activities) remains the fallback when Strava refuses the file.
--
-- Strava processes an upload asynchronously: the POST answers with an upload id, and GET /uploads/:id later gives the
-- activity id or a processing error. The row keeps the upload id while the file is processing, and the next attempt
-- polls it instead of uploading again. A processing error that names an existing activity ("… duplicate of activity
-- N") means the workout is already on Strava: the row is done with that activity (dedupe_check 'strava_duplicate').
-- The external_id is "eddy-<workout id>", stable per workout, so Strava's own duplicate check also sees a re-sent file.
--
-- sent_at keeps its meaning (a send whose outcome is unknown, for either path); 0017's comments are history.
-- dedupe_check gains 'strava_duplicate'.
-- Strava's upload id (id_str) once Strava took the file, kept when done. While the row is pending it means "polling":
-- the next attempt asks GET /uploads/:id and never uploads again. Cleared when Strava refuses the file, or no longer
-- knows the upload (the next attempt then looks for the activity, as after any send whose outcome is unknown).
ALTER TABLE strava_uploads ADD COLUMN strava_upload_id TEXT;
-- The path the workout takes: NULL or 'file' for the strength file, 'manual' once Strava refused the file (or the
-- workout has no set the file can hold) and the row sends, or sent, a manual activity instead. Set to 'file' when done.
ALTER TABLE strava_uploads ADD COLUMN sent_as TEXT CHECK (sent_as IN ('file', 'manual'));
ALTER TABLE strava_uploads ADD COLUMN file_error TEXT;        -- why Strava refused the file, when sent_as = 'manual' (no tokens)
