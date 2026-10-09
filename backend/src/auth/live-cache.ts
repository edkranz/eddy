/**
 * Per-isolate memory of sessions (app access tokens) and users (MCP OAuth tokens) that D1 recently confirmed are still
 * there, so most requests skip that D1 round trip. An entry lives LIVE_TTL_MS, and at most LIVE_MAX entries are kept
 * (the oldest goes first).
 *
 * The cost of the cache is a window: after an account is deleted, a request that lands on another isolate can still
 * pass the check for up to LIVE_TTL_MS. It cannot write: every server write reserves its server_seq through
 * reserveSeqStatement, which reserves nothing once the users row is gone, so the write's batch fails (db/seq.ts), and
 * photo uploads check the user before storing anything. Reads in that window find no rows (they were deleted in the
 * same transaction). The isolate that deletes the account forgets the user at once (`forgetUser`).
 */
export const LIVE_TTL_MS = 60_000;
export const LIVE_MAX = 1000;

const sessions = new Map<string, { userId: string; until: number }>();
const users = new Map<string, number>();

function remember<V>(map: Map<string, V>, key: string, value: V): void {
  map.delete(key);
  if (map.size >= LIVE_MAX) map.delete(map.keys().next().value!);
  map.set(key, value);
}

/** True when the session exists for this user and is not revoked (from memory when D1 said so in the last minute). */
export async function isSessionLive(db: D1Database, sessionId: string, userId: string, now = Date.now()): Promise<boolean> {
  const hit = sessions.get(sessionId);
  if (hit && hit.userId === userId && hit.until > now) return true;
  const live = await db.prepare('SELECT 1 AS live FROM sessions WHERE id = ? AND user_id = ? AND revoked_at IS NULL')
    .bind(sessionId, userId).first();
  if (!live) {
    sessions.delete(sessionId);
    return false;
  }
  remember(sessions, sessionId, { userId, until: now + LIVE_TTL_MS });
  return true;
}

/** True when the account exists (from memory when D1 said so in the last minute). */
export async function isUserLive(db: D1Database, userId: string, now = Date.now()): Promise<boolean> {
  const until = users.get(userId);
  if (until !== undefined && until > now) return true;
  const live = await db.prepare('SELECT 1 AS live FROM users WHERE id = ?').bind(userId).first();
  if (!live) {
    users.delete(userId);
    return false;
  }
  remember(users, userId, now + LIVE_TTL_MS);
  return true;
}

/** Drops everything remembered about the user (account deletion, in the isolate that deletes it). */
export function forgetUser(userId: string): void {
  users.delete(userId);
  for (const [id, s] of sessions) if (s.userId === userId) sessions.delete(id);
}

/** Empties the cache (tests). */
export function clearLiveCache(): void {
  sessions.clear();
  users.clear();
}
