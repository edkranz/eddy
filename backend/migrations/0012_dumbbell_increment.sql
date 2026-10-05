-- v1.1: dumbbell weights are logged as the TOTAL of both dumbbells. dumbbell_increment_kg is the step between the
-- user's dumbbells, per dumbbell; engine next_target load increases for dumbbell exercises step in 2 x this total
-- (2 kg -> 32, 36, 40 ...), so it never suggests a total the dumbbells cannot make.
ALTER TABLE user_settings ADD COLUMN dumbbell_increment_kg REAL NOT NULL DEFAULT 2;
