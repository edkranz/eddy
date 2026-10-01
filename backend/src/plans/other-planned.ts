import type { PlannedSessionRef } from '../engine/interference';
import { localDate } from '../lib/time';
import { addDays, zonedDateTimeToEpoch } from '../lib/zoned';
import { TemplateDoc } from '../shared/template-doc';
import { loadPlanSettings } from './settings';

/**
 * Planned sessions (status planned|started) on date−1..date+1 for the interference rule, excluding `excludeId` and
 * alternatives in the same variant group (only one variant of a day is ever done). Each `at` is its date at
 * preferred_training_time. With `now`, days before today are skipped and no session is placed before `now`
 * (like M4's projection of earlier plans).
 */
export async function loadOtherPlanned(
  db: D1Database,
  userId: string,
  date: string,
  opts: { excludeId: string | null; variantGroup: string | null; now?: number },
): Promise<PlannedSessionRef[]> {
  const settings = await loadPlanSettings(db, userId);
  let from = addDays(date, -1);
  if (opts.now !== undefined) {
    const today = localDate(new Date(opts.now).toISOString(), settings.timezone);
    if (today > from) from = today;
  }
  const { results } = await db
    .prepare(
      `SELECT id, date, doc FROM planned_workouts
        WHERE user_id = ? AND deleted_at IS NULL AND status IN ('planned', 'started')
          AND date >= ? AND date <= ? AND id <> ?
          AND (? IS NULL OR variant_group IS NULL OR variant_group <> ?)
        ORDER BY date, created_at`,
    )
    .bind(userId, from, addDays(date, 1), opts.excludeId ?? '', opts.variantGroup, opts.variantGroup)
    .all<{ id: string; date: string; doc: string }>();
  const out: PlannedSessionRef[] = [];
  for (const r of results) {
    let raw: unknown = null;
    try {
      raw = JSON.parse(r.doc);
    } catch {
      continue;
    }
    const doc = TemplateDoc.safeParse(raw);
    if (!doc.success) continue;
    const at = zonedDateTimeToEpoch(r.date, settings.preferredTrainingTime, settings.timezone);
    out.push({ id: r.id, at: opts.now === undefined ? at : Math.max(at, opts.now), doc: doc.data });
  }
  return out;
}
