import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { isoWeekday } from '../lib/zoned';
import { WeeklyScheduleShape, type WeeklySchedule, type WeeklySlot } from '../shared/coach';

/**
 * The weekly schedule (#37 - Weekly schedule, #34 - Training time per weekday): the coach's template week, one row per
 * session in `weekly_schedule_slots` (migration 0030; server-only). Equipment is not stored here: a profile's
 * `default_weekdays` stay the one source for where.
 */

interface SlotRow {
  weekday: number;
  kind: WeeklySlot['kind'];
  routine_id: string | null;
  run: string | null;
  start_time: string | null;
  note: string | null;
}

/** Slot kinds that carry a time the plan checks fall back to. */
export type TimedKind = 'strength' | 'run';

const badRequest = (message: string) => new ApiError(400, 'bad_request', message);

/** One slot as the tools show it: absent fields are left out, not null. */
function toSlot(row: SlotRow): WeeklySlot {
  const slot: WeeklySlot = { kind: row.kind };
  if (row.routine_id !== null) slot.routine_id = row.routine_id;
  if (row.run !== null) slot.run = JSON.parse(row.run) as WeeklySlot['run'];
  if (row.start_time !== null) slot.start_time = row.start_time;
  if (row.note !== null) slot.note = row.note;
  return slot;
}

/** The whole week, weekdays in order, each weekday's sessions in the order the coach gave them. */
export async function getWeeklySchedule(db: D1Database, userId: string): Promise<WeeklySchedule> {
  const { results } = await db
    .prepare('SELECT weekday, kind, routine_id, run, start_time, note FROM weekly_schedule_slots WHERE user_id = ? ORDER BY weekday, sort, id')
    .bind(userId)
    .all<SlotRow>();
  const days: WeeklySchedule['days'] = [];
  for (const row of results) {
    const last = days[days.length - 1];
    if (last && last.weekday === row.weekday) last.sessions.push(toSlot(row));
    else days.push({ weekday: row.weekday, sessions: [toSlot(row)] });
  }
  return { days };
}

/** Routine ids of this account that are live. */
async function liveRoutineIds(db: D1Database, userId: string, ids: string[]): Promise<Set<string>> {
  const found = new Set<string>();
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const { results } = await db
      .prepare(`SELECT id FROM routines WHERE user_id = ? AND deleted_at IS NULL AND id IN (${chunk.map(() => '?').join(', ')})`)
      .bind(userId, ...chunk)
      .all<{ id: string }>();
    for (const r of results) found.add(r.id);
  }
  return found;
}

/**
 * Replaces the whole week in one batch. Checks, before anything is written: every slot's fields (run description, times,
 * note length), a weekday once, `rest` alone on its weekday (400 `rest_conflict`) and every routine_id (a live routine
 * of this account). A failed check leaves the stored week as it was.
 */
export async function setWeeklySchedule(db: D1Database, userId: string, input: WeeklySchedule, now: number): Promise<WeeklySchedule> {
  const parsed = WeeklyScheduleShape.safeParse(input);
  if (!parsed.success) {
    throw badRequest(`invalid weekly schedule: ${parsed.error.issues.map((i) => `${i.path.join('.') || '(root)'}: ${i.message}`).join('; ')}`);
  }
  const days = [...parsed.data.days].sort((a, b) => a.weekday - b.weekday);
  const seen = new Set<number>();
  for (const day of days) {
    if (seen.has(day.weekday)) throw badRequest(`weekday ${day.weekday} appears twice; list all of a weekday's sessions together in one day`);
    seen.add(day.weekday);
    if (day.sessions.length > 1 && day.sessions.some((s) => s.kind === 'rest')) {
      throw new ApiError(400, 'rest_conflict',
        `rest_conflict: weekday ${day.weekday} has a rest slot and ${day.sessions.length - 1} other session${day.sessions.length === 2 ? '' : 's'}. ` +
        'A rest day must be the only session on its weekday: drop the rest slot, or move the other sessions to another weekday.');
    }
  }
  const routineIds = [...new Set(days.flatMap((d) => d.sessions.flatMap((s) => (s.routine_id ? [s.routine_id] : []))))];
  if (routineIds.length > 0) {
    const live = await liveRoutineIds(db, userId, routineIds);
    const missing = routineIds.find((id) => !live.has(id));
    if (missing !== undefined) throw badRequest(`routine '${missing}' not found; list_routines shows routine ids`);
  }

  const at = new Date(now).toISOString();
  const insert = db.prepare(
    `INSERT INTO weekly_schedule_slots (id, user_id, weekday, kind, routine_id, run, start_time, note, sort, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  );
  const statements = [db.prepare('DELETE FROM weekly_schedule_slots WHERE user_id = ?').bind(userId)];
  for (const day of days) {
    day.sessions.forEach((s, sort) => {
      statements.push(insert.bind(
        uuidv7(now), userId, day.weekday, s.kind, s.routine_id ?? null, s.run ? JSON.stringify({ v: 1, ...s.run }) : null,
        s.start_time ?? null, s.note ?? null, sort, at, at,
      ));
    });
  }
  await db.batch(statements);
  return getWeeklySchedule(db, userId);
}

/** `${weekday}:${kind}` → the first timed slot's HH:MM for that weekday and kind. */
export type SlotTimes = ReadonlyMap<string, string>;

export const NO_SLOT_TIMES: SlotTimes = new Map();

/** The time of each weekday's first strength and first run slot that has one (one read; `rest` slots have no time). */
export async function loadSlotTimes(db: D1Database, userId: string): Promise<SlotTimes> {
  const { results } = await db
    .prepare(`SELECT weekday, kind, start_time FROM weekly_schedule_slots
               WHERE user_id = ? AND kind IN ('strength', 'run') AND start_time IS NOT NULL ORDER BY weekday, sort, id`)
    .bind(userId)
    .all<{ weekday: number; kind: TimedKind; start_time: string }>();
  const out = new Map<string, string>();
  for (const r of results) {
    const key = `${r.weekday}:${r.kind}`;
    if (!out.has(key)) out.set(key, r.start_time);
  }
  return out;
}

/** The schedule's time for the plan kind on `date`'s weekday, or null when it has none. */
export function slotTimeFor(slots: SlotTimes, date: string, kind: TimedKind): string | null {
  return slots.get(`${isoWeekday(date)}:${kind}`) ?? null;
}
