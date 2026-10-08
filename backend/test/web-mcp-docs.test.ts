import { describe, expect, it } from 'vitest';
import { AGENT_SETUP, fillTemplate } from '../src/agent-setup/content';
import { escapeHtml } from '../src/oauth/pages';
import { mcpResource } from '../src/oauth/provider';
import { inlineHtml } from '../src/web/mcp-docs';
import { BASE } from './m4-fixtures';
import { cspNonce, webGet } from './web-harness';

describe('GET /docs/mcp', () => {
  it('is a public HTML page with the same strict headers as the key manager, cached briefly', async () => {
    const res = await webGet('/docs/mcp');
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('text/html');
    const csp = res.headers.get('Content-Security-Policy')!;
    expect(csp).toContain("default-src 'self'");
    expect(csp).toContain("frame-ancestors 'none'");
    const nonce = cspNonce(res);
    expect(nonce).toBeTruthy();
    const html = await res.text();
    expect(html).toContain(`<style nonce="${nonce}">`);
    expect(html).toContain(`<script nonce="${nonce}">`);
    expect(html).not.toMatch(/<script[^>]+src=/);
    expect(html).not.toMatch(/<link[^>]+stylesheet/);
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
    expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(res.headers.get('Cache-Control')).toBe('public, max-age=300');
  });

  it('needs no session, cookie or token, and sets no cookie', async () => {
    const res = await webGet('/docs/mcp');
    expect(res.status).toBe(200);
    expect(res.headers.get('Set-Cookie')).toBeNull();
  });

  it('gives the server URL from PUBLIC_BASE_URL, both sign-in methods and every client', async () => {
    const html = await (await webGet('/docs/mcp')).text();
    const mcpUrl = mcpResource(BASE());
    expect(mcpUrl).toBe('https://api.eddy.au/mcp');
    expect(html).toContain(mcpUrl);
    expect(html).toContain('Authorization: Bearer eddy_');
    expect(html).toContain('dynamic client registration');
    for (const client of ['Claude Code', 'claude.ai', 'ChatGPT', 'Cursor', 'VS Code', 'Codex', 'Gemini CLI', 'mcp-remote']) {
      expect(html).toContain(client);
    }
    expect(html).toContain('claude mcp add --transport http eddy');
    expect(html).toContain('morning_plan');
    expect(html).toContain('href="/"');
    expect(html).not.toContain('{{');
  });

  it('marks OAuth as recommended with a gold star, ahead of the API key, in Sign in and for every client', async () => {
    const html = await (await webGet('/docs/mcp')).text();
    expect(html).toContain('<span class="star">★ Recommended</span>');
    expect(html).toContain('.star{color:#8F650D');
    expect(html).toMatch(/prefers-color-scheme:dark\)\{\.star\{color:#D6A548\}/);
    const signIn = html.slice(html.indexOf('<h2>Sign in</h2>'), html.indexOf('<h2>Get an API key</h2>'));
    expect(signIn.indexOf('★ Recommended')).toBeGreaterThan(-1);
    expect(signIn.indexOf('★ Recommended')).toBeLessThan(signIn.indexOf('Or use an API key'));
    expect(signIn).toContain('sign in with Apple');
    for (const client of AGENT_SETUP.clients) {
      const start = html.indexOf(`<h3 id="${client.id}">`);
      expect(start).toBeGreaterThan(-1);
      const end = html.indexOf('<h', start + 4);
      const section = html.slice(start, end);
      const star = section.indexOf('★ Recommended');
      expect(star, client.id).toBeGreaterThan(-1);
      const key = section.indexOf('Or use an API key');
      if (key >= 0) expect(star).toBeLessThan(key);
    }
  });

  it('renders every block of the shared content, snippets filled with the server URL and an example key', async () => {
    const html = await (await webGet('/docs/mcp')).text();
    const mcpUrl = mcpResource(BASE());
    expect(html).toContain(inlineHtml(AGENT_SETUP.intro));
    const blocks = [...AGENT_SETUP.methods.flatMap((m) => m.blocks), ...AGENT_SETUP.clients.flatMap((c) => c.setup.flatMap((s) => s.blocks))];
    for (const b of blocks) {
      if (b.type === 'snippet') {
        expect(html).toContain(`<code id="${b.id}">${escapeHtml(fillTemplate(b.template, mcpUrl, 'eddy_…'))}</code>`);
      } else if (b.type === 'steps') {
        for (const item of b.items) expect(html).toContain(`<li>${inlineHtml(item)}</li>`);
      } else {
        expect(html).toContain(inlineHtml(b.text));
      }
    }
    for (const p of AGENT_SETUP.first_prompts) expect(html).toContain(inlineHtml(p));
    for (const t of AGENT_SETUP.troubleshooting) expect(html).toContain(inlineHtml(t));
  });
});

describe('inlineHtml', () => {
  it('turns the content\'s inline Markdown into escaped HTML', () => {
    expect(inlineHtml('Run `a <b>` then **eddy** at [docs](https://x.test/?a=1&b=2) & go'))
      .toBe('Run <code>a &#60;b&#62;</code> then <strong>eddy</strong> at <a href="https://x.test/?a=1&#38;b=2">docs</a> &#38; go');
  });
});
