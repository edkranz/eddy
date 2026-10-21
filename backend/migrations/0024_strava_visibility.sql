-- Strava visibility per kind (#27 - Strava visibility per type): Settings › Strava picks, for strength workouts,
-- mobility sessions, max tests and GTG days, whether the activity shows in followers' feeds, is hidden from them, or
-- is not uploaded (synced in user_settings.preferences.strava_visibility). Strava's API has no visibility field on an
-- upload or a create; hiding is a PUT /activities/:id with hide_from_home once the activity exists ("muted": it stays
-- on the athlete's profile, out of followers' home feeds). "Only Me" is the athlete's own default privacy in Strava.
--
-- hide_from_home: 1 when the row was sent to be hidden (written with sent_at, before each send), so a row that learns
-- its activity on a later run (a file still processing) hides it then without reading the preferences again.
-- hidden: whether the hide went through once the activity was known: 'done', 'failed' (last_error says why), or NULL
-- (not asked for, or not yet).
ALTER TABLE strava_uploads ADD COLUMN hide_from_home INTEGER NOT NULL DEFAULT 0;
ALTER TABLE strava_uploads ADD COLUMN hidden TEXT CHECK (hidden IN ('done', 'failed'));
ALTER TABLE strava_gtg_uploads ADD COLUMN hide_from_home INTEGER NOT NULL DEFAULT 0;
ALTER TABLE strava_gtg_uploads ADD COLUMN hidden TEXT CHECK (hidden IN ('done', 'failed'));
