import { reserveSeqStatement, SEQ_FROM_COUNTER } from '../db/seq';
import { gtgAnswersConflict } from '../engine/gtg-schedule';

const DAY_MS = 86_400_000;

/**
 * Notifications §9.3: the id of a live set of the same program that already answered the prompt a NEW pushed
 * `gtg_sets` row answers (`gtgAnswersConflict`), or null. Only live rows with a `prompt_at`, a `program_id` and an `at`
 * are checked; sets logged without a prompt (Today, the Live Activity, MCP) are never rejected. The exact same prompt is
 * the natural key's job (checked first, and backed by the unique index). Sets in `ignore` are skipped: tombstones in
 * the same push, which no longer answer anything. With `writtenBefore`, the row is already stored and only sets
 * written before it (lower server_seq) count.
 */
export async function findAnsweredPrompt(
  db: D1Database, userId: string, id: string, values: Map<string, unknown>,
  opts: { ignore?: ReadonlySet<string>; writtenBefore?: boolean } = {},
): Promise<string | null> {
  const promptAtRaw = values.get('prompt_at');
  const atRaw = values.get('at');
  const programId = values.get('program_id');
  if (typeof promptAtRaw !== 'string' || typeof atRaw !== 'string' || typeof programId !== 'string') return null;
  if (typeof values.get('deleted_at') === 'string') return null;
  const promptAt = Date.parse(promptAtRaw);
  const at = Date.parse(atRaw);
  if (!Number.isFinite(promptAt) || !Number.isFinite(at)) return null;
  const before = opts.writtenBefore ? ' AND server_seq < (SELECT server_seq FROM gtg_sets WHERE id = ? AND user_id = ?)' : '';
  // Any conflicting set was logged at or after this prompt; `at` is an ISO string, so a 2-day margin covers any offset.
  const { results } = await db
    .prepare(`SELECT id, at, prompt_at FROM gtg_sets
              WHERE user_id = ? AND program_id = ? AND deleted_at IS NULL AND id <> ? AND at >= ?${before} ORDER BY at`)
    .bind(userId, programId, id, new Date(promptAt - 2 * DAY_MS).toISOString(), ...(opts.writtenBefore ? [id, userId] : []))
    .all<{ id: string; at: string; prompt_at: string | null }>();
  for (const r of results) {
    if (opts.ignore?.has(r.id)) continue;
    const xAt = Date.parse(r.at);
    const xPrompt = r.prompt_at === null ? null : Date.parse(r.prompt_at);
    if (!Number.isFinite(xAt) || (xPrompt !== null && !Number.isFinite(xPrompt))) continue;
    if (gtgAnswersConflict({ promptAt, at }, { promptAt: xPrompt, at: xAt })) return r.id;
  }
  return null;
}

/**
 * Notifications §9.3 under a race: two pushes (or two rows of one push) can each pass findAnsweredPrompt before either
 * is written. After the write, each NEW answer is checked again against the sets written before it; one that conflicts
 * is tombstoned and returned, so the caller reports it as the usual `duplicate:` and the device drops its copy. D1
 * runs writes one at a time, so the later writer always sees the earlier one here and the earlier set always stays.
 * (A set updated by a third push in between gets a higher seq and is missed; that keeps both, as before this check.)
 */
export async function dropRacedAnswers(
  db: D1Database, userId: string, inserted: { id: string; updatedAt: string; values: Map<string, unknown> }[],
): Promise<{ id: string; answeredBy: string }[]> {
  const dropped: { id: string; answeredBy: string }[] = [];
  for (const c of inserted) {
    const answeredBy = await findAnsweredPrompt(db, userId, c.id, c.values, { writtenBefore: true });
    if (!answeredBy) continue;
    // Never older than the pushed row, so the tombstone wins last-writer-wins on every device.
    const now = new Date().toISOString();
    const stamp = c.updatedAt > now ? c.updatedAt : now;
    await db.batch([
      reserveSeqStatement(db, userId, 1),
      db.prepare(`UPDATE gtg_sets SET deleted_at = ?, updated_at = ?, server_seq = ${SEQ_FROM_COUNTER}
                  WHERE id = ? AND user_id = ? AND deleted_at IS NULL`)
        .bind(stamp, stamp, userId, 0, c.id, userId),
    ]);
    dropped.push({ id: c.id, answeredBy });
  }
  return dropped;
}
