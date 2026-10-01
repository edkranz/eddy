import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { callJson, connectWithToken } from './mcp-harness';
import { BASE, insertEquipmentProfile, workerFetch } from './m4-fixtures';
import { cookieHeader, openConsent, pkce, REDIRECT, registerClient, submitConsent } from './oauth-harness';

describe('OAuth authorize flow', () => {
  it('shows a consent page that names the client and where tokens go', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const { res, html, handle } = await openConsent(clientId, challenge);
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('text/html');
    expect(res.headers.get('Content-Security-Policy')).toContain("frame-ancestors 'none'");
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
    expect(html).toContain('Allow Claude to use your Eddy training data?');
    expect(html).toContain('<strong>claude.ai</strong>');
    expect(html).toContain('Continue with Apple');
    expect(html).toContain('name="dev_sub"'); // DEV_AUTH=1 in tests
    expect(handle).not.toBe('');
  });

  it('dev sign-in issues a code, the code becomes a token, and the token reaches the MCP tools', async () => {
    const clientId = await registerClient();
    const { verifier, challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const approved = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve', dev_sub: 'oauth-dev-sub-1' });
    expect(approved.status).toBe(302);
    const location = new URL(approved.headers.get('Location')!);
    expect(`${location.origin}${location.pathname}`).toBe(REDIRECT);
    expect(location.searchParams.get('state')).toBe('st-123');
    const code = location.searchParams.get('code')!;

    const token = await workerFetch(`${BASE()}/oauth/token`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'authorization_code', code, redirect_uri: REDIRECT, client_id: clientId, code_verifier: verifier, resource: `${BASE()}/mcp` }).toString(),
    });
    expect(token.status).toBe(200);
    const { access_token } = await token.json<{ access_token: string }>();

    const user = await env.DB.prepare('SELECT id FROM users WHERE apple_sub = ?').bind('oauth-dev-sub-1').first<{ id: string }>();
    const profileId = await insertEquipmentProfile(user!.id, { name: 'Gym', equipment: ['barbell'] });
    const client = await connectWithToken(access_token);
    const r = await callJson<{ equipment_profiles: { id: string }[] }>(client, 'list_equipment_profiles');
    expect(r.equipment_profiles.map((p) => p.id)).toEqual([profileId]);
    await client.close();
  });

  it('Deny redirects back with access_denied', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const denied = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'deny' });
    expect(denied.status).toBe(302);
    const location = new URL(denied.headers.get('Location')!);
    expect(location.searchParams.get('error')).toBe('access_denied');
    expect(location.searchParams.get('state')).toBe('st-123');
  });

  it('refuses a consent form posted without the browser binding cookie', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const forged = await submitConsent(consent.url, '', { handle: consent.handle, decision: 'approve', dev_sub: 'attacker' });
    expect(forged.status).toBe(400);
    expect(await forged.text()).toContain('Cannot connect to Eddy');
  });

  it('creates default settings for a user who first signs in on the web', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    const sub = `oauth-dev-${crypto.randomUUID()}`;
    await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve', dev_sub: sub });
    const row = await env.DB.prepare('SELECT s.id FROM user_settings s JOIN users u ON u.id = s.id WHERE u.apple_sub = ?').bind(sub).first();
    expect(row).not.toBeNull();
  });

  it('explains when Sign in with Apple is not configured', async () => {
    const clientId = await registerClient();
    const { challenge } = await pkce();
    const consent = await openConsent(clientId, challenge);
    expect(consent.html).toContain('Sign in with Apple is not configured yet');
    const res = await submitConsent(consent.url, cookieHeader(consent.res), { handle: consent.handle, decision: 'approve' });
    expect(res.status).toBe(503);
    expect(await res.text()).toContain('Sign in with Apple is not configured');
  });

  it('renders an error page for an unknown client', async () => {
    const { challenge } = await pkce();
    const { res, html } = await openConsent('no-such-client', challenge);
    expect(res.status).toBe(400);
    expect(html).toContain('Cannot connect to Eddy');
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
  });
});
