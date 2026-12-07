import { describe, expect, it } from 'vitest';
import { BREADCRUMBS_SHOWN, code, issueLabels, MAX_ISSUE_BODY, quietMentions, redactTelemetry, renderIssue, type ReportForIssue } from '../src/bug-reports/issue';

const report = (over: Partial<ReportForIssue> = {}): ReportForIssue => ({
  id: '0199aaaa-0000-7000-8000-000000000001',
  user_id: '0199bbbb-0000-7000-8000-000000000002',
  source: 'app',
  kind: 'bug',
  title: 'Rest timer stops',
  description: 'The rest timer froze after I logged a set.',
  telemetry: {},
  created_at: '2026-10-13T07:00:00.000Z',
  ...over,
});

const appTelemetry = {
  trigger: 'shake',
  screen: 'Workout › Bench Press',
  action: 'logging a set',
  app: { version: '1.4', build: '212' },
  device: { model: 'iPhone16,1', os: 'iOS 26.1', locale: 'en_AU', timezone: 'Australia/Sydney' },
  active_workout: { name: 'Push', started_at: '2026-10-13T06:30:00Z', exercises: [{ sets: [{}, {}] }, { sets: [{}] }] },
  breadcrumbs: [
    { at: '06:58:01', message: 'Opened Workout' },
    'Tapped Start rest',
    { at: '06:59:30', event: 'set_logged', reps: 8 },
  ],
};

describe('renderIssue', () => {
  it('labels a feature suggestion enhancement and names it in the footer', () => {
    const issue = renderIssue(report({ kind: 'feature', telemetry: { trigger: 'settings' } }));
    expect(issue.labels).toEqual(['enhancement', 'from-app']);
    expect(issue.body).toContain('- **Source:** Eddy app (Settings › Report a bug)');
    expect(issue.body).toContain(`<sub>Eddy feature suggestion \`${report().id}\``);
    expect(issue.body).not.toContain('Eddy bug report');
  });

  it('says how the app report was opened', () => {
    expect(renderIssue(report({ telemetry: { trigger: 'swipe' } })).body).toContain('- **Source:** Eddy app (three-finger swipe to report)');
    expect(renderIssue(report({ telemetry: { trigger: 'shake' } })).body).toContain('- **Source:** Eddy app (shake to report)');
    expect(renderIssue(report({ telemetry: {} })).body).toContain('- **Source:** Eddy app\n');
    expect(issueLabels('app', 'bug')).toEqual(['bug', 'from-app']);
    expect(issueLabels('mcp', 'feature')).toEqual(['enhancement', 'from-mcp']);
  });

  it('puts the description first, the key telemetry readably, then the whole JSON collapsed, then the ids', () => {
    const issue = renderIssue(report({ telemetry: appTelemetry }));
    expect(issue.title).toBe('Rest timer stops');
    expect(issue.labels).toEqual(['bug', 'from-app']);
    const b = issue.body;
    expect(b.startsWith('The rest timer froze after I logged a set.\n\n### Telemetry')).toBe(true);
    expect(b).toContain('- **Source:** Eddy app (shake to report)');
    expect(b).toContain('- **Screen:** `Workout › Bench Press`');
    expect(b).toContain('- **Doing:** `logging a set`');
    expect(b).toContain('- **App:** `1.4 · build 212`');
    expect(b).toContain('- **Device:** `iPhone16,1 · iOS 26.1`');
    expect(b).toContain('- **Locale:** `en_AU`');
    expect(b).toContain('- **Time zone:** `Australia/Sydney`');
    expect(b).toContain('- **Active workout:** `Push · started 2026-10-13T06:30:00Z · 2 exercises · 3 sets`');
    expect(b).toContain('**Recent activity** (oldest first)\n\n1. `06:58:01 Opened Workout`\n2. `Tapped Start rest`\n3. `06:59:30 set_logged {"reps":8}`');
    expect(b).toContain('<details><summary>Full telemetry (JSON)</summary>\n\n```json\n{\n  "trigger"');
    expect(b).toContain(`Eddy bug report \`${report().id}\` · user \`${report().user_id}\``);
    // The order: description, summary, JSON, ids.
    expect(b.indexOf('### Telemetry')).toBeLessThan(b.indexOf('<details>'));
    expect(b.indexOf('</details>')).toBeLessThan(b.indexOf('Eddy bug report'));
  });

  it("labels Claude's reports and shows the MCP fields and the tool input", () => {
    const issue = renderIssue(report({
      source: 'mcp',
      telemetry: {
        source: 'mcp', reported_at: '2026-10-13T07:00:00.000Z', timezone: 'Australia/Sydney',
        mcp: { client: { name: 'claude-ai', version: '0.1' }, via: 'oauth', tool_name: 'get_training_state', tool_input: { days: 7 }, severity: 'high' },
        server: { name: 'eddy', version: '1.0.0' },
      },
    }));
    expect(issue.labels).toEqual(['bug', 'from-mcp']);
    expect(issue.body).toContain('- **Source:** Claude, through the Eddy MCP server');
    expect(issue.body).toContain('- **MCP client:** `claude-ai · 0.1 · via oauth`');
    expect(issue.body).toContain('- **Eddy tool:** `get_training_state`');
    expect(issue.body).toContain('- **Severity:** `high`');
    expect(issue.body).toContain('- **Server:** `eddy · 1.0.0`');
    expect(issue.body).toContain('**Tool input**\n\n```json\n{\n  "days": 7\n}\n```');
  });

  it('lists only the last breadcrumbs, and says how many it left out', () => {
    const crumbs = Array.from({ length: BREADCRUMBS_SHOWN + 5 }, (_, i) => `step ${i}`);
    const b = renderIssue(report({ telemetry: { breadcrumbs: crumbs } })).body;
    expect(b).toContain('(oldest first; 5 earlier not shown)');
    expect(b).toContain('1. `step 5`');
    expect(b).not.toContain('`step 4`');
    expect(b).toContain(`${BREADCRUMBS_SHOWN}. \`step ${BREADCRUMBS_SHOWN + 4}\``);
  });

  it('keeps telemetry text inert: no markdown, HTML or fence escapes', () => {
    const nasty = { screen: '<img src=x> **bold** @edkranz', note: '```\n</details>\n# heading', crumbs: ['``tick``'] };
    const b = renderIssue(report({ telemetry: { ...nasty, breadcrumbs: nasty.crumbs } })).body;
    expect(b).toContain('- **Screen:** `<img src=x> **bold** @edkranz`');
    expect(b).toContain('1. ``` ``tick`` ```');
    // The JSON block's fence is longer than any backtick run inside it, so the telemetry cannot close it.
    expect(b).toContain('````json\n');
    expect(b.match(/<\/details>/g)).toHaveLength(2); // the one inside the fenced JSON, and the real one
    expect(b.trimEnd().endsWith('</sub>')).toBe(true);
  });

  it('does not let the description @mention anyone', () => {
    expect(quietMentions('cc @edkranz and me@x')).toBe('cc @​edkranz and me@x');
    expect(renderIssue(report({ description: '@octocat look' })).body.startsWith('@​octocat look')).toBe(true);
  });

  it('fits a huge telemetry into GitHub\'s limit, compact first, then cut, and keeps the ids', () => {
    const big = { blob: 'x'.repeat(60_000), more: Array.from({ length: 2000 }, (_, i) => ({ i })) };
    const b = renderIssue(report({ telemetry: big, description: 'd'.repeat(8000) })).body;
    expect(b.length).toBeLessThanOrEqual(MAX_ISSUE_BODY);
    expect(b).toContain('… truncated: the whole telemetry is stored with report');
    expect(b).toContain(`Eddy bug report \`${report().id}\``);

    const medium = { list: Array.from({ length: 1500 }, (_, i) => ({ index: i, ok: true })) };
    const pretty = JSON.stringify(medium, null, 2);
    expect(pretty.length).toBeGreaterThan(MAX_ISSUE_BODY);
    const m = renderIssue(report({ telemetry: medium })).body;
    expect(m).toContain(JSON.stringify(medium)); // compact, whole
    expect(m.length).toBeLessThanOrEqual(MAX_ISSUE_BODY);
  });

  it('code() picks a fence longer than any backtick run', () => {
    expect(code('a`b')).toBe('``a`b``');
    expect(code('`x`')).toBe('`` `x` ``');
    expect(code({ a: 1 })).toBe('`{"a":1}`');
  });
});

describe('redactTelemetry', () => {
  it('drops secrets by key and emails or bearer tokens inside strings, at any depth', () => {
    const out = redactTelemetry({
      screen: 'Settings',
      auth: { access_token: 'eyJ…', Authorization: 'Bearer abc', password: 'p', apiKey: 'k', user_email: 'a@b.co' },
      log: ['signed in as eddie@example.com', 'sent Authorization: Bearer abcdefghijklmnop'],
      count: 3,
    });
    expect(out).toEqual({
      screen: 'Settings',
      auth: { access_token: '[redacted]', Authorization: '[redacted]', password: '[redacted]', apiKey: '[redacted]', user_email: '[redacted]' },
      log: ['signed in as [redacted email]', 'sent Authorization: Bearer [redacted]'],
      count: 3,
    });
  });
});
