import { describe, expect, it } from 'vitest';
import { mcpResource } from '../src/oauth/provider';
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
  });
});
