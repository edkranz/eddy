/**
 * How to connect an AI agent to Eddy's MCP server: the one source for the public page (`GET /docs/mcp`) and the app's
 * "Connect an agent" screen (`GET /v1/agent-setup`). Each client's snippet was checked against that client's own docs
 * (October 2026); keep them short and re-check when one changes.
 *
 * Text is plain with a small inline Markdown subset: `**bold**`, `` `code` `` and `[text](url)`. Snippets are templates:
 * `{{MCP_URL}}` becomes the server URL and `{{API_KEY}}` a key (the app fills in one it just created; the page shows
 * `eddy_…`). Sign-in methods are listed recommended first, and each client lists its methods in the same order.
 */

export const AGENT_SETUP_VERSION = 1;

export const MCP_URL = '{{MCP_URL}}';
export const API_KEY = '{{API_KEY}}';
/** What a snippet shows where no real key is known. */
export const API_KEY_EXAMPLE = 'eddy_…';
export const RECOMMENDED_LABEL = '★ Recommended';

export type MethodId = 'oauth' | 'api_key';

export type Block =
  | { type: 'text'; text: string }
  | { type: 'steps'; items: string[] }
  /** A copyable template; `id` is unique across the whole content. */
  | { type: 'snippet'; id: string; template: string }
  /** Secondary text (shown muted). */
  | { type: 'note'; text: string };

export interface SetupMethod {
  id: MethodId;
  title: string;
  recommended: boolean;
  /** One or two lines: the whole method in short. */
  summary: string;
  blocks: Block[];
}

export interface ClientSetup {
  method: MethodId;
  blocks: Block[];
}

export interface SetupClient {
  /** Stable, and the page's anchor. */
  id: string;
  name: string;
  /** OAuth first where the client supports it; claude.ai and ChatGPT have only OAuth. */
  setup: ClientSetup[];
}

export interface AgentSetupContent {
  /** One line: the app screen's lead (the page has room for `intro`). */
  tagline: string;
  intro: string;
  methods: SetupMethod[];
  /** Where to get a key (the page's list; the app creates one in place). */
  get_key: string[];
  get_key_note: string;
  clients: SetupClient[];
  first_prompts: string[];
  prompt_tip: string;
  after_plan: string;
  troubleshooting: string[];
}

export interface AgentSetupResponse extends AgentSetupContent {
  v: typeof AGENT_SETUP_VERSION;
  mcp_url: string;
  guide_url: string;
  api_key_example: string;
  recommended_label: string;
}

const json = (v: unknown) => JSON.stringify(v, null, 2);
const text = (t: string): Block => ({ type: 'text', text: t });
const note = (t: string): Block => ({ type: 'note', text: t });
const steps = (...items: string[]): Block => ({ type: 'steps', items });
const snippet = (id: string, template: string): Block => ({ type: 'snippet', id, template });
const oauth = (...blocks: Block[]): ClientSetup => ({ method: 'oauth', blocks });
const apiKey = (...blocks: Block[]): ClientSetup => ({ method: 'api_key', blocks });

const SCOPE_USER = 'Add `--scope user` to use Eddy in every project.';
const CURSOR_FILE = 'In `~/.cursor/mcp.json` (or `.cursor/mcp.json` in a project):';
const GEMINI_FILE = 'In `~/.gemini/settings.json`. Use `httpUrl`, not `url` (which means SSE):';
const MCP_REMOTE = 'For a client that runs only local (stdio) servers, bridge with [mcp-remote](https://github.com/geelen/mcp-remote).';

export const AGENT_SETUP: AgentSetupContent = {
  tagline: 'Connect an AI agent so it can read your training and write plans to **Today**.',
  intro: 'Eddy has an MCP server. Any AI agent that speaks MCP (Claude, ChatGPT, Cursor, Copilot, Codex, Gemini and others) can use it to read your training state, history and preferences, and to write planned workouts. Plans appear on the Eddy app\'s **Today** tab.',
  methods: [
    {
      id: 'oauth',
      title: 'Sign in',
      recommended: true,
      summary: 'Adding Eddy is simple: paste the server URL into your agent\'s connector or MCP settings, then sign in with Apple, with the Apple ID you use in the Eddy app.',
      blocks: [
        text('Works in claude.ai, ChatGPT and most desktop clients. Add only the URL and leave any OAuth client ID and secret empty: Eddy supports dynamic client registration and client ID metadata documents.'),
      ],
    },
    {
      id: 'api_key',
      title: 'Or use an API key',
      recommended: false,
      summary: 'For agents that can\'t sign in: anything that lets you set HTTP headers. Send the key exactly like this:',
      blocks: [snippet('header', `Authorization: Bearer ${API_KEY}`)],
    },
  ],
  get_key: [
    'In the Eddy app: **Settings › Agent › API keys**, then **+**.',
    'On the web: [Eddy API keys](/). Sign in with Apple and click **Create key**.',
  ],
  get_key_note: 'Eddy shows a new key only once. Revoke a key in either place; anything that uses it stops working immediately. Some snippets read the key from an `EDDY_API_KEY` environment variable where the client allows it.',
  clients: [
    {
      id: 'claude-ai',
      name: 'claude.ai and Claude Desktop',
      setup: [
        oauth(steps(
          'Open **Customize › Connectors**, click **+**, then **Add custom connector**. On Team and Enterprise plans an owner adds it under **Organization settings › Connectors**.',
          'Name it `Eddy`, paste the server URL and keep the default OAuth settings.',
          'Click **Connect** and sign in with Apple.',
        )),
      ],
    },
    {
      id: 'claude-code',
      name: 'Claude Code',
      setup: [
        oauth(
          snippet('claude-code-oauth', `claude mcp add --transport http eddy ${MCP_URL}`),
          text(`Then run \`/mcp\` in Claude Code and pick **eddy** to sign in. ${SCOPE_USER}`),
        ),
        apiKey(snippet('claude-code', `claude mcp add --transport http eddy ${MCP_URL} --header "Authorization: Bearer ${API_KEY}"`)),
      ],
    },
    {
      id: 'chatgpt',
      name: 'ChatGPT',
      setup: [
        oauth(
          steps(
            'Open **chatgpt.com/plugins**, click **+**, then **Add custom MCP server**.',
            'Name it `Eddy`, paste the server URL and choose **OAuth**.',
            'Create it and sign in with Apple.',
          ),
          note('ChatGPT does not take API keys for custom servers; use OAuth.'),
        ),
      ],
    },
    {
      id: 'cursor',
      name: 'Cursor',
      setup: [
        oauth(
          text(CURSOR_FILE),
          snippet('cursor-oauth', json({ mcpServers: { eddy: { url: MCP_URL } } })),
          text('Cursor asks you to sign in.'),
        ),
        apiKey(
          text(CURSOR_FILE),
          snippet('cursor', json({ mcpServers: { eddy: { url: MCP_URL, headers: { Authorization: 'Bearer ${env:EDDY_API_KEY}' } } } })),
          note('Cursor reads the key from the `EDDY_API_KEY` environment variable.'),
        ),
      ],
    },
    {
      id: 'vscode',
      name: 'VS Code (GitHub Copilot)',
      setup: [
        oauth(
          text('In `.vscode/mcp.json`, or the file that **MCP: Open User Configuration** opens:'),
          snippet('vscode-oauth', json({ servers: { eddy: { type: 'http', url: MCP_URL } } })),
        ),
        apiKey(
          text('In the same file. VS Code asks for the key once and stores it securely:'),
          snippet('vscode', json({
            inputs: [{ type: 'promptString', id: 'eddy-key', description: 'Eddy API key', password: true }],
            servers: { eddy: { type: 'http', url: MCP_URL, headers: { Authorization: 'Bearer ${input:eddy-key}' } } },
          })),
        ),
      ],
    },
    {
      id: 'codex',
      name: 'OpenAI Codex CLI',
      setup: [
        oauth(snippet('codex-oauth', `codex mcp add eddy --url ${MCP_URL}\ncodex mcp login eddy`)),
        apiKey(
          text('In `~/.codex/config.toml` (it sends `Authorization: Bearer $EDDY_API_KEY`):'),
          snippet('codex', `[mcp_servers.eddy]\nurl = "${MCP_URL}"\nbearer_token_env_var = "EDDY_API_KEY"`),
        ),
      ],
    },
    {
      id: 'gemini',
      name: 'Gemini CLI',
      setup: [
        oauth(
          text(GEMINI_FILE),
          snippet('gemini-oauth', json({ mcpServers: { eddy: { httpUrl: MCP_URL } } })),
          text('Then run `/mcp auth eddy` in Gemini CLI.'),
        ),
        apiKey(
          text(GEMINI_FILE),
          snippet('gemini', json({ mcpServers: { eddy: { httpUrl: MCP_URL, headers: { Authorization: 'Bearer $EDDY_API_KEY' } } } })),
        ),
      ],
    },
    {
      id: 'generic',
      name: 'Other clients',
      setup: [
        oauth(
          text('Paste the server URL into the client\'s connector or MCP settings and sign in with Apple. In a config file, most clients accept this shape. Some call the URL key `serverUrl` or the top-level key `servers`:'),
          snippet('generic-oauth', json({ mcpServers: { eddy: { type: 'http', url: MCP_URL } } })),
        ),
        apiKey(snippet('generic', json({ mcpServers: { eddy: { type: 'http', url: MCP_URL, headers: { Authorization: `Bearer ${API_KEY}` } } } }))),
      ],
    },
    {
      id: 'mcp-remote',
      name: 'Clients without HTTP support',
      setup: [
        oauth(
          text(`${MCP_REMOTE} It opens a browser to sign in:`),
          snippet('mcp-remote-oauth', json({ mcpServers: { eddy: { command: 'npx', args: ['mcp-remote', MCP_URL] } } })),
        ),
        apiKey(
          text('Keep no space after `Authorization:`; some clients split arguments at spaces.'),
          snippet('mcp-remote', json({
            mcpServers: {
              eddy: {
                command: 'npx',
                args: ['mcp-remote', MCP_URL, '--header', 'Authorization:${AUTH_HEADER}'],
                env: { AUTH_HEADER: `Bearer ${API_KEY}` },
              },
            },
          })),
        ),
      ],
    },
  ],
  first_prompts: [
    'Use Eddy to plan today\'s workout.',
    'How recovered am I, and which muscles are behind on weekly sets?',
  ],
  prompt_tip: 'For the full planning run, use the **morning_plan** prompt (optionally with a date). In Claude Code it is `/mcp__eddy__morning_plan`; in other apps, pick it from Eddy\'s prompt list. It reads your training state, planned week, equipment and recent history, then writes a planned workout with a short rationale, and fixes any recovery or volume warnings Eddy returns. Agents that can\'t use prompts (and scheduled jobs) can call the `get_planning_instructions` tool and follow its steps.',
  after_plan: 'The plan appears on Today. Pull down to refresh if it isn\'t there yet.',
  troubleshooting: [
    '**401 Unauthorized:** the key was revoked or mistyped (it must start with `eddy_`), or the OAuth sign-in expired. Create a new key or reconnect.',
    '**No Eddy account for this Apple ID:** sign in on the iPhone first, then connect.',
  ],
};

/** The content for one server: what `GET /v1/agent-setup` returns. Templates stay unfilled. */
export function agentSetupResponse(mcpUrl: string, guideUrl: string): AgentSetupResponse {
  return {
    v: AGENT_SETUP_VERSION,
    mcp_url: mcpUrl,
    guide_url: guideUrl,
    api_key_example: API_KEY_EXAMPLE,
    recommended_label: RECOMMENDED_LABEL,
    ...AGENT_SETUP,
  };
}

/** A snippet template with the server URL and a key (or `eddy_…`) in place. */
export function fillTemplate(template: string, mcpUrl: string, apiKey: string = API_KEY_EXAMPLE): string {
  return template.replaceAll(MCP_URL, mcpUrl).replaceAll(API_KEY, apiKey);
}
