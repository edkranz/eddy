import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { apiFetch, BASE, workerFetch } from './m4-fixtures';

describe('/v1/api-keys', () => {
  it('creates, lists and revokes a key', async () => {
    const { accessToken } = await createTestUser(env);
    const created = await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: JSON.stringify({ name: 'Claude Code' }) });
    expect(created.status).toBe(201);
    const body = await created.json<{ id: string; key: string; prefix: string }>();
    expect(body.key).toMatch(/^eddy_/);

    const listed = await (await apiFetch('/v1/api-keys', accessToken)).json<{ api_keys: Record<string, unknown>[] }>();
    expect(listed.api_keys).toHaveLength(1);
    expect(listed.api_keys[0]).not.toHaveProperty('key');
    expect(listed.api_keys[0]).not.toHaveProperty('key_hash');

    const del = await apiFetch(`/v1/api-keys/${body.id}`, accessToken, { method: 'DELETE' });
    expect(del.status).toBe(204);
    const after = await (await apiFetch('/v1/api-keys', accessToken)).json<{ api_keys: { revoked_at: string | null }[] }>();
    expect(after.api_keys[0]!.revoked_at).not.toBeNull();
  });

  it('requires a session', async () => {
    const res = await workerFetch(`${BASE()}/v1/api-keys`);
    expect(res.status).toBe(401);
  });

  it('rejects bad bodies and unknown ids', async () => {
    const { accessToken } = await createTestUser(env);
    expect((await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: '{' })).status).toBe(400);
    expect((await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: JSON.stringify({}) })).status).toBe(400);
    const missing = await apiFetch('/v1/api-keys/0192aaaa-0000-7000-8000-000000000000', accessToken, { method: 'DELETE' });
    expect(missing.status).toBe(404);
    expect((await missing.json<{ error: { code: string } }>()).error.code).toBe('not_found');
  });
});
