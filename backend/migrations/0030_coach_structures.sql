-- Backlog batch (#34 - Weekly schedule, #37 - Per-weekday times, #40 - Limitations and coach tasks): the coach's records
-- as data instead of coach_notes prose. Server-only (not synced): the coach writes them over MCP and the app reads them
-- from GET /v1/coach. All three go in the account export and are deleted with the account (account/tables.ts).

-- One row per session of the week. A weekday can hold several (a strength session and a run), but a `rest` slot must
-- be alone on its weekday; the service checks that. `run` is JSON in the RunDoc fields (shared/plan-docs.ts) or NULL.
CREATE TABLE weekly_schedule_slots (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  weekday INTEGER NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  kind TEXT NOT NULL CHECK (kind IN ('strength', 'run', 'rest')),
  routine_id TEXT,
  run TEXT,
  start_time TEXT,
  note TEXT,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_weekly_schedule_slots_user ON weekly_schedule_slots(user_id);

-- Something the athlete is working around. An `active` one makes plan validation warn (`limitation`) for its exercises
-- and muscles; `watch` only shows in training state. muscle_ids and exercise_ids are JSON arrays.
CREATE TABLE limitations (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  area TEXT NOT NULL,
  muscle_ids TEXT NOT NULL DEFAULT '[]',
  exercise_ids TEXT NOT NULL DEFAULT '[]',
  status TEXT NOT NULL CHECK (status IN ('watch', 'active', 'resolved')),
  rule TEXT NOT NULL,
  started_on TEXT NOT NULL,
  resolved_on TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_limitations_user ON limitations(user_id);

-- Something the coach must do later: on a date (due_on), when a condition holds, or both. The service requires one.
CREATE TABLE coach_tasks (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  title TEXT NOT NULL,
  due_on TEXT,
  condition TEXT,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'done', 'dropped')),
  outcome TEXT,
  done_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX idx_coach_tasks_user ON coach_tasks(user_id);
