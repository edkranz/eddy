import type { ApiKeySummary, CreatedApiKey } from '../apikeys/service';
import { randomToken } from '../lib/crypto';
import { escapeHtml as e } from '../oauth/pages';

/**
 * Server-rendered pages of the web key manager (`GET /`). No third-party CSS or JavaScript: one inline <style>, and
 * one inline <script> (clipboard only) on the page that shows a new key. Both carry the response's CSP nonce.
 */

const STYLE = `:root{color-scheme: light dark;font:16px/1.5 -apple-system,BlinkMacSystemFont,system-ui,sans-serif}
body{max-width:46rem;margin:2.5rem auto;padding:0 1rem}h1{font-size:1.5rem;margin:0 0 .25rem}h2{font-size:1.1rem;margin-top:2rem}
header{display:flex;justify-content:space-between;align-items:baseline;gap:1rem;flex-wrap:wrap}
p.muted,td.muted{opacity:.7}button,.button{font:inherit;padding:.5rem .9rem;border-radius:.55rem;border:1px solid CanvasText;
background:CanvasText;color:Canvas;cursor:pointer;text-decoration:none;display:inline-block}
button.secondary{background:transparent;color:CanvasText}button.small{padding:.2rem .6rem;font-size:.9rem}
table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:.45rem .5rem;border-bottom:1px solid color-mix(in srgb,CanvasText 18%,transparent)}
th{font-size:.85rem;font-weight:600;opacity:.7}code{font:.92em ui-monospace,SFMono-Regular,Menlo,monospace;word-break:break-all}
input[type=text]{font:inherit;padding:.45rem .6rem;border-radius:.5rem;border:1px solid color-mix(in srgb,CanvasText 35%,transparent);min-width:14rem;background:Canvas;color:CanvasText}
form.inline{display:inline}.new{border:1px solid CanvasText;border-radius:.7rem;padding:.8rem 1rem;margin:1.5rem 0}
.new pre{white-space:pre-wrap;margin:.4rem 0}.error{border:1px solid #c33;border-radius:.6rem;padding:.6rem .8rem}`;

/** Copies the text of the element named by `data-copy`. */
const COPY_SCRIPT = `document.querySelectorAll('[data-copy]').forEach(function(b){b.addEventListener('click',function(){
navigator.clipboard.writeText(document.getElementById(b.dataset.copy).textContent).then(function(){b.textContent='Copied'});});});`;

export function layout(nonce: string, title: string, body: string, script = false, extraStyle = ''): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark"><title>${e(title)}</title><style nonce="${nonce}">${STYLE}${extraStyle}</style></head>
<body>${body}${script ? `<script nonce="${nonce}">${COPY_SCRIPT}</script>` : ''}</body></html>`;
}

export function signedOutPage(nonce: string): string {
  return layout(nonce, 'Eddy API keys', `<h1>Eddy API keys</h1>
<p>Create and revoke the API keys that let your AI agent and your own scripts use your Eddy training data. <a href="/docs/mcp">How to connect an agent</a>.</p>
<p><a class="button" href="/web/login">Sign in with Apple</a></p>
<p class="muted">Use the Apple ID you signed in with on the iPhone.</p>`);
}

const day = (iso: string | null) => (iso ? `<time datetime="${e(iso)}">${e(iso.slice(0, 10))}</time>` : 'Never');
const csrfField = (csrf: string) => `<input type="hidden" name="csrf" value="${e(csrf)}">`;

export interface KeysPageInput {
  keys: ApiKeySummary[];
  csrf: string;
  mcpUrl: string;
  created?: CreatedApiKey;
  error?: string;
}

export function keysPage(nonce: string, o: KeysPageInput): string {
  const live = o.keys.filter((k) => !k.revoked_at);
  const rows = live
    .map((k) => `<tr><td>${e(k.name)}</td><td><code>${e(k.prefix)}…</code></td><td>${day(k.created_at)}</td><td>${day(k.last_used_at)}</td>
<td><form class="inline" method="post" action="/web/keys/${encodeURIComponent(k.id)}/revoke">${csrfField(o.csrf)}<button class="secondary small">Revoke</button></form></td></tr>`)
    .join('\n');
  const table = live.length
    ? `<table><thead><tr><th>Name</th><th>Key</th><th>Created</th><th>Last used</th><th></th></tr></thead><tbody>${rows}</tbody></table>`
    : '<p class="muted">No API keys yet.</p>';
  const created = o.created
    ? `<section class="new"><strong>New key “${e(o.created.name)}”.</strong> Copy it now: Eddy shows it only once.
<pre><code id="new-key">${e(o.created.key)}</code></pre><button type="button" data-copy="new-key">Copy</button>
<p>Add it to Claude Code:</p><pre><code id="new-cmd">claude mcp add --transport http eddy ${e(o.mcpUrl)} --header "Authorization: Bearer ${e(o.created.key)}"</code></pre>
<button type="button" class="secondary" data-copy="new-cmd">Copy command</button>
<p class="muted">Using another agent? See <a href="/docs/mcp">how to connect an agent</a>.</p></section>`
    : '';
  const error = o.error ? `<p class="error" role="alert">${e(o.error)}</p>` : '';
  return layout(nonce, 'Eddy API keys', `<header><h1>Eddy API keys</h1>
<form class="inline" method="post" action="/web/logout">${csrfField(o.csrf)}<button class="secondary small">Sign out</button></form></header>
<p class="muted">Anything that uses a revoked key stops working immediately.</p>${created}${error}
${table}
<h2>Create a key</h2>
<form method="post" action="/web/keys">${csrfField(o.csrf)}<input type="text" name="name" required maxlength="60" placeholder="My agent" aria-label="Key name"> <button>Create key</button></form>`, Boolean(o.created));
}

export function webMessagePage(nonce: string, title: string, message: string): string {
  return layout(nonce, title, `<h1>${e(title)}</h1><p>${e(message)}</p><p><a href="/">Back to Eddy API keys</a></p>`);
}

/** An HTML response with a per-response CSP nonce, no framing and no caching. */
export function webHtml(render: (nonce: string) => string, status = 200, headers: Headers = new Headers()): Response {
  const nonce = randomToken(16);
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.set(
    'Content-Security-Policy',
    `default-src 'self'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; img-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'`,
  );
  headers.set('X-Frame-Options', 'DENY');
  headers.set('X-Content-Type-Options', 'nosniff');
  headers.set('Referrer-Policy', 'no-referrer');
  headers.set('Cache-Control', 'no-store');
  return new Response(render(nonce), { status, headers });
}
