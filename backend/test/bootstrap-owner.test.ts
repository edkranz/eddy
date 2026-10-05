import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { authenticateApiKey, sha256Hex } from '../src/apikeys/service';
import {
  BOOTSTRAP_KEY_NAME,
  bootstrapStatements,
  parseBootstrapArgs,
  planBootstrap,
  sqlLiteral,
} from '../src/auth/bootstrap';
import { findOrCreateUser } from '../src/auth/users';
import { isUuid } from '../src/lib/ids';
import { api, authed, jsonBody } from './helpers';

async function run(statements: string[]): Promise<void> {
  for (const sql of statements) await env.DB.prepare(sql).run();
}

const SETTINGS_IGNORED = new Set(['id', 'user_id', 'created_at', 'updated_at']);
async function settingsDefaults(userId: string): Promise<Record<string, unknown>> {
  const row = await env.DB.prepare('SELECT * FROM user_settings WHERE id = ?').bind(userId).first<Record<string, unknown>>();
  expect(row).not.toBeNull();
  return Object.fromEntries(Object.entries(row!).filter(([k]) => !SETTINGS_IGNORED.has(k)));
}

describe('sqlLiteral', () => {
  it('quotes strings, escapes single quotes and passes numbers and null through', () => {
    expect(sqlLiteral("it's")).toBe("'it''s'");
    expect(sqlLiteral(7)).toBe('7');
    expect(sqlLiteral(null)).toBe('NULL');
    expect(() => sqlLiteral(Number.NaN)).toThrow();
  });
});

describe('bootstrapStatements', () => {
  it('creates an unlinked owner with the first-sign-in settings row and a hashed key', async () => {
    const plan = await bootstrapStatements({ mode: 'create' });
    expect(isUuid(plan.userId)).toBe(true);
    expect(plan.key).toMatch(/^eddy_[A-Za-z0-9_-]{43}$/);
    // The plaintext key never appears in the SQL.
    expect(plan.statements.join('\n')).not.toContain(plan.key);
    expect(plan.statements.join('\n')).toContain(await sha256Hex(plan.key));
    expect(plan.statements.every((s) => !s.includes('?'))).toBe(true);

    await run(plan.statements);

    const user = await env.DB.prepare('SELECT apple_sub, email FROM users WHERE id = ?').bind(plan.userId).first();
    expect(user).toEqual({ apple_sub: `unlinked:${plan.userId}`, email: null });
    const counter = await env.DB.prepare('SELECT value FROM sync_counters WHERE user_id = ?').bind(plan.userId).first<{ value: number }>();
    expect(counter?.value).toBe(1);

    // Same defaults as a first Sign in with Apple.
    const apple = await findOrCreateUser(env.DB, `test-${crypto.randomUUID()}`);
    expect(await settingsDefaults(plan.userId)).toEqual(await settingsDefaults(apple.id));

    const key = await env.DB.prepare('SELECT name, prefix, key_hash, revoked_at FROM api_keys WHERE user_id = ?')
      .bind(plan.userId)
      .first();
    expect(key).toEqual({ name: BOOTSTRAP_KEY_NAME, prefix: plan.key.slice(0, 12), key_hash: await sha256Hex(plan.key), revoked_at: null });
    expect((await authenticateApiKey(env.DB, plan.key))?.userId).toBe(plan.userId);
  });

  it('produces an account that can sign in with the key and is not Apple-linked', async () => {
    const plan = await bootstrapStatements({ mode: 'create' });
    await run(plan.statements);
    const res = await api('/v1/auth/key', jsonBody({ api_key: plan.key }));
    expect(res.status).toBe(200);
    const { access_token } = await res.json<{ access_token: string }>();
    expect(await (await authed(api, access_token)('/v1/me')).json()).toEqual({ user_id: plan.userId, apple_linked: false });
  });

  it('only mints a key for an existing user', async () => {
    const existing = await findOrCreateUser(env.DB, `test-${crypto.randomUUID()}`);
    const plan = await bootstrapStatements({ mode: 'mint', userId: existing.id });
    expect(plan.userId).toBe(existing.id);
    expect(plan.statements).toHaveLength(1);
    expect(plan.statements[0]).toMatch(/^INSERT INTO api_keys /);
    await run(plan.statements);
    expect((await authenticateApiKey(env.DB, plan.key))?.userId).toBe(existing.id);
  });
});

describe('planBootstrap', () => {
  it('creates the owner when the database has no users', () => {
    expect(planBootstrap([], undefined)).toEqual({ mode: 'create' });
  });

  it('refuses when any user exists and no --user is given', () => {
    expect(() => planBootstrap(['u1'], undefined)).toThrow(/already has 1 user/);
  });

  it('mints a key for --user only when that user exists', () => {
    expect(planBootstrap(['u1', 'u2'], 'u2')).toEqual({ mode: 'mint', userId: 'u2' });
    expect(() => planBootstrap(['u1'], 'u9')).toThrow(/No user u9/);
    expect(() => planBootstrap([], 'u9')).toThrow(/No user u9/);
  });
});

describe('parseBootstrapArgs', () => {
  it('defaults to the local database', () => {
    expect(parseBootstrapArgs(['--out', 'k.txt'])).toEqual({ target: 'local', out: 'k.txt' });
  });

  it('accepts --remote and --user', () => {
    expect(parseBootstrapArgs(['--remote', '--user', 'abc', '--out', '/tmp/k'])).toEqual({ target: 'remote', userId: 'abc', out: '/tmp/k' });
    expect(parseBootstrapArgs(['--local', '--out=/tmp/k'])).toEqual({ target: 'local', out: '/tmp/k' });
  });

  it('requires --out and rejects conflicting or unknown flags', () => {
    expect(() => parseBootstrapArgs([])).toThrow(/--out/);
    expect(() => parseBootstrapArgs(['--out'])).toThrow(/--out/);
    expect(() => parseBootstrapArgs(['--local', '--remote', '--out', 'k'])).toThrow(/either/);
    expect(() => parseBootstrapArgs(['--out', 'k', '--key', 'x'])).toThrow(/Unknown/);
  });
});
