import { z } from 'zod';
import { decodeRow, requireLiveRow, writeSyncedRow, type WireRow } from '../db/server-write';
import { SYNC_TABLES } from '../db/sync-tables';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { localDate } from '../lib/time';
import { addDays, isLocalDate, zonedDateTimeToEpoch } from '../lib/zoned';
import { loadPlanSettings } from '../plans/settings';

/** Contracts §4 (M2): values are stored in kg (weight), % (body_fat) or cm (circumferences). */
export const MEASUREMENT_KINDS = ['weight', 'body_fat', 'waist', 'chest', 'hips', 'neck', 'arm', 'thigh', 'calf'] as const;
type Kind = (typeof MEASUREMENT_KINDS)[number];
const RANGE: Record<'kg' | '%' | 'cm', { min: number; max: number }> = { kg: { min: 20, max: 400 }, '%': { min: 2, max: 70 }, cm: { min: 10, max: 300 } };
const storedUnit = (kind: Kind): 'kg' | '%' | 'cm' => (kind === 'weight' ? 'kg' : kind === 'body_fat' ? '%' : 'cm');
const LocalDateArg = z.string().refine(isLocalDate, { message: 'must be a real local date in YYYY-MM-DD form' });

export const LogMeasurementInput = z.object({
  kind: z.enum(MEASUREMENT_KINDS),
  value: z.number().positive(),
  unit: z.enum(['kg', 'lb', '%', 'cm', 'in']).optional().describe('Defaults to kg (weight), % (body_fat) or cm; lb and in are converted'),
  at: z.string().datetime({ offset: true }).optional().describe('When it was measured (ISO-8601); defaults to now'),
});
export type LogMeasurementInput = z.infer<typeof LogMeasurementInput>;

export const GetMeasurementsInput = z.object({
  kind: z.enum(MEASUREMENT_KINDS).optional(),
  from: LocalDateArg.optional().describe('First local date (inclusive)'),
  to: LocalDateArg.optional().describe('Last local date (inclusive)'),
  limit: z.number().int().min(1).max(500).default(100),
});
export type GetMeasurementsInput = z.infer<typeof GetMeasurementsInput>;

const round = (v: number, dp: number) => Math.round(v * 10 ** dp) / 10 ** dp;

function view(r: WireRow) {
  return { id: r.id as string, kind: r.kind as string, value: r.value as number, unit: r.unit as string, source: r.source as string, at: r.at as string };
}

export async function logBodyMeasurement(db: D1Database, userId: string, input: LogMeasurementInput, now: number) {
  const unit = storedUnit(input.kind);
  const given = input.unit ?? unit;
  let value = input.value;
  if (unit === 'kg' && given === 'lb') value = round(value * 0.45359237, 2);
  else if (unit === 'cm' && given === 'in') value = round(value * 2.54, 1);
  else if (given !== unit) {
    const allowed = unit === 'kg' ? 'kg or lb' : unit === 'cm' ? 'cm or in' : '%';
    throw new ApiError(400, 'bad_request', `${input.kind} is measured in ${allowed}, not ${given}`);
  }
  const range = RANGE[unit];
  if (value < range.min || value > range.max) {
    throw new ApiError(400, 'bad_request', `${input.kind} ${value} ${unit} is out of range; it must be between ${range.min} and ${range.max} ${unit}`);
  }
  const at = input.at ? new Date(input.at).toISOString() : new Date(now).toISOString();
  const row = await writeSyncedRow(db, userId, 'body_measurements', { id: uuidv7(), kind: input.kind, value, unit, source: 'claude', at });
  return { measurement: view(row) };
}

export async function getBodyMeasurements(db: D1Database, userId: string, input: GetMeasurementsInput) {
  const { timezone } = await loadPlanSettings(db, userId);
  if (input.from && input.to && input.from > input.to) throw new ApiError(400, 'bad_request', `from (${input.from}) is after to (${input.to})`);
  const lo = input.from ? new Date(zonedDateTimeToEpoch(input.from, '00:00', timezone)).toISOString() : '';
  const hi = input.to ? new Date(zonedDateTimeToEpoch(addDays(input.to, 1), '00:00', timezone)).toISOString() : '9999';
  const kindSql = input.kind ? ' AND kind = ?' : '';
  const { results } = await db
    .prepare(`SELECT * FROM body_measurements WHERE user_id = ? AND deleted_at IS NULL AND at >= ? AND at < ?${kindSql} ORDER BY at DESC, id DESC LIMIT ?`)
    .bind(...[userId, lo, hi, ...(input.kind ? [input.kind] : []), input.limit])
    .all<Record<string, unknown>>();
  const latestRows = await db
    .prepare(`SELECT m.* FROM body_measurements m
              WHERE m.user_id = ? AND m.deleted_at IS NULL AND m.id = (
                SELECT id FROM body_measurements x WHERE x.user_id = m.user_id AND x.kind = m.kind AND x.deleted_at IS NULL ORDER BY x.at DESC, x.id DESC LIMIT 1)`)
    .bind(userId).all<Record<string, unknown>>();
  const def = SYNC_TABLES.body_measurements!;
  const measurements = results.map((r) => ({ ...view(decodeRow(def, r)), local_date: localDate(r.at as string, timezone) }));
  const latest = Object.fromEntries(latestRows.results.map((r) => [r.kind as string, view(decodeRow(def, r))]));
  return { timezone, latest, measurements };
}

export async function deleteBodyMeasurement(db: D1Database, userId: string, id: string) {
  const row = await requireLiveRow(db, userId, 'body_measurements', id, `measurement '${id}' not found; call get_body_measurements to list measurement ids`);
  await writeSyncedRow(db, userId, 'body_measurements', { ...row, deleted_at: new Date().toISOString() });
  return { deleted: id, kind: row.kind, value: row.value, at: row.at };
}
