-- Backlog batch (#28 - Equipment check, #29 - Calf raises without a machine): other equipment sets an exercise can be
-- done with, as a JSON string[][]. An exercise is doable when its `equipment` set, or any alternative set, is fully in
-- the profile; [] inside the list means bodyweight. Synced for custom exercises; the catalogue sets it for the rest.
ALTER TABLE exercises ADD COLUMN equipment_alternatives TEXT NOT NULL DEFAULT '[]';
