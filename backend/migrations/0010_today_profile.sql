-- v1.1: today's equipment profile moves from iOS UserDefaults to a synced setting.
-- JSON {"date": "YYYY-MM-DD", "profile_id": "<equipment_profiles.id>"} or NULL. The engine's equipment_profile_today
-- uses it when `date` is today in the user's timezone, and otherwise falls back to the profiles' default_weekdays.
ALTER TABLE user_settings ADD COLUMN today_profile TEXT;
