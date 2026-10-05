import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { authenticateApiKey, createApiKey, revokeApiKey } from '../src/apikeys/service';
import { createTestUser } from './helpers';
import { cspNonce, webGet, webPost, webSessionFor } from './web-harness';

async function signedIn() {
  const { userId } = await createTestUser();
  return { userId, ...(await webSessionFor(userId)) };
}

const activeKeys = async (userId: string) =>
  (await env.DB.prepare('SELECT id, name FROM api_keys WHERE user_id = ? AND revoked_at IS NULL').bind(userId).all<{ id: string; name: string }>()).results;

describe('GET / signed in', () => {
  it("lists only the user's live keys with name, prefix, created and last used", async () => {
    const me = await signedIn();
    const other = await signedIn();
    const mine = await createApiKey(env.DB, me.userId, 'Claude <Code>');
    await authenticateApiKey(env.DB, mine.key);
    const gone = await createApiKey(env.DB, me.userId, 'Old laptop');
    await revokeApiKey(env.DB, me.userId, gone.id);
    const theirs = await createApiKey(env.DB, other.userId, 'Not yours');

    const res = await webGet('/', me.cookie);
    expect(res.status).toBe(200);
    const html = await res.text();
    expect(html).toContain('Claude &#60;Code&#62;');
    expect(html).not.toContain('Claude <Code>');
    expect(html).toContain(mine.prefix);
    expect(html).toContain(mine.created_at.slice(0, 10));
    expect(html).not.toContain('Never');
    expect(html).not.toContain('Old laptop');
    expect(html).not.toContain('Not yours');
    expect(html).not.toContain(theirs.prefix);
    expect(html).not.toContain(mine.key);
    expect(html).toContain(`action="/web/keys/${mine.id}/revoke"`);
    expect(html).toContain(`name="csrf" value="${me.csrf}"`);
    expect(html).toContain('action="/web/keys"');
    expect(html).toContain('action="/web/logout"');
  });
});

describe('POST /web/keys', () => {
  it('creates a key for the signed-in user and shows it once with a Copy button', async () => {
    const me = await signedIn();
    const res = await webPost('/web/keys', { name: 'Claude Code', csrf: me.csrf }, me.cookie);
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    const html = await res.text();
    const key = /eddy_[A-Za-z0-9_-]{43}/.exec(html)?.[0];
    expect(key).toBeDefined();
    expect((await authenticateApiKey(env.DB, key!))?.userId).toBe(me.userId);
    expect(html).toContain('data-copy="new-key"');
    const nonce = cspNonce(res);
    expect(html).toContain(`<script nonce="${nonce}">`);
    expect(html).toContain('navigator.clipboard.writeText');
    expect((await activeKeys(me.userId)).map((k) => k.name)).toEqual(['Claude Code']);

    const again = await (await webGet('/', me.cookie)).text();
    expect(again).toContain('Claude Code');
    expect(again).not.toContain(key!);
  });

  it('rejects a missing, wrong or other-session CSRF token and creates nothing', async () => {
    const me = await signedIn();
    const other = await signedIn();
    for (const csrf of [undefined, 'nope', other.csrf]) {
      const fields: Record<string, string> = { name: 'Sneaky' };
      if (csrf !== undefined) fields.csrf = csrf;
      const res = await webPost('/web/keys', fields, me.cookie);
      expect(res.status).toBe(403);
    }
    expect(await activeKeys(me.userId)).toEqual([]);
  });

  it('refuses without a session', async () => {
    const res = await webPost('/web/keys', { name: 'x', csrf: 'x' });
    expect(res.status).toBe(401);
  });

  it('shows a validation error for an empty name', async () => {
    const me = await signedIn();
    const res = await webPost('/web/keys', { name: '   ', csrf: me.csrf }, me.cookie);
    expect(res.status).toBe(400);
    expect(await res.text()).toContain('name must be 1-60 characters');
    expect(await activeKeys(me.userId)).toEqual([]);
  });
});

describe('POST /web/keys/:id/revoke', () => {
  it("revokes the user's own key", async () => {
    const me = await signedIn();
    const k = await createApiKey(env.DB, me.userId, 'To revoke');
    const res = await webPost(`/web/keys/${k.id}/revoke`, { csrf: me.csrf }, me.cookie);
    expect(res.status).toBe(303);
    expect(res.headers.get('Location')).toBe('/');
    expect(await authenticateApiKey(env.DB, k.key)).toBeNull();
  });

  it("cannot revoke another user's key", async () => {
    const me = await signedIn();
    const other = await signedIn();
    const theirs = await createApiKey(env.DB, other.userId, 'Theirs');
    const res = await webPost(`/web/keys/${theirs.id}/revoke`, { csrf: me.csrf }, me.cookie);
    expect(res.status).toBe(404);
    expect(await authenticateApiKey(env.DB, theirs.key)).not.toBeNull();
  });

  it('rejects a bad CSRF token', async () => {
    const me = await signedIn();
    const k = await createApiKey(env.DB, me.userId, 'Keep');
    const res = await webPost(`/web/keys/${k.id}/revoke`, { csrf: 'bad' }, me.cookie);
    expect(res.status).toBe(403);
    expect(await authenticateApiKey(env.DB, k.key)).not.toBeNull();
  });
});
