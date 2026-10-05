import { allocateSeq } from '../db/seq';
import { unauthorized } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { toJsonColumn } from '../lib/json';
import { nowIso } from '../lib/time';

/** Plates per side of the bar. */
export const DEFAULT_PLATES = [
  { kg: 25, count: 2 },
  { kg: 20, count: 1 },
  { kg: 15, count: 1 },
  { kg: 10, count: 1 },
  { kg: 5, count: 1 },
  { kg: 2.5, count: 1 },
  { kg: 1.25, count: 1 },
];

/** Rogue Monster Band ratings (docs/research/calisthenics-progressions.md). */
export const DEFAULT_BANDS = [
  { color: 'orange', kg: 4 },
  { color: 'red', kg: 8 },
  { color: 'blue', kg: 14 },
  { color: 'green', kg: 18 },
  { color: 'black', kg: 29 },
  { color: 'purple', kg: 43 },
];

/** apple_sub prefix of an account created without Apple (access-key sign-in); linking replaces it. */
export const UNLINKED_APPLE_SUB_PREFIX = 'unlinked:';

export const unlinkedAppleSub = (userId: string) => `${UNLINKED_APPLE_SUB_PREFIX}${userId}`;

export interface AccountSummary {
  user_id: string;
  apple_linked: boolean;
}

export async function accountSummary(db: D1Database, userId: string): Promise<AccountSummary> {
  const row = await db.prepare(`SELECT apple_sub FROM users WHERE id = ?`).bind(userId).first<{ apple_sub: string }>();
  if (!row) throw unauthorized('Unknown user');
  return { user_id: userId, apple_linked: !row.apple_sub.startsWith(UNLINKED_APPLE_SUB_PREFIX) };
}

export interface UserRecord {
  id: string;
  created: boolean;
}

/**
 * Finds the user for an Apple `sub`, or creates it together with a default user_settings row
 * (id == user id) so the first sync pull delivers settings to the device.
 */
export async function findOrCreateUser(db: D1Database, appleSub: string, email?: string): Promise<UserRecord> {
  const existing = await db.prepare(`SELECT id FROM users WHERE apple_sub = ?`).bind(appleSub).first<{ id: string }>();
  if (existing) {
    if (email) await db.prepare(`UPDATE users SET email = ? WHERE id = ?`).bind(email, existing.id).run();
    return { id: existing.id, created: false };
  }
  const id = uuidv7();
  const now = nowIso();
  const seq = await allocateSeq(db, id, 1);
  await db.batch([
    db.prepare(`INSERT INTO users (id, apple_sub, email, created_at) VALUES (?, ?, ?, ?)`).bind(id, appleSub, email ?? null, now),
    db
      .prepare(
        `INSERT INTO user_settings (id, plates, bands, preferences, user_id, created_at, updated_at, server_seq)
         VALUES (?, ?, ?, '{}', ?, ?, ?, ?)`,
      )
      .bind(id, toJsonColumn(DEFAULT_PLATES), toJsonColumn(DEFAULT_BANDS), id, now, now, seq),
  ]);
  return { id, created: true };
}
