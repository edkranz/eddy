import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { api, authed, createTestUser } from './helpers';

interface RefBody {
  version: number;
  muscles?: { id: string; musclemap_ids: string[]; ref_version: number }[];
  exercises?: { id: string; user_id: null; muscles: unknown[]; eccentric_heavy: boolean; ref_version: number }[];
}

describe('seed', () => {
  it('is applied by test/setup.ts', async () => {
    const m = await env.DB.prepare(`SELECT count(*) AS n FROM muscles`).first<{ n: number }>();
    expect(m!.n).toBe(22);
    const e = await env.DB.prepare(`SELECT count(*) AS n FROM exercises WHERE user_id IS NULL`).first<{ n: number }>();
    expect(e!.n).toBeGreaterThan(870);
  });
});

describe('GET /v1/reference', () => {
  it('requires auth', async () => {
    expect((await api('/v1/reference')).status).toBe(401);
  });

  it('returns everything for since=0 with wire-format rows', async () => {
    const u = await createTestUser();
    const res = await authed(api, u.accessToken)('/v1/reference?since=0');
    expect(res.status).toBe(200);
    const body = await res.json<RefBody>();
    expect(body.version).toBeGreaterThanOrEqual(1);
    expect(body.muscles).toHaveLength(22);
    expect(body.muscles!.find((m) => m.id === 'chest')!.musclemap_ids).toEqual(['front:chest']);
    const pull = body.exercises!.find((e) => e.id === 'pullups')!;
    expect(pull.user_id).toBeNull();
    expect(Array.isArray(pull.muscles)).toBe(true);
    expect(typeof pull.eccentric_heavy).toBe('boolean');
  });

  it('returns only { version } when the client is current', async () => {
    const u = await createTestUser();
    const call = authed(api, u.accessToken);
    const { version } = await (await call('/v1/reference')).json<RefBody>();
    expect(await (await call(`/v1/reference?since=${version}`)).json()).toEqual({ version });
  });

  it('returns only rows changed after `since`', async () => {
    const u = await createTestUser();
    await env.DB.batch([
      env.DB.prepare(`UPDATE reference_meta SET value = '99' WHERE key = 'version'`),
      env.DB.prepare(`UPDATE exercises SET ref_version = 99, name = 'Pull-up' WHERE id = 'pullups'`),
    ]);
    const body = await (await authed(api, u.accessToken)('/v1/reference?since=98')).json<RefBody>();
    expect(body.version).toBe(99);
    expect(body.muscles).toEqual([]);
    expect(body.exercises!.map((e) => e.id)).toEqual(['pullups']);
  });

  it('never includes custom exercises', async () => {
    const u = await createTestUser();
    await env.DB.prepare(
      `INSERT INTO exercises (id, user_id, name, source, category, equipment, instructions, tracking_type, muscles, media, aliases, ref_version, created_at, updated_at)
       VALUES ('custom-1', ?, 'Mine', 'custom', 'strength', '[]', '[]', 'weight_reps', '[]', '[]', '[]', 1000, 'x', 'x')`,
    ).bind(u.userId).run();
    const body = await (await authed(api, u.accessToken)('/v1/reference?since=0')).json<RefBody>();
    expect(body.exercises!.some((e) => e.id === 'custom-1')).toBe(false);
  });

  it('rejects a bad since', async () => {
    const u = await createTestUser();
    expect((await authed(api, u.accessToken)('/v1/reference?since=-1')).status).toBe(400);
    expect((await authed(api, u.accessToken)('/v1/reference?since=abc')).status).toBe(400);
  });
});
