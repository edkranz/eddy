-- Backlog batch (#33 - Edit a started plan): doc_rev counts the coach's changes to a plan's doc, so a phone that
-- pushes `started` or `done` from an older copy of the doc cannot undo a newer coach edit (sync/plans.ts keeps the
-- stored doc when the incoming doc_rev is lower). Synced; clients that do not send it leave the stored value alone.
ALTER TABLE planned_workouts ADD COLUMN doc_rev INTEGER NOT NULL DEFAULT 0;
