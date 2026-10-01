import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { connectWithToken } from './mcp-harness';
import { apiFetch, BASE, workerFetch } from './m4-fixtures';

const initialize = JSON.stringify({
  jsonrpc: '2.0', id: 1, method: 'initialize',
  params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '1' } },
});

function postMcp(authorization?: string): Promise<Response> {
  const headers: Record<string, string> = { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' };
  if (authorization) headers.Authorization = authorization;
  return workerFetch(`${BASE()}/mcp`, { method: 'POST', headers, body: initialize });
}

async function newKey(accessToken: string): Promise<{ id: string; key: string }> {
  const res = await apiFetch('/v1/api-keys', accessToken, { method: 'POST', body: JSON.stringify({ name: 'test' }) });
  return res.json<{ id: string; key: string }>();
}

describe('worker entry', () => {
  it('still serves /v1 through the default handler', async () => {
    const { accessToken } = await createTestUser(env);
    expect((await apiFetch('/v1/api-keys', accessToken)).status).toBe(200);
  });

  it('publishes OAuth metadata', async () => {
    const pr = await workerFetch(`${BASE()}/.well-known/oauth-protected-resource/mcp`);
    expect(pr.status).toBe(200);
    expect((await pr.json<{ resource: string }>()).resource).toBe(`${BASE()}/mcp`);

    const as = await workerFetch(`${BASE()}/.well-known/oauth-authorization-server`);
    const meta = await as.json<{ authorization_endpoint: string; token_endpoint: string; registration_endpoint: string }>();
    expect(meta.authorization_endpoint).toBe(`${BASE()}/oauth/authorize`);
    expect(meta.token_endpoint).toBe(`${BASE()}/oauth/token`);
    expect(meta.registration_endpoint).toBe(`${BASE()}/oauth/register`);
  });

  it('challenges unauthenticated MCP requests', async () => {
    const res = await postMcp();
    expect(res.status).toBe(401);
    expect(res.headers.get('WWW-Authenticate')).toContain('resource_metadata=');
  });

  it('accepts an eddy_ API key as a bearer token', async () => {
    const { accessToken } = await createTestUser(env);
    const { key } = await newKey(accessToken);
    const client = await connectWithToken(key);
    expect(client.getServerVersion()?.name).toBe('eddy');
    await client.close();
  });

  it('rejects revoked keys, random strings and provider-format tokens', async () => {
    const { accessToken } = await createTestUser(env);
    const { id, key } = await newKey(accessToken);
    await apiFetch(`/v1/api-keys/${id}`, accessToken, { method: 'DELETE' });
    for (const token of [key, 'not-a-key', 'user:grant:secret']) {
      const res = await postMcp(`Bearer ${token}`);
      expect(res.status, token).toBe(401);
      expect(res.headers.get('WWW-Authenticate')).toContain('invalid_token');
    }
  });

  it('does not accept a session access token on /mcp', async () => {
    const { accessToken } = await createTestUser(env);
    expect((await postMcp(`Bearer ${accessToken}`)).status).toBe(401);
  });
});
