import { describe, expect, it } from 'vitest';
import {
  AGENT_SETUP, AGENT_SETUP_VERSION, agentSetupResponse, API_KEY, fillTemplate, MCP_URL, type AgentSetupResponse, type Block,
} from '../src/agent-setup/content';
import fixture from '../../ios/EddyTests/Fixtures/agent-setup.json';
import { BASE, workerFetch } from './m4-fixtures';
import { webGet } from './web-harness';

const allBlocks = (c: AgentSetupResponse): Block[] =>
  [...c.methods.flatMap((m) => m.blocks), ...c.clients.flatMap((cl) => cl.setup.flatMap((s) => s.blocks))];
const snippets = (c: AgentSetupResponse) => allBlocks(c).filter((b): b is Extract<Block, { type: 'snippet' }> => b.type === 'snippet');

async function getSetup(): Promise<Response> {
  return workerFetch(`${BASE()}/v1/agent-setup`);
}

describe('GET /v1/agent-setup', () => {
  it('is public JSON, versioned, with the server and guide URLs from PUBLIC_BASE_URL, cached briefly', async () => {
    const res = await getSetup();
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('application/json');
    expect(res.headers.get('Cache-Control')).toBe('public, max-age=300');
    expect(res.headers.get('Set-Cookie')).toBeNull();
    const body = await res.json<AgentSetupResponse>();
    expect(body.v).toBe(AGENT_SETUP_VERSION);
    expect(body.mcp_url).toBe('https://api.eddy.au/mcp');
    expect(body.guide_url).toBe('https://api.eddy.au/docs/mcp');
    expect(body.api_key_example).toBe('eddy_…');
  });

  it('serves the same content the web page renders', async () => {
    const body = await (await getSetup()).json<AgentSetupResponse>();
    const { v, mcp_url, guide_url, api_key_example, recommended_label, ...content } = body;
    expect(content).toEqual(AGENT_SETUP);
    expect({ v, api_key_example, recommended_label }).toEqual({ v: 1, api_key_example: 'eddy_…', recommended_label: '★ Recommended' });

    const html = await (await webGet('/docs/mcp')).text();
    for (const s of snippets(body)) expect(html).toContain(`id="${s.id}"`);
    for (const c of body.clients) expect(html).toContain(`<h3 id="${c.id}">`);
    expect(html).toContain(mcp_url);
    expect(new URL(guide_url).pathname).toBe('/docs/mcp');
  });

  it('recommends OAuth: listed first, starred, and first for every client that supports it', async () => {
    const body = await (await getSetup()).json<AgentSetupResponse>();
    expect(body.recommended_label).toBe('★ Recommended');
    expect(body.methods.map((m) => m.id)).toEqual(['oauth', 'api_key']);
    expect(body.methods.map((m) => m.recommended)).toEqual([true, false]);
    expect(body.methods[0]!.summary).toContain('sign in with Apple');
    expect(body.methods[1]!.summary).toContain('can\'t sign in');
    for (const c of body.clients) {
      expect(c.setup[0]!.method, c.id).toBe('oauth');
      expect(c.setup.map((s) => s.method), c.id).toEqual(c.setup.length === 2 ? ['oauth', 'api_key'] : ['oauth']);
    }
    // claude.ai and ChatGPT take no API keys for custom servers.
    for (const id of ['claude-ai', 'chatgpt']) {
      expect(body.clients.find((c) => c.id === id)!.setup.map((s) => s.method)).toEqual(['oauth']);
    }
  });

  it('keeps snippet templates unfilled, with unique ids, and the key placeholder only in API key snippets', async () => {
    const body = await (await getSetup()).json<AgentSetupResponse>();
    const all = snippets(body);
    expect(new Set(all.map((s) => s.id)).size).toBe(all.length);
    for (const c of body.clients) {
      for (const s of c.setup) {
        for (const b of s.blocks) {
          if (b.type !== 'snippet') continue;
          expect(b.template, b.id).toContain(MCP_URL);
          if (s.method === 'oauth') expect(b.template, b.id).not.toContain(API_KEY);
          expect(b.template, b.id).not.toContain('api.eddy.au');
        }
      }
    }
    const claudeCode = body.clients.find((c) => c.id === 'claude-code')!;
    const keyed = claudeCode.setup[1]!.blocks.find((b) => b.type === 'snippet')!;
    expect(keyed.type === 'snippet' && fillTemplate(keyed.template, body.mcp_url, 'eddy_abc'))
      .toBe('claude mcp add --transport http eddy https://api.eddy.au/mcp --header "Authorization: Bearer eddy_abc"');
  });

  it('matches the iOS fixture (regenerate with `pnpm agent-setup:export`)', () => {
    expect(fixture).toEqual(agentSetupResponse('https://api.eddy.au/mcp', 'https://api.eddy.au/docs/mcp'));
  });
});
