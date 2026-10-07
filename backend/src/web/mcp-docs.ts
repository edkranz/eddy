import { escapeHtml as e } from '../oauth/pages';
import { layout } from './pages';

/**
 * `GET /docs/mcp`: the public, client-agnostic page on connecting an AI agent to Eddy's MCP server. Each client's
 * snippet was checked against that client's own docs (October 2026); keep them short and re-check when one changes.
 * docs/claude-setup.md stays the owner's doc (deploy, Apple web setup, scheduled routines) and links here.
 */

const DOCS_STYLE = `h3{font-size:1rem;margin:1.6rem 0 .3rem}nav ul{padding-left:1.1rem;columns:2;column-gap:2rem}
.snippet{display:flex;gap:.5rem;align-items:flex-start;margin:.5rem 0 .8rem}.snippet pre{flex:1;min-width:0;margin:0;
padding:.7rem .8rem;border-radius:.55rem;background:color-mix(in srgb,CanvasText 6%,transparent)}
.snippet pre code{white-space:pre-wrap;word-break:normal;overflow-wrap:anywhere}.snippet button{flex:none;margin-top:.35rem}ol,ul{padding-left:1.3rem}li{margin:.2rem 0}
li code,p code{word-break:normal;white-space:nowrap}@media (max-width:30rem){nav ul{columns:1}}`;

/** A code block with a Copy button. Ids are unique per page. */
function snippet(id: string, text: string): string {
  return `<div class="snippet"><pre><code id="${id}">${e(text)}</code></pre><button type="button" class="secondary small" data-copy="${id}">Copy</button></div>`;
}

const KEY = 'eddy_…';

export function mcpDocsPage(nonce: string, mcpUrl: string): string {
  const json = (v: unknown) => JSON.stringify(v, null, 2);
  const body = `<h1>Connect an agent to Eddy</h1>
<p>Eddy has an MCP server. Any AI agent that speaks MCP (Claude, ChatGPT, Cursor, Copilot, Codex, Gemini and others) can use it to read your training state, history and preferences, and to write planned workouts. Plans appear on the Eddy app's <strong>Today</strong> tab.</p>
<p>Server URL (Streamable HTTP):</p>
${snippet('url', mcpUrl)}

<h2>Sign in</h2>
<p>Pick one of two ways:</p>
<ul>
<li><strong>OAuth</strong>, for apps with connector support (claude.ai, ChatGPT and most desktop clients). Add only the URL and leave any OAuth client ID and secret empty: Eddy supports dynamic client registration and client ID metadata documents. The app opens a browser, and you sign in with Apple, with the Apple ID you use in the Eddy app.</li>
<li><strong>An API key</strong>, for anything that lets you set HTTP headers. Send it exactly like this:
${snippet('header', `Authorization: Bearer ${KEY}`)}</li>
</ul>

<h2>Get an API key</h2>
<ul>
<li>In the Eddy app: <strong>Settings › Agent › API keys</strong>, then <strong>+</strong>.</li>
<li>On the web: <a href="/">Eddy API keys</a>. Sign in with Apple and click <strong>Create key</strong>.</li>
</ul>
<p class="muted">Eddy shows a new key only once. Revoke a key in either place; anything that uses it stops working immediately. The snippets below read the key from an <code>EDDY_API_KEY</code> environment variable where the client allows it.</p>

<nav aria-label="Clients"><h2>Set up your client</h2><ul>
<li><a href="#claude-ai">claude.ai and Claude Desktop</a></li><li><a href="#claude-code">Claude Code</a></li>
<li><a href="#chatgpt">ChatGPT</a></li><li><a href="#cursor">Cursor</a></li><li><a href="#vscode">VS Code</a></li>
<li><a href="#codex">OpenAI Codex CLI</a></li><li><a href="#gemini">Gemini CLI</a></li>
<li><a href="#generic">Other clients</a></li><li><a href="#mcp-remote">Clients without HTTP support</a></li></ul></nav>

<h3 id="claude-ai">claude.ai and Claude Desktop</h3>
<ol>
<li>Open <strong>Customize › Connectors</strong>, click <strong>+</strong>, then <strong>Add custom connector</strong>. On Team and Enterprise plans an owner adds it under <strong>Organization settings › Connectors</strong>.</li>
<li>Name it <code>Eddy</code>, paste the server URL and keep the default OAuth settings.</li>
<li>Click <strong>Connect</strong> and sign in with Apple.</li>
</ol>

<h3 id="claude-code">Claude Code</h3>
<p>With an API key (add <code>--scope user</code> to use Eddy in every project):</p>
${snippet('claude-code', `claude mcp add --transport http eddy ${mcpUrl} --header "Authorization: Bearer ${KEY}"`)}
<p>Or with OAuth: run the same command without <code>--header</code>, then run <code>/mcp</code> in Claude Code and pick <strong>eddy</strong> to sign in.</p>

<h3 id="chatgpt">ChatGPT</h3>
<ol>
<li>Open <strong>chatgpt.com/plugins</strong>, click <strong>+</strong>, then <strong>Add custom MCP server</strong>.</li>
<li>Name it <code>Eddy</code>, paste the server URL and choose <strong>OAuth</strong>.</li>
<li>Create it and sign in with Apple.</li>
</ol>
<p class="muted">ChatGPT does not take API keys for custom servers; use OAuth.</p>

<h3 id="cursor">Cursor</h3>
<p>In <code>~/.cursor/mcp.json</code> (or <code>.cursor/mcp.json</code> in a project):</p>
${snippet('cursor', json({ mcpServers: { eddy: { url: mcpUrl, headers: { Authorization: 'Bearer ${env:EDDY_API_KEY}' } } } }))}
<p>For OAuth, leave out <code>headers</code>; Cursor asks you to sign in.</p>

<h3 id="vscode">VS Code (GitHub Copilot)</h3>
<p>In <code>.vscode/mcp.json</code>, or the file that <strong>MCP: Open User Configuration</strong> opens. VS Code asks for the key once and stores it securely:</p>
${snippet('vscode', json({
    inputs: [{ type: 'promptString', id: 'eddy-key', description: 'Eddy API key', password: true }],
    servers: { eddy: { type: 'http', url: mcpUrl, headers: { Authorization: 'Bearer ${input:eddy-key}' } } },
  }))}
<p>For OAuth, keep only <code>"type"</code> and <code>"url"</code>.</p>

<h3 id="codex">OpenAI Codex CLI</h3>
<p>In <code>~/.codex/config.toml</code> (it sends <code>Authorization: Bearer $EDDY_API_KEY</code>):</p>
${snippet('codex', `[mcp_servers.eddy]\nurl = "${mcpUrl}"\nbearer_token_env_var = "EDDY_API_KEY"`)}
<p>Or with OAuth:</p>
${snippet('codex-oauth', `codex mcp add eddy --url ${mcpUrl}\ncodex mcp login eddy`)}

<h3 id="gemini">Gemini CLI</h3>
<p>In <code>~/.gemini/settings.json</code>. Use <code>httpUrl</code>, not <code>url</code> (which means SSE):</p>
${snippet('gemini', json({ mcpServers: { eddy: { httpUrl: mcpUrl, headers: { Authorization: 'Bearer $EDDY_API_KEY' } } } }))}
<p>For OAuth, leave out <code>headers</code>, then run <code>/mcp auth eddy</code> in Gemini CLI.</p>

<h3 id="generic">Other clients</h3>
<p>Most clients accept this shape. Some call the URL key <code>serverUrl</code> or the top-level key <code>servers</code>:</p>
${snippet('generic', json({ mcpServers: { eddy: { type: 'http', url: mcpUrl, headers: { Authorization: `Bearer ${KEY}` } } } }))}

<h3 id="mcp-remote">Clients without HTTP support</h3>
<p>For a client that runs only local (stdio) servers, bridge with <a href="https://github.com/geelen/mcp-remote">mcp-remote</a>. Keep no space after <code>Authorization:</code>; some clients split arguments at spaces.</p>
${snippet('mcp-remote', json({
    mcpServers: {
      eddy: {
        command: 'npx',
        args: ['mcp-remote', mcpUrl, '--header', 'Authorization:${AUTH_HEADER}'],
        env: { AUTH_HEADER: `Bearer ${KEY}` },
      },
    },
  }))}
<p>For OAuth, leave out <code>--header</code> and <code>env</code>; mcp-remote opens a browser to sign in.</p>

<h2>First things to ask</h2>
<ul>
<li>“Use Eddy to plan today's workout.”</li>
<li>“How recovered am I, and which muscles are behind on weekly sets?”</li>
</ul>
<p>For the full planning run, use the <strong>morning_plan</strong> prompt (optionally with a date). In Claude Code it is <code>/mcp__eddy__morning_plan</code>; in other apps, pick it from Eddy's prompt list. It reads your training state, planned week, equipment and recent history, then writes a planned workout with a short rationale, and fixes any recovery or volume warnings Eddy returns. Agents that can't use prompts (and scheduled jobs) can call the <code>get_planning_instructions</code> tool and follow its steps.</p>
<p>The plan appears on Today. Pull down to refresh if it isn't there yet.</p>

<h2>Troubleshooting</h2>
<ul>
<li><strong>401 Unauthorized:</strong> the key was revoked or mistyped (it must start with <code>eddy_</code>), or the OAuth sign-in expired. Create a new key or reconnect.</li>
<li><strong>No Eddy account for this Apple ID:</strong> sign in on the iPhone first, then connect.</li>
</ul>`;
  return layout(nonce, 'Connect an agent to Eddy', body, true, DOCS_STYLE);
}
