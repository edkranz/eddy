import { gtgAnswersConflict } from '../engine/gtg-schedule';

const DAY_MS = 86_400_000;

/**
 * Notifications §9.3: the id of a live set of the same program that already answered the prompt a NEW pushed
 * `gtg_sets` row answers (`gtgAnswersConflict`), or null. Only live rows with a `prompt_at`, a `program_id` and an `at`
 * are checked; sets logged without a prompt (Today, the Live Activity, MCP) are never rejected. The exact same prompt is
 * the natural key's job (checked first, and backed by the unique index). Sets in `ignore` are skipped: tombstones in
 * the same push, which no longer answer anything.
 */
export async function findAnsweredPrompt(
  db: D1Database, userId: string, id: string, values: Map<string, unknown>, ignore: ReadonlySet<string> = new Set(),
): Promise<string | null> {
  const promptAtRaw = values.get('prompt_at');
  const atRaw = values.get('at');
  const programId = values.get('program_id');
  if (typeof promptAtRaw !== 'string' || typeof atRaw !== 'string' || typeof programId !== 'string') return null;
  if (typeof values.get('deleted_at') === 'string') return null;
  const promptAt = Date.parse(promptAtRaw);
  const at = Date.parse(atRaw);
  if (!Number.isFinite(promptAt) || !Number.isFinite(at)) return null;
  // Any conflicting set was logged at or after this prompt; `at` is an ISO string, so a 2-day margin covers any offset.
  const { results } = await db
    .prepare(`SELECT id, at, prompt_at FROM gtg_sets
              WHERE user_id = ? AND program_id = ? AND deleted_at IS NULL AND id <> ? AND at >= ? ORDER BY at`)
    .bind(userId, programId, id, new Date(promptAt - 2 * DAY_MS).toISOString())
    .all<{ id: string; at: string; prompt_at: string | null }>();
  for (const r of results) {
    if (ignore.has(r.id)) continue;
    const xAt = Date.parse(r.at);
    const xPrompt = r.prompt_at === null ? null : Date.parse(r.prompt_at);
    if (!Number.isFinite(xAt) || (xPrompt !== null && !Number.isFinite(xPrompt))) continue;
    if (gtgAnswersConflict({ promptAt, at }, { promptAt: xPrompt, at: xAt })) return r.id;
  }
  return null;
}
