import { SYNC_TABLES } from '../db/sync-tables';

/**
 * The account export / import document (docs/export-format.md). Field names are the D1 column names (snake_case, as
 * on the sync wire); JSON columns are real JSON and boolean columns true/false, exactly as /v1/sync sends them.
 */
export const EXPORT_FORMAT = 'eddy-export';
export const EXPORT_VERSION = 1;

/**
 * Row sections in the order an import applies them: rows that others point at come first (custom exercises and foods,
 * folders, workouts before their exercises and sets, activities before the plans matched to them). Each section is
 * named after its table. `user_settings` is the separate `settings` object.
 */
export const ROW_SECTIONS = [
  'equipment_profiles',
  'exercises',
  'foods',
  'routine_folders',
  'routines',
  'workouts',
  'workout_exercises',
  'sets',
  'body_measurements',
  'progress_photos',
  'user_muscle_overrides',
  'user_skill_goals',
  'skill_measurements',
  'activities',
  'planned_workouts',
  'gtg_programs',
  'gtg_sets',
  'food_logs',
  'saved_meals',
  'user_exercise_settings',
] as const;
export type RowSection = (typeof ROW_SECTIONS)[number];

/** Exported for the record, never imported: the images are not in the file, so an imported row would point at nothing. */
export const EXPORT_ONLY_SECTIONS: readonly RowSection[] = ['progress_photos'];

/** The keys before the sections, in document order. */
export const HEADER_KEYS = ['format', 'version', 'exported_at', 'user', 'settings'] as const;
/**
 * The coach's server-only records (contracts §21, migration 0029). Not synced tables, so they have no server_seq and
 * are paged by id like the Hevy matches. Their JSON columns are real JSON in the document, and a row's fields are its
 * columns less `user_id`, in this order, ending with created_at and updated_at.
 */
export const COACH_SECTIONS = ['weekly_schedule_slots', 'limitations', 'coach_tasks'] as const;
export type CoachSection = (typeof COACH_SECTIONS)[number];
export const COACH_SECTION_COLUMNS: Readonly<Record<CoachSection, { columns: readonly string[]; json: readonly string[] }>> = {
  weekly_schedule_slots: {
    columns: ['id', 'weekday', 'kind', 'routine_id', 'run', 'start_time', 'note', 'sort', 'created_at', 'updated_at'],
    json: ['run'],
  },
  limitations: {
    columns: ['id', 'area', 'muscle_ids', 'exercise_ids', 'status', 'rule', 'started_on', 'resolved_on', 'created_at', 'updated_at'],
    json: ['muscle_ids', 'exercise_ids'],
  },
  coach_tasks: {
    columns: ['id', 'title', 'due_on', 'condition', 'status', 'outcome', 'done_at', 'created_at', 'updated_at'],
    json: [],
  },
};

/**
 * The sections after `settings`, in document (and import) order: the row sections, the Hevy name matches, then the
 * coach's records.
 */
export const DOCUMENT_SECTIONS = [...ROW_SECTIONS, 'hevy_exercise_map', ...COACH_SECTIONS] as const;
export type DocumentSection = (typeof DOCUMENT_SECTIONS)[number];

/**
 * The export contract this server writes (GET /v1/account/export?contract=…, docs/export-format.md "Export"). An app
 * writes the file in the section order it knows and refuses a page of a section it does not, so the server leaves
 * out the sections a client's contract predates. 1 (no parameter: apps from before contracts) is the sections up to
 * hevy_exercise_map; 2 adds user_exercise_settings and the coach's records.
 */
export const EXPORT_CONTRACT = 2;
const SINCE_CONTRACT_2: readonly DocumentSection[] = ['user_exercise_settings', ...COACH_SECTIONS];

/** The sections an export for `contract` holds, in document order. */
export function exportSections(contract: number): readonly DocumentSection[] {
  return contract >= 2 ? DOCUMENT_SECTIONS : DOCUMENT_SECTIONS.filter((s) => !SINCE_CONTRACT_2.includes(s));
}

/** Sections paged by their own key (id or name), not by server_seq: not synced tables. */
export const KEYED_SECTIONS: readonly DocumentSection[] = ['hevy_exercise_map', ...COACH_SECTIONS];

/**
 * Rows one import request may carry (settings and Hevy matches count). With the import mode of the sync push
 * (sync/service.ts ApplyOptions) each section of a part is one push of at most MAX_PUSH rows: a few bulk lookups and
 * one write batch, so a part costs a few to a dozen D1 queries whatever its rows, and about 4 ms of CPU (measured for
 * 500 GTG sets, sets or activities: JSON parse, checks and statements). A bigger file is sent in parts, each a valid
 * document with a slice of the sections (the app splits files itself, docs/export-format.md).
 */
export const MAX_IMPORT_ROWS = 500;
/**
 * Lower per-part limits for sections whose rows cost more CPU to check: routine and plan docs are validated against
 * their schemas row by row, and a doc is often a few kB of JSON. Also the export's page size for those sections.
 */
export const SECTION_PART_ROWS: Readonly<Partial<Record<DocumentSection, number>>> = { routines: 200, planned_workouts: 200 };
/**
 * Request body limit for POST /v1/account/import. A part inside the row limits is a few hundred kB; the limit keeps a
 * hand-made file of huge rows from spending the request's CPU on JSON parsing. The app splits a part over it again.
 */
export const MAX_IMPORT_BYTES = 2 * 1024 * 1024;
/**
 * Rows per export page (GET /v1/account/export?cursor=…), SECTION_PART_ROWS for doc-heavy sections. About 3 µs of CPU
 * per row was measured for a page's read, decode and JSON, so a page stays a few ms, inside the Workers Free plan's
 * 10 ms per request.
 */
export const EXPORT_PAGE_ROWS = 1000;

/** Rows of `section` per import part and per export page. */
export const sectionPageRows = (section: DocumentSection, all: number) => Math.min(all, SECTION_PART_ROWS[section] ?? all);

/**
 * The file format and its limits as the app needs them, written to ios/EddyTests/Fixtures/account-export.json by
 * `pnpm sync-tables:export`; test/sync-contract.test.ts fails when that file is stale, and the iOS AccountDataTests
 * check the app's constants against it.
 */
export function accountExportContract() {
  return {
    format: EXPORT_FORMAT,
    version: EXPORT_VERSION,
    export_contract: EXPORT_CONTRACT,
    header_keys: [...HEADER_KEYS],
    sections: [...DOCUMENT_SECTIONS],
    export_only_sections: [...EXPORT_ONLY_SECTIONS],
    import_part_rows: MAX_IMPORT_ROWS,
    import_section_part_rows: { ...SECTION_PART_ROWS },
    import_part_bytes: MAX_IMPORT_BYTES,
  };
}

/** Columns a section leaves out of the export (and an import ignores): storage paths that name the old account. */
const OMITTED_COLUMNS: Partial<Record<RowSection | 'user_settings', readonly string[]>> = {
  progress_photos: ['r2_key'],
  user_settings: ['id'],
};

/** Each table's document fields, built once: its sync columns (less OMITTED_COLUMNS) plus created_at and updated_at. */
const DOCUMENT_COLUMNS: Readonly<Record<RowSection | 'user_settings', readonly string[]>> = Object.fromEntries(
  [...ROW_SECTIONS, 'user_settings' as const].map((table) => {
    const omitted = new Set(OMITTED_COLUMNS[table] ?? []);
    return [table, [...SYNC_TABLES[table]!.columns.filter((c) => !omitted.has(c)), 'created_at', 'updated_at']];
  }),
) as unknown as Record<RowSection | 'user_settings', readonly string[]>;

/** The fields one row of `table` carries in the document, in column order. */
export function documentColumns(table: RowSection | 'user_settings'): readonly string[] {
  return DOCUMENT_COLUMNS[table];
}

/** A wire row (decodeRow output) reduced to its document fields, in column order. */
export function toDocumentRow(table: RowSection | 'user_settings', row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const col of DOCUMENT_COLUMNS[table]) out[col] = row[col] ?? null;
  return out;
}
