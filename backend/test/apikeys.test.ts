import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { authenticateApiKey, createApiKey, generateApiKey, listApiKeys, revokeApiKey, sha256Hex } from '../src/apikeys/service';
import { createTestUser } from './helpers';

describe('generateApiKey', () => {
  it('uses the eddy_ prefix and 256 bits of randomness', () => {
    const a = generateApiKey();
    expect(a).toMatch(/^eddy_[A-Za-z0-9_-]{43}$/);
    expect(generateApiKey()).not.toBe(a);
  });
});

describe('api key lifecycle', () => {
  it('stores only the hash and returns the plaintext once', async () => {
    const { userId } = await createTestUser(env);
    const created = await createApiKey(env.DB, userId, '  Morning routine  ');
    expect(created.name).toBe('Morning routine');
    expect(created.prefix).toBe(created.key.slice(0, 12));
    const row = await env.DB.prepare('SELECT * FROM api_keys WHERE id = ?').bind(created.id).first<Record<string, unknown>>();
    expect(row?.key_hash).toBe(await sha256Hex(created.key));
    expect(Object.values(row ?? {})).not.toContain(created.key);
    const listed = await listApiKeys(env.DB, userId);
    expect(listed).toEqual([{ id: created.id, name: 'Morning routine', prefix: created.prefix, created_at: created.created_at, last_used_at: null, revoked_at: null }]);
  });

  it('authenticates a valid key and records last use', async () => {
    const { userId } = await createTestUser(env);
    const { key, id } = await createApiKey(env.DB, userId, 'cli');
    expect(await authenticateApiKey(env.DB, key)).toEqual({ userId, keyId: id });
    const [summary] = await listApiKeys(env.DB, userId);
    expect(summary!.last_used_at).not.toBeNull();
  });

  it('rejects revoked, unknown and malformed keys', async () => {
    const { userId } = await createTestUser(env);
    const { key, id } = await createApiKey(env.DB, userId, 'cli');
    await revokeApiKey(env.DB, userId, id);
    expect(await authenticateApiKey(env.DB, key)).toBeNull();
    expect(await authenticateApiKey(env.DB, generateApiKey())).toBeNull();
    expect(await authenticateApiKey(env.DB, 'aiofit_abc')).toBeNull();
    expect(await authenticateApiKey(env.DB, `${key}x`)).toBeNull();
    expect((await listApiKeys(env.DB, userId))[0]!.revoked_at).not.toBeNull();
  });

  it('revoking is idempotent and scoped to the owner', async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const { id } = await createApiKey(env.DB, a.userId, 'cli');
    await revokeApiKey(env.DB, a.userId, id);
    await expect(revokeApiKey(env.DB, a.userId, id)).resolves.toBeUndefined();
    await expect(revokeApiKey(env.DB, b.userId, id)).rejects.toMatchObject({ status: 404, code: 'not_found' });
  });

  it('validates the name', async () => {
    const { userId } = await createTestUser(env);
    await expect(createApiKey(env.DB, userId, '   ')).rejects.toMatchObject({ status: 400 });
    await expect(createApiKey(env.DB, userId, 'x'.repeat(61))).rejects.toMatchObject({ status: 400 });
  });
});
