-- Backlog batch (#42 - Available loads per equipment profile): the loads that exist at a place, as JSON
-- { stacks: [{ name, exercise_ids, kg[] | step_kg + min_kg + max_kg }], dumbbells_kg: [per dumbbell] }. Synced; the app does
-- not model it yet (IOS_PENDING_COLUMNS), so its pushes omit it and the stored value stays.
ALTER TABLE equipment_profiles ADD COLUMN available_loads TEXT NOT NULL DEFAULT '{"stacks":[],"dumbbells_kg":[]}';
