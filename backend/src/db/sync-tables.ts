export interface SyncTableDef {
  /** Every column except the standard sync columns (SC), which the sync service handles itself. */
  columns: readonly string[];
  /** Columns stored as TEXT JSON in D1 and sent as real JSON values on the wire. */
  json: readonly string[];
  /** Columns stored as INTEGER 0/1 in D1 and sent as true/false on the wire. */
  bool: readonly string[];
  /** Columns that identify a row besides `id` (unique per user). A pushed row whose key matches another id is rejected. */
  naturalKey?: readonly string[];
  /**
   * When true, deleted rows (tombstones) never hold the natural key: a pushed tombstone is not checked, and a live row
   * may reuse the key of a deleted one. Off for activities, so a deleted HealthKit workout stays deleted when the
   * same hk_uuid is imported again under a new id.
   */
  naturalKeyLiveOnly?: boolean;
  /** Values server-side writes (writeSyncedRows) store for a NOT NULL column the row leaves out or sets to null. */
  defaults?: Readonly<Record<string, unknown>>;
}

export const SC_COLUMNS = ['user_id', 'created_at', 'updated_at', 'deleted_at', 'server_seq'] as const;

export const SYNC_TABLES: Record<string, SyncTableDef> = {
  user_settings: {
    columns: [
      'id', 'units', 'timezone', 'sex', 'birth_year', 'training_status', 'preferred_training_time', 'hr_rest', 'hr_max',
      'protein_g_per_kg', 'bar_kg', 'plates', 'bands', 'default_rest_s', 'preferences',
      // v1.1: JSON { date: 'YYYY-MM-DD', profile_id } or null (migration 0010).
      'today_profile',
      // v1.1: kg between dumbbells, per dumbbell (migration 0012); dumbbell weights are logged as totals.
      'dumbbell_increment_kg',
      // Notifications: JSON NotificationPrefs (settings/notifications.ts) or null = defaults (migration 0013).
      'notifications',
      // Smallest load step for cable and machine exercises, kg; null = the engine's default (migration 0029).
      'cable_increment_kg', 'machine_increment_kg',
    ],
    json: ['plates', 'bands', 'preferences', 'today_profile', 'notifications'],
    bool: [],
  },
  equipment_profiles: {
    // available_loads: the loads that exist at the profile (migration 0031, #42); JSON, see shared/available-loads.ts.
    columns: ['id', 'name', 'equipment', 'default_weekdays', 'sort', 'available_loads'],
    json: ['equipment', 'default_weekdays', 'available_loads'],
    bool: [],
    defaults: { available_loads: '{"stacks":[],"dumbbells_kg":[]}' },
  },
  // Custom exercises only: global reference rows (user_id NULL) are never accepted or returned by sync.
  exercises: {
    columns: [
      'id', 'name', 'source', 'category', 'equipment', 'mechanic', 'force', 'level', 'instructions', 'tracking_type',
      'bw_factor', 'eccentric_heavy', 'straight_arm', 'muscles', 'media', 'aliases', 'ref_version',
      // Other equipment sets the exercise can be done with: string[][], [] = none (migration 0026).
      'equipment_alternatives',
    ],
    json: ['equipment', 'instructions', 'muscles', 'media', 'aliases', 'equipment_alternatives'],
    bool: ['eccentric_heavy', 'straight_arm'],
    defaults: { equipment_alternatives: '[]' },
  },
  routine_folders: { columns: ['id', 'name', 'sort'], json: [], bool: [] },
  routines: { columns: ['id', 'folder_id', 'name', 'notes', 'doc', 'sort'], json: ['doc'], bool: [] },
  workouts: {
    columns: [
      'id', 'name', 'started_at', 'ended_at', 'routine_id', 'planned_workout_id', 'equipment_profile_id', 'source',
      'notes', 'external_ref',
    ],
    json: [],
    bool: [],
  },
  workout_exercises: {
    // exclude_from_trends: left out of progress, e1RM, PRs and next targets; plan_notes: the plan's cue (migration 0027).
    columns: ['id', 'workout_id', 'exercise_id', 'sort', 'superset', 'notes', 'exclude_from_trends', 'plan_notes'],
    json: [],
    bool: ['exclude_from_trends'],
    defaults: { exclude_from_trends: 0 },
  },
  sets: {
    columns: [
      'id', 'workout_exercise_id', 'sort', 'type', 'side', 'weight_kg', 'added_kg', 'assist_kg', 'reps', 'hold_s',
      'duration_s', 'distance_m', 'rir', 'rir_estimated', 'completed_at', 'is_max_test',
    ],
    json: [],
    bool: ['rir_estimated', 'is_max_test'],
  },
  // M2 History
  body_measurements: { columns: ['id', 'kind', 'value', 'unit', 'source', 'at'], json: [], bool: [] },
  progress_photos: { columns: ['id', 'r2_key', 'pose', 'at'], json: [], bool: [] },
  // M3
  user_muscle_overrides: {
    columns: ['id', 'muscle_id', 'tau_h', 'capacity_c', 'weekly_target_min', 'weekly_target_max'],
    json: [],
    bool: [],
  },
  // M4
  planned_workouts: {
    columns: [
      'id', 'date', 'name', 'status', 'created_by', 'rationale', 'equipment_profile_id', 'variant_group', 'doc', 'engine_warnings',
      // Notifications: local 'HH:MM' start and minutes-before reminder (migration 0014).
      'start_time', 'remind_before_min',
      // Rest days and planned runs (migration 0016): 'strength' | 'run' | 'rest'; a run's matched activities.id (or
      // null); match_locked 0/1 (an INTEGER on the wire, not a bool: 1 = the user linked or unlinked by hand).
      'kind', 'activity_id', 'match_locked',
      // Counts the coach's doc changes, so a stale push cannot undo one (migration 0028). A missing doc_rev is 0.
      'doc_rev',
    ],
    json: ['doc', 'engine_warnings'],
    bool: [],
    defaults: { kind: 'strength', match_locked: 0, doc_rev: 0 },
  },
  // Backlog batch (migration 0025): the athlete's rules for one exercise. One live row per exercise (the natural key);
  // a deleted row never holds it. Validated by shared/exercise-settings.ts (rejection `invalid_exercise_settings`).
  user_exercise_settings: {
    columns: [
      'id', 'exercise_id', 'reps_min', 'reps_max', 'load_increment_kg', 'ignore_next_target', 'suppress_warnings',
      'preference', 'max_test_interval_days', 'reason',
      // The athlete's standing form note and when the coach acknowledged it (migration 0032).
      'athlete_note', 'athlete_note_at', 'athlete_note_ack_at',
    ],
    json: ['suppress_warnings'],
    bool: ['ignore_next_target'],
    naturalKey: ['exercise_id'],
    naturalKeyLiveOnly: true,
    defaults: { ignore_next_target: 0, suppress_warnings: '[]' },
  },
  // M5
  user_skill_goals: {
    columns: ['id', 'skill_id', 'current_step_id', 'active', 'started_at', 'step_history'],
    json: ['step_history'],
    bool: ['active'],
  },
  skill_measurements: {
    columns: ['id', 'skill_id', 'step_id', 'metric', 'value', 'unit', 'at'],
    json: [],
    bool: [],
  },
  // M6 Apple Health
  activities: {
    columns: [
      'id', 'hk_uuid', 'type', 'started_at', 'ended_at', 'distance_m', 'hr_avg', 'hr_max',
      'ascent_m', 'descent_m', 'intensity_override', 'meta',
    ],
    json: ['meta'],
    bool: [],
    naturalKey: ['hk_uuid'],
  },
  // M8 grease the groove
  gtg_programs: {
    columns: [
      'id', 'exercise_id', 'reps_per_set', 'window_start', 'window_end', 'interval_min', 'weekdays', 'active',
      'current_max', 'max_tested_at',
      // Notifications: ISO instant a manual pause ends (migration 0013).
      'paused_until',
      // Adaptive schedule (migration 0015): 'rest' | 'fit_window', and fit_window's minimum spacing in minutes.
      'schedule_mode', 'min_spacing_min',
      // Max-test reminders (migration 0022): days between max tests, 7..60.
      'max_test_interval_days',
    ],
    json: ['weekdays'],
    bool: ['active'],
  },
  // prompt_at (migration 0013): the instant of the notification prompt a set answers, so two devices answering the
  // same prompt keep one row. Null for sets logged from Today, MCP or the Live Activity, which are never rejected.
  // Besides the natural key, sync/gtg-prompts.ts rejects a new answer to a prompt another set already answered.
  gtg_sets: {
    columns: ['id', 'program_id', 'exercise_id', 'reps', 'status', 'at', 'prompt_at'],
    json: [],
    bool: [],
    naturalKey: ['program_id', 'prompt_at'],
    // A set deleted on one device must not make another device's answer to the same prompt a duplicate.
    naturalKeyLiveOnly: true,
  },
  // M9 protein. Custom foods only: `source` and `ref_version` are deliberately NOT listed, so the column
  // defaults ('custom' / NULL) always apply and a client can never forge an AFCD/OFF/USDA row. Global rows
  // (user_id NULL) are never pulled, and a push onto one is rejected as `forbidden`.
  foods: {
    columns: ['id', 'name', 'brand', 'barcode', 'protein_per_100g', 'kcal_per_100g', 'servings'],
    json: ['servings'],
    bool: [],
  },
  food_logs: { columns: ['id', 'at', 'food_id', 'grams', 'protein_g', 'kcal', 'note'], json: [], bool: [] },
  saved_meals: { columns: ['id', 'name', 'items'], json: ['items'], bool: [] },
};

/** D1 columns of a synced table that sync never writes (server-owned). The registry test allows them. */
export const SERVER_ONLY_COLUMNS: Record<string, readonly string[]> = {
  foods: ['source', 'ref_version'],
  // v1.1 §2: set only by activities/dedupe.ts; pulled with the row so History can hide duplicates.
  activities: ['duplicate_of'],
};

/**
 * Columns the server already syncs but the iOS app does not model yet. They are left out of the iOS contract fixture
 * (`ios/EddyTests/Fixtures/sync-tables.json`) until the iOS pass adds them; meanwhile the app's pushes omit them, which
 * leaves the server value unchanged (contracts §12.5). Remove an entry here, then run `pnpm sync-tables:export`, in the
 * same change that adds the column to the iOS model.
 */
export const IOS_PENDING_COLUMNS: Record<string, readonly string[]> = {
  equipment_profiles: ['available_loads'],
};

/** SYNC_TABLES as the iOS contract fixture sees it (pending columns removed). */
export function iosSyncContract(): Record<string, { columns: readonly string[]; json: readonly string[]; bool: readonly string[] }> {
  return Object.fromEntries(
    Object.entries(SYNC_TABLES).map(([name, def]) => {
      const pending = new Set(IOS_PENDING_COLUMNS[name] ?? []);
      const keep = (cols: readonly string[]) => cols.filter((c) => !pending.has(c));
      return [name, { columns: keep(def.columns), json: keep(def.json), bool: keep(def.bool) }];
    }),
  );
}

/** Converts a D1 row to its wire form: JSON columns parsed, 0/1 booleans to true/false. */
export function decodeRow(def: SyncTableDef, row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = { ...row };
  for (const col of def.json) {
    const v = out[col];
    if (typeof v === 'string') out[col] = JSON.parse(v);
  }
  for (const col of def.bool) {
    const v = out[col];
    if (v !== null && v !== undefined) out[col] = v === 1 || v === true;
  }
  return out;
}
