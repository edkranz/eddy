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
] as const;
export type RowSection = (typeof ROW_SECTIONS)[number];

/** Exported for the record, never imported: the images are not in the file, so an imported row would point at nothing. */
export const EXPORT_ONLY_SECTIONS: readonly RowSection[] = ['progress_photos'];

/** Columns a section leaves out of the export (and an import ignores): storage paths that name the old account. */
const OMITTED_COLUMNS: Partial<Record<RowSection | 'user_settings', readonly string[]>> = {
  progress_photos: ['r2_key'],
  user_settings: ['id'],
};

/** The fields one row of `table` carries in the document: its sync columns plus created_at and updated_at. */
export function documentColumns(table: RowSection | 'user_settings'): string[] {
  const omitted = new Set(OMITTED_COLUMNS[table] ?? []);
  return [...SYNC_TABLES[table]!.columns.filter((c) => !omitted.has(c)), 'created_at', 'updated_at'];
}

/** A wire row (decodeRow output) reduced to its document fields, in column order. */
export function toDocumentRow(table: RowSection | 'user_settings', row: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const col of documentColumns(table)) out[col] = row[col] ?? null;
  return out;
}
