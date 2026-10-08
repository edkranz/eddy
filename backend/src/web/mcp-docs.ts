import {
  AGENT_SETUP, fillTemplate, RECOMMENDED_LABEL, type AgentSetupContent, type Block, type MethodId, type SetupMethod,
} from '../agent-setup/content';
import { escapeHtml as e } from '../oauth/pages';
import { layout } from './pages';

/**
 * `GET /docs/mcp`: the public, client-agnostic page on connecting an AI agent to Eddy's MCP server, rendered from
 * the content in agent-setup/content.ts (the app's "Connect an agent" screen reads the same content from
 * `GET /v1/agent-setup`). docs/claude-setup.md stays the owner's doc (deploy, Apple web setup, scheduled routines) and
 * links here.
 */

/** The recommended method's star: the palette's warm gold (`recovery.mid`; Book, and Dark under a dark scheme). */
const STAR_GOLD = '#8F650D';
const STAR_GOLD_DARK = '#D6A548';

const DOCS_STYLE = `h3{font-size:1rem;margin:1.6rem 0 .3rem}nav ul{padding-left:1.1rem;columns:2;column-gap:2rem}
.snippet{display:flex;gap:.5rem;align-items:flex-start;margin:.5rem 0 .8rem}.snippet pre{flex:1;min-width:0;margin:0;
padding:.7rem .8rem;border-radius:.55rem;background:color-mix(in srgb,CanvasText 6%,transparent)}
.snippet pre code{white-space:pre-wrap;word-break:normal;overflow-wrap:anywhere}.snippet button{flex:none;margin-top:.35rem}ol,ul{padding-left:1.3rem}li{margin:.2rem 0}
li code,p code{word-break:normal;white-space:nowrap}@media (max-width:30rem){nav ul{columns:1}}
.star{color:${STAR_GOLD};font-weight:600;white-space:nowrap}p.method{margin:.9rem 0 .2rem}
@media (prefers-color-scheme:dark){.star{color:${STAR_GOLD_DARK}}}`;

/** Inline Markdown subset of the content (`code`, **bold**, [text](url)) to escaped HTML. */
export function inlineHtml(text: string): string {
  const token = /`([^`]+)`|\*\*([^*]+)\*\*|\[([^\]]+)\]\(([^)\s]+)\)/g;
  let html = '';
  let last = 0;
  for (const m of text.matchAll(token)) {
    html += e(text.slice(last, m.index));
    if (m[1] !== undefined) html += `<code>${e(m[1])}</code>`;
    else if (m[2] !== undefined) html += `<strong>${e(m[2])}</strong>`;
    else html += `<a href="${e(m[4]!)}">${e(m[3]!)}</a>`;
    last = m.index + m[0].length;
  }
  return html + e(text.slice(last));
}

/** A code block with a Copy button. Ids are unique per page. */
function snippet(id: string, text: string): string {
  return `<div class="snippet"><pre><code id="${id}">${e(text)}</code></pre><button type="button" class="secondary small" data-copy="${id}">Copy</button></div>`;
}

const star = `<span class="star">${e(RECOMMENDED_LABEL)}</span>`;

function blocks(list: Block[], mcpUrl: string): string {
  return list.map((b) => {
    switch (b.type) {
      case 'text': return `<p>${inlineHtml(b.text)}</p>`;
      case 'note': return `<p class="muted">${inlineHtml(b.text)}</p>`;
      case 'steps': return `<ol>\n${b.items.map((i) => `<li>${inlineHtml(i)}</li>`).join('\n')}\n</ol>`;
      case 'snippet': return snippet(b.id, fillTemplate(b.template, mcpUrl));
    }
  }).join('\n');
}

function methodHeading(method: SetupMethod): string {
  return `<strong>${e(method.title)}</strong>${method.recommended ? ` ${star}` : ''}`;
}

export function mcpDocsPage(nonce: string, mcpUrl: string, content: AgentSetupContent = AGENT_SETUP): string {
  const methods = new Map<MethodId, SetupMethod>(content.methods.map((m) => [m.id, m]));
  const signIn = content.methods
    .map((m) => `<li>${methodHeading(m)}. ${inlineHtml(m.summary)}\n${blocks(m.blocks, mcpUrl)}</li>`)
    .join('\n');
  const nav = content.clients.map((c) => `<li><a href="#${e(c.id)}">${e(c.name)}</a></li>`).join('');
  const clients = content.clients.map((c) => `<h3 id="${e(c.id)}">${e(c.name)}</h3>
${c.setup.map((s) => `<p class="method">${methodHeading(methods.get(s.method)!)}</p>\n${blocks(s.blocks, mcpUrl)}`).join('\n')}`).join('\n\n');
  const body = `<h1>Connect an agent to Eddy</h1>
<p>${inlineHtml(content.intro)}</p>
<p>Server URL (Streamable HTTP):</p>
${snippet('url', mcpUrl)}

<h2>Sign in</h2>
<ul>
${signIn}
</ul>

<h2>Get an API key</h2>
<ul>
${content.get_key.map((i) => `<li>${inlineHtml(i)}</li>`).join('\n')}
</ul>
<p class="muted">${inlineHtml(content.get_key_note)}</p>

<nav aria-label="Clients"><h2>Set up your client</h2><ul>${nav}</ul></nav>

${clients}

<h2>First things to ask</h2>
<ul>
${content.first_prompts.map((p) => `<li>“${inlineHtml(p)}”</li>`).join('\n')}
</ul>
<p>${inlineHtml(content.prompt_tip)}</p>
<p>${inlineHtml(content.after_plan)}</p>

<h2>Troubleshooting</h2>
<ul>
${content.troubleshooting.map((t) => `<li>${inlineHtml(t)}</li>`).join('\n')}
</ul>`;
  return layout(nonce, 'Connect an agent to Eddy', body, true, DOCS_STYLE);
}
