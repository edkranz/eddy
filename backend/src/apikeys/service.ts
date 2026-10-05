import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { randomToken, sha256Hex } from '../lib/crypto';
import { nowIso } from '../lib/time';

export { sha256Hex };

export const API_KEY_PREFIX = 'eddy_';
const KEY_BYTES = 32;
const KEY_LENGTH = API_KEY_PREFIX.length + 43; // 32 bytes → 43 unpadded base64url chars
const DISPLAY_PREFIX_LENGTH = 12;
const LAST_USED_RESOLUTION_MS = 60_000;

export interface ApiKeySummary {
  id: string;
  name: string;
  prefix: string;
  created_at: string;
  last_used_at: string | null;
  revoked_at: string | null;
}
export interface CreatedApiKey extends ApiKeySummary { key: string }

export function generateApiKey(): string {
  return API_KEY_PREFIX + randomToken(KEY_BYTES);
}

export const INSERT_API_KEY_SQL = 'INSERT INTO api_keys (id, user_id, name, prefix, key_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)';

/** A fresh key and the `INSERT_API_KEY_SQL` bindings that store only its hash. Validates the name. */
export async function newApiKeyRecord(
  userId: string,
  name: string,
  created_at = nowIso(),
): Promise<{ key: string; summary: ApiKeySummary; bindings: string[] }> {
  const trimmed = name.trim();
  if (trimmed.length < 1 || trimmed.length > 60) throw new ApiError(400, 'bad_request', 'name must be 1-60 characters');
  const key = generateApiKey();
  const id = uuidv7();
  const prefix = key.slice(0, DISPLAY_PREFIX_LENGTH);
  return {
    key,
    summary: { id, name: trimmed, prefix, created_at, last_used_at: null, revoked_at: null },
    bindings: [id, userId, trimmed, prefix, await sha256Hex(key), created_at],
  };
}

export async function createApiKey(db: D1Database, userId: string, name: string): Promise<CreatedApiKey> {
  const { key, summary, bindings } = await newApiKeyRecord(userId, name);
  await db.prepare(INSERT_API_KEY_SQL).bind(...bindings).run();
  return { ...summary, key };
}

export async function listApiKeys(db: D1Database, userId: string): Promise<ApiKeySummary[]> {
  const { results } = await db
    .prepare('SELECT id, name, prefix, created_at, last_used_at, revoked_at FROM api_keys WHERE user_id = ? ORDER BY created_at DESC, id DESC')
    .bind(userId)
    .all<ApiKeySummary>();
  return results;
}

export async function revokeApiKey(db: D1Database, userId: string, id: string): Promise<void> {
  const row = await db.prepare('SELECT revoked_at FROM api_keys WHERE id = ? AND user_id = ?').bind(id, userId).first<{ revoked_at: string | null }>();
  if (!row) throw new ApiError(404, 'not_found', `API key '${id}' not found`);
  if (row.revoked_at) return;
  await db.prepare('UPDATE api_keys SET revoked_at = ? WHERE id = ? AND user_id = ?').bind(nowIso(), id, userId).run();
}

/**
 * Resolves a bearer token to its owner. Returns null for anything that is not a live `eddy_` key.
 * The lookup is by SHA-256 of the whole key (unique index), so no secret is ever compared byte by byte.
 */
export async function authenticateApiKey(db: D1Database, token: string, now = Date.now()): Promise<{ userId: string; keyId: string } | null> {
  if (!token.startsWith(API_KEY_PREFIX) || token.length !== KEY_LENGTH) return null;
  const row = await db
    .prepare('SELECT id, user_id, revoked_at, last_used_at FROM api_keys WHERE key_hash = ?')
    .bind(await sha256Hex(token))
    .first<{ id: string; user_id: string; revoked_at: string | null; last_used_at: string | null }>();
  if (!row || row.revoked_at) return null;
  const threshold = new Date(now - LAST_USED_RESOLUTION_MS).toISOString();
  if (!row.last_used_at || row.last_used_at < threshold) {
    await db.prepare('UPDATE api_keys SET last_used_at = ? WHERE id = ?').bind(new Date(now).toISOString(), row.id).run();
  }
  return { userId: row.user_id, keyId: row.id };
}
