import type { IssueInput } from './github';

/**
 * A bug report as a GitHub issue: the reporter's words first, then the telemetry's key fields made readable, then the
 * whole telemetry as JSON in a collapsed block, then the ids that find the report in D1. Pure: no I/O.
 *
 * The app's telemetry is any JSON object. These keys (each also tried under the aliases in the code) are shown in the
 * summary, and every key is in the JSON block:
 *
 *   trigger                    how the app's sheet was opened: "swipe", "shake" (older builds) or "settings"
 *   screen                     the screen the user was on ("Today", "Workout › Bench Press")
 *   action                     what they were doing ("logging a set")
 *   app { version, build }     or app_version, build
 *   device { model, os, locale, timezone }
 *   active_workout             { name, started_at, exercises: [{ sets: [...] }] } (counts are shown), or a summary
 *   breadcrumbs                [ "Opened Today" | { at, message } ], oldest first; the last 25 are listed
 *   mcp { client, via, tool_name, tool_input, severity }, server { name, version }   (Claude's reports)
 *
 * Nothing the issue holds comes from the account: no email, no token. The user id is Eddy's opaque UUID.
 */

/** GitHub refuses an issue body longer than 65,536 characters. */
export const MAX_ISSUE_BODY = 65_536;
export const BREADCRUMBS_SHOWN = 25;
const INLINE_MAX = 300;

export const BUG_REPORT_KINDS = ['bug', 'feature'] as const;
/** A bug, or a suggestion for something Eddy could do but doesn't. */
export type BugReportKind = (typeof BUG_REPORT_KINDS)[number];

export interface ReportForIssue {
  id: string;
  user_id: string;
  source: 'app' | 'mcp';
  kind: BugReportKind;
  title: string;
  description: string;
  telemetry: Record<string, unknown>;
  created_at: string;
}

export const issueLabels = (source: 'app' | 'mcp', kind: BugReportKind): string[] => [
  kind === 'feature' ? 'enhancement' : 'bug',
  source === 'app' ? 'from-app' : 'from-mcp',
];

/** How the app's report sheet was opened (`telemetry.trigger`). */
function appSource(t: Record<string, unknown>): string {
  const trigger = pick(t, 'trigger');
  if (trigger === 'swipe') return 'Eddy app (three-finger swipe to report)';
  if (trigger === 'shake') return 'Eddy app (shake to report)';
  if (trigger === 'settings') return 'Eddy app (Settings › Report a bug)';
  return 'Eddy app';
}

const SECRET_KEY = /token|secret|password|passcode|authori[sz]ation|cookie|api[_-]?key|e-?mail|credential/i;
/** Bounded, so a long run of word characters without an @ costs linear time, not quadratic. */
const EMAIL = /[\w.+-]{1,64}@[\w-]{1,63}(?:\.[\w-]{1,63})+/g;
const BEARER = /\b(?:Bearer\s+)[\w.~+/=-]{8,}/gi;
const MAX_DEPTH = 12;

/**
 * A copy of the telemetry without secrets: the value of any key that names a token, secret, password, cookie, API key, credential or email
 * becomes "[redacted]", and so does any email address or bearer token inside a string. Applied before the report is
 * stored, so neither D1 nor the issue ever holds them.
 */
export function redactTelemetry(value: unknown, depth = 0): unknown {
  if (typeof value === 'string') return value.replace(EMAIL, '[redacted email]').replace(BEARER, 'Bearer [redacted]');
  if (value === null || typeof value !== 'object') return value;
  if (depth >= MAX_DEPTH) return '[too deep]';
  if (Array.isArray(value)) return value.map((v) => redactTelemetry(v, depth + 1));
  return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, SECRET_KEY.test(k) ? '[redacted]' : redactTelemetry(v, depth + 1)]));
}

const isObject = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === 'object' && !Array.isArray(v);

/** The first present value among dotted paths ("app.version"). */
function pick(t: Record<string, unknown>, ...paths: string[]): unknown {
  for (const path of paths) {
    let v: unknown = t;
    for (const key of path.split('.')) v = isObject(v) ? v[key] : undefined;
    if (v !== undefined && v !== null && v !== '') return v;
  }
  return undefined;
}

const longestRun = (s: string, ch: string) => Math.max(0, ...(s.match(new RegExp(`${ch}+`, 'g')) ?? []).map((r) => r.length));

/** One line, at most `max` characters. */
function oneLine(v: unknown, max = INLINE_MAX): string {
  const s = (typeof v === 'string' ? v : JSON.stringify(v) ?? String(v)).replace(/\s+/g, ' ').trim();
  return s.length > max ? `${s.slice(0, max - 1)}…` : s;
}

/** A code span: GitHub renders no markdown, HTML or @mention inside one, whatever the telemetry holds. */
export function code(v: unknown, max = INLINE_MAX): string {
  const s = oneLine(v, max);
  const fence = '`'.repeat(longestRun(s, '`') + 1);
  return s.startsWith('`') || s.endsWith('`') ? `${fence} ${s} ${fence}` : `${fence}${s}${fence}`;
}

/** A fenced block whose fence is longer than any backtick run in the text. */
function fenced(text: string, lang = ''): string {
  const fence = '`'.repeat(Math.max(3, longestRun(text, '`') + 1));
  return `${fence}${lang}\n${text}\n${fence}`;
}

/** The reporter's text as written, but an @mention does not notify anyone. */
export const quietMentions = (s: string) => s.replace(/(^|[^\w`])@(?=[A-Za-z0-9])/g, '$1@​');

function joined(...parts: unknown[]): string | undefined {
  const present = parts.filter((p) => p !== undefined && p !== null && p !== '').map((p) => oneLine(p, 80));
  return present.length > 0 ? present.join(' · ') : undefined;
}

const show = (v: unknown) => (v === undefined ? undefined : code(v));
const labelled = (label: string, v: unknown) => (v === undefined ? undefined : `${label} ${oneLine(v, 40)}`);

function workoutSummary(w: unknown): string {
  if (!isObject(w)) return code(w);
  const exercises = Array.isArray(w.exercises) ? w.exercises : null;
  const sets = exercises?.reduce<number>((n, e) => n + (isObject(e) && Array.isArray(e.sets) ? e.sets.length : 0), 0) ?? 0;
  const line = joined(
    pick(w, 'name', 'title'),
    labelled('started', pick(w, 'started_at')),
    exercises ? `${exercises.length} exercise${exercises.length === 1 ? '' : 's'}` : undefined,
    sets > 0 ? `${sets} set${sets === 1 ? '' : 's'}` : undefined,
  );
  return code(line ?? w);
}

const TIME_KEYS = ['at', 'time', 'timestamp', 't'];
const WHAT_KEYS = ['message', 'event', 'action', 'name', 'screen'];

/** "07:01:02 Tapped Finish {"sets":3}": the time, what happened, then any other fields. */
function breadcrumbLine(b: unknown): string {
  if (!isObject(b)) return code(b);
  const timeKey = TIME_KEYS.find((k) => b[k] !== undefined);
  const whatKey = WHAT_KEYS.find((k) => b[k] !== undefined);
  const rest = Object.fromEntries(Object.entries(b).filter(([k]) => k !== timeKey && k !== whatKey));
  const text = [
    timeKey && oneLine(b[timeKey], 40), whatKey && oneLine(b[whatKey], 160), Object.keys(rest).length > 0 && oneLine(rest, 120),
  ].filter(Boolean).join(' ');
  return code(text || b);
}

/** The telemetry's key fields as a bullet list, Claude's tool input as JSON, and the recent breadcrumbs as a numbered list. */
export function telemetrySummary(source: 'app' | 'mcp', t: Record<string, unknown>): string {
  const rows: [string, string | undefined][] = [
    ['Source', source === 'app' ? appSource(t) : 'Claude, through the Eddy MCP server'],
    ['Screen', show(pick(t, 'screen', 'current_screen', 'route', 'page', 'view'))],
    ['Doing', show(pick(t, 'action', 'current_action', 'doing'))],
    ['App', show(joined(pick(t, 'app.version', 'app_version', 'version'), labelled('build', pick(t, 'app.build', 'build'))))],
    ['Device', show(joined(pick(t, 'device.model', 'device_model', 'model'), pick(t, 'device.os', 'device.system_version', 'os', 'os_version')))],
    ['Locale', show(pick(t, 'device.locale', 'locale'))],
    ['Time zone', show(pick(t, 'device.timezone', 'timezone'))],
    ['Active workout', ((w) => (w === undefined ? undefined : workoutSummary(w)))(pick(t, 'active_workout', 'workout'))],
    ['Severity', show(pick(t, 'mcp.severity', 'severity'))],
    ['MCP client', show(joined(pick(t, 'mcp.client.name'), pick(t, 'mcp.client.version'), labelled('via', pick(t, 'mcp.via'))))],
    ['MCP user agent', show(pick(t, 'mcp.user_agent'))],
    ['Eddy tool', show(pick(t, 'mcp.tool_name'))],
    ['Server', show(joined(pick(t, 'server.name'), pick(t, 'server.version')))],
    ['Reported at', show(pick(t, 'reported_at'))],
  ];
  const lines = rows.filter(([, v]) => v !== undefined).map(([k, v]) => `- **${k}:** ${v}`);
  const toolInput = pick(t, 'mcp.tool_input');
  if (toolInput !== undefined) {
    const text = typeof toolInput === 'string' ? toolInput : JSON.stringify(toolInput, null, 2);
    lines.push('', '**Tool input**', '', fenced(text.length > 2000 ? `${text.slice(0, 1999)}…` : text, typeof toolInput === 'string' ? '' : 'json'));
  }
  const crumbs = pick(t, 'breadcrumbs', 'recent_actions', 'events', 'navigation');
  if (Array.isArray(crumbs) && crumbs.length > 0) {
    const shown = crumbs.slice(-BREADCRUMBS_SHOWN);
    const skipped = crumbs.length - shown.length;
    lines.push('', `**Recent activity** (oldest first${skipped > 0 ? `; ${skipped} earlier not shown` : ''})`, '');
    shown.forEach((b, i) => lines.push(`${i + 1}. ${breadcrumbLine(b)}`));
  }
  return lines.join('\n');
}

/** The issue: title, markdown body (never past MAX_ISSUE_BODY) and labels. */
export function renderIssue(report: ReportForIssue): IssueInput {
  const head = [
    quietMentions(report.description.trim()),
    '',
    '### Telemetry',
    '',
    telemetrySummary(report.source, report.telemetry),
    '',
  ].join('\n');
  const foot = [
    '',
    '---',
    `<sub>Eddy ${report.kind === 'feature' ? 'feature suggestion' : 'bug report'} ${code(report.id)} · user ${code(report.user_id)} · received ${code(report.created_at)}</sub>`,
  ].join('\n');
  const open = '<details><summary>Full telemetry (JSON)</summary>\n\n';
  const close = '\n\n</details>\n';
  // Room for the JSON and its fences (at most a few dozen backticks and "json").
  const room = MAX_ISSUE_BODY - head.length - foot.length - open.length - close.length - 64;
  const pretty = JSON.stringify(report.telemetry, null, 2);
  let json = pretty.length <= room ? pretty : JSON.stringify(report.telemetry);
  if (json.length > room) {
    const note = `\n… truncated: the whole telemetry is stored with report ${report.id}`;
    json = room > note.length ? `${json.slice(0, room - note.length)}${note}` : '';
  }
  let body = `${head}${json ? `${open}${fenced(json, 'json')}${close}` : ''}${foot}`;
  // A very long description and summary (only from a misbehaving client): cut the head, keep the ids.
  if (body.length > MAX_ISSUE_BODY) body = `${body.slice(0, MAX_ISSUE_BODY - foot.length - 2)}…\n${foot}`;
  return { title: report.title, body, labels: issueLabels(report.source, report.kind) };
}
