import { allocateSeq } from '../db/seq';
import { ApiError, unauthorized } from '../lib/errors';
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

const appleIdConflict = () => new ApiError(409, 'conflict', 'This Apple ID is already linked to another account');

/**
 * Links a verified Apple `sub` to an account created without Apple. Linking the sub the account already has is a
 * no-op; a sub owned by another account, or an account already linked to a different sub, is 409 conflict.
 */
export async function linkAppleSub(db: D1Database, userId: string, appleSub: string): Promise<AccountSummary> {
  const owner = await db.prepare(`SELECT id FROM users WHERE apple_sub = ?`).bind(appleSub).first<{ id: string }>();
  if (owner) {
    if (owner.id !== userId) throw appleIdConflict();
    return { user_id: userId, apple_linked: true };
  }
  let changes: number;
  try {
    const result = await db
      .prepare(`UPDATE users SET apple_sub = ? WHERE id = ? AND substr(apple_sub, 1, ?) = ?`)
      .bind(appleSub, userId, UNLINKED_APPLE_SUB_PREFIX.length, UNLINKED_APPLE_SUB_PREFIX)
      .run();
    changes = result.meta.changes;
  } catch (err) {
    // UNIQUE(apple_sub): another account claimed this sub between the lookup and the update.
    if (String(err).includes('UNIQUE')) throw appleIdConflict();
    throw err;
  }
  if (changes !== 1) {
    await accountSummary(db, userId); // 401 when the user no longer exists
    throw new ApiError(409, 'conflict', 'This account is already linked to a different Apple ID');
  }
  return { user_id: userId, apple_linked: true };
}

export const INSERT_USER_SQL = `INSERT INTO users (id, apple_sub, email, created_at) VALUES (?, ?, ?, ?)`;

export function insertUserBindings(id: string, appleSub: string, email: string | null, now: string): (string | null)[] {
  return [id, appleSub, email, now];
}

/** The user_settings row every new account starts with (id == user id); binds `defaultSettingsBindings`. */
export const INSERT_DEFAULT_SETTINGS_SQL = `INSERT INTO user_settings (id, plates, bands, preferences, user_id, created_at, updated_at, server_seq)
VALUES (?, ?, ?, '{}', ?, ?, ?, ?)`;

export function defaultSettingsBindings(userId: string, now: string, serverSeq: number): (string | number)[] {
  return [userId, toJsonColumn(DEFAULT_PLATES), toJsonColumn(DEFAULT_BANDS), userId, now, now, serverSeq];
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
    db.prepare(INSERT_USER_SQL).bind(...insertUserBindings(id, appleSub, email ?? null, now)),
    db.prepare(INSERT_DEFAULT_SETTINGS_SQL).bind(...defaultSettingsBindings(id, now, seq)),
  ]);
  return { id, created: true };
}
