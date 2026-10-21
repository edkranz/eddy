import { env } from 'cloudflare:test';
import type { CallToolResult } from '@modelcontextprotocol/client';
import { describe, expect, it } from 'vitest';
import { COACH_NOTES_MAX, lintCoachNotes } from '../src/settings/coach-notes-lint';
import { COACH_LIMITS } from '../src/shared/coach';
import { createTestUser } from './helpers';
import { setUserSettings } from './m4-fixtures';
import { callError, callJson, connectDirect } from './mcp-harness';
import leanSample from '../../docs/coach/coach-notes-initial.md?raw';

const OVER_CAP = `Prefers heavy singles. ${'Pull-ups: sets of 5, never to failure. '.repeat(100)}`; // about 3.9k characters

describe('COACH_NOTES_MAX', () => {
  it('is 3000 and matches the shared limit', () => {
    expect(COACH_NOTES_MAX).toBe(3000);
    expect(COACH_LIMITS.coachNotes).toBe(COACH_NOTES_MAX);
  });
});

describe('coach_notes cap', () => {
  it('reads stored notes longer than the cap; a write over 3000 fails and names the structured homes', async () => {
    const { userId } = await createTestUser(env);
    // An old row: stored before the cap existed.
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: OVER_CAP, notes: 'short' } });
    const client = await connectDirect(userId);

    const settings = await callJson<{ preferences: Record<string, unknown> }>(client, 'get_settings');
    expect(settings.preferences.coach_notes).toBe(OVER_CAP);

    // Other preferences still save while the stored notes stay over the cap.
    const other = await callJson<{ preferences: Record<string, unknown> }>(client, 'set_training_preferences', { days_per_week: 4 });
    expect(other.preferences).toEqual({ coach_notes: OVER_CAP, notes: 'short', days_per_week: 4 });

    // Writing the notes back over the cap fails and says where things go.
    const message = await callError(client, 'set_training_preferences', { coach_notes: 'x'.repeat(COACH_NOTES_MAX + 1) });
    for (const home of ['set_exercise_settings', 'set_weekly_schedule', 'upsert_limitation', 'equipment profiles']) {
      expect(message).toContain(home);
    }
    expect(message).toContain('3000');

    const viaSettings = await callError(client, 'update_settings', { preferences: { coach_notes: 'x'.repeat(COACH_NOTES_MAX + 1) } });
    for (const home of ['set_exercise_settings', 'set_weekly_schedule', 'upsert_limitation', 'equipment profiles']) {
      expect(viaSettings).toContain(home);
    }

    // Exactly the cap is fine, on either path.
    const exact = await callJson<{ preferences: Record<string, unknown> }>(client, 'set_training_preferences', { coach_notes: 'y'.repeat(COACH_NOTES_MAX) });
    expect((exact.preferences.coach_notes as string).length).toBe(COACH_NOTES_MAX);
    const exactSettings = await callJson<{ preferences: Record<string, unknown> }>(client, 'update_settings', { preferences: { coach_notes: 'z'.repeat(COACH_NOTES_MAX) } });
    expect((exactSettings.preferences.coach_notes as string).length).toBe(COACH_NOTES_MAX);

    // Other preference keys through update_settings are untouched by the cap, and stored over-cap notes can be shortened or removed.
    await callJson(client, 'update_settings', { preferences: { coach_notes: null } });
  });

  it('an update_settings that leaves the stored over-cap notes alone still saves', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: OVER_CAP } });
    const client = await connectDirect(userId);
    const r = await callJson<{ preferences: Record<string, unknown> }>(client, 'update_settings', { preferences: { goals: ['pull-up'] } });
    expect(r.preferences).toEqual({ coach_notes: OVER_CAP, goals: ['pull-up'] });
  });
});

describe('lintCoachNotes', () => {
  const homes = (text: string) => lintCoachNotes(text).map((w) => w.home);

  it('flags each pattern with its home', () => {
    const cases: [string, string][] = [
      ['Bench was 62.5 kg for 3x8 last week', 'workout history and next_target'],
      ['Squat 3×5 at the heavy end, bar plus plates in kg', 'workout history and next_target'],
      ['Ignore the e1rm_stall warning on pull-ups', 'set_exercise_settings (with a reason)'],
      ['Ignore next_target for lat pulldown', 'set_exercise_settings (with a reason)'],
      ['- **Mon, Gym 1:** squat and bench', 'set_weekly_schedule'],
      ['Wednesday: park session', 'set_weekly_schedule'],
      ['The gym has no leg press', 'equipment profiles'],
      ['Park has a pull-up bar', 'equipment profiles'],
      ['Left shoulder is sore after pressing', 'upsert_limitation'],
      ['Tweaked a hamstring', 'upsert_limitation'],
      ['Retest lat pulldown next week', 'upsert_coach_task'],
      ['Revisit the deload on 12 Nov', 'upsert_coach_task'],
      ['Check again on 2026-11-02', 'upsert_coach_task'],
    ];
    for (const [text, home] of cases) expect(homes(text), text).toContain(home);
  });

  it('reports the 1-based line number and the line text', () => {
    const warnings = lintCoachNotes('Trains early.\nPrefers free weights.\nThe gym has no leg press.\n');
    expect(warnings).toEqual([{ line: 3, text: 'The gym has no leg press.', home: 'equipment profiles' }]);
  });

  it('reports one warning per pattern per line', () => {
    const warnings = lintCoachNotes('Mon: bench 60 kg for 3x8, shoulder sore');
    expect(warnings.map((w) => w.home).sort()).toEqual(
      ['set_weekly_schedule', 'upsert_limitation', 'workout history and next_target'].sort(),
    );
    expect(new Set(warnings.map((w) => w.line))).toEqual(new Set([1]));
  });

  it('passes a lean note that holds only judgement', () => {
    const lean = [
      '# Coach notes',
      '',
      '## Athlete',
      '- Beginner at strength training; recovers slower than a trained lifter.',
      '- Goal since 2026-09-04: hypertrophy and physique.',
      '- Consistency is the limiting factor. Bias every call toward keeping him training.',
      '',
      '## Judgement',
      '- The park session is protected on purpose; never quietly turn it into a third gym day.',
      '- Restart from the park session after missed days.',
      '- Acknowledge only real progress: a load increase, a topped rep range, a real run PR, a skill step.',
      '- Dumbbell weights are logged as the total of both dumbbells; prescribe the total.',
    ].join('\n');
    expect(lintCoachNotes(lean)).toEqual([]);
  });

  it('the lean sample has no lint warnings and is under 3000 characters', () => {
    // docs/coach/coach-notes-initial.md is the example of lean notes the skill points to (spec §16).
    expect(leanSample.length).toBeGreaterThan(0);
    expect(leanSample.length).toBeLessThan(COACH_NOTES_MAX);
    expect(lintCoachNotes(leanSample)).toEqual([]);
  });

  it('returns nothing for empty text', () => {
    expect(lintCoachNotes('')).toEqual([]);
  });
});

describe('MCP tools', () => {
  it('set_training_preferences returns coach_notes_warnings', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: {} });
    const client = await connectDirect(userId);
    const r = await callJson<{ preferences: Record<string, unknown>; coach_notes_warnings?: { line: number; text: string; home: string }[] }>(
      client, 'set_training_preferences', { coach_notes: 'Trains early.\nThe gym has no leg press.' },
    );
    // A warning does not block the write.
    expect(r.preferences.coach_notes).toBe('Trains early.\nThe gym has no leg press.');
    expect(r.coach_notes_warnings).toEqual([{ line: 2, text: 'The gym has no leg press.', home: 'equipment profiles' }]);

    const clean = await callJson<{ coach_notes_warnings?: unknown[] }>(client, 'set_training_preferences', { coach_notes: 'Trains early.' });
    expect(clean.coach_notes_warnings ?? []).toEqual([]);

    // A call that does not pass coach_notes does not lint the stored notes.
    const other = await callJson<{ coach_notes_warnings?: unknown[] }>(client, 'set_training_preferences', { days_per_week: 3 });
    expect(other.coach_notes_warnings ?? []).toEqual([]);
  });

  it('get_planning_instructions includes coach_notes_length and warnings', async () => {
    const { userId } = await createTestUser(env);
    const notes = 'Trains early.\nShoulder is sore after pressing.';
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: notes } });
    const client = await connectDirect(userId);
    const result = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    const blocks = result.content.filter((c): c is { type: 'text'; text: string } => c.type === 'text');
    expect(blocks[0]!.text).toContain('Plan Eddy training for 2026-10-02');
    const meta = JSON.parse(blocks[blocks.length - 1]!.text) as { coach_notes_length: number; coach_notes_warnings: unknown[] };
    expect(meta.coach_notes_length).toBe(notes.length);
    expect(meta.coach_notes_warnings).toEqual([{ line: 2, text: 'Shoulder is sore after pressing.', home: 'upsert_limitation' }]);
  });

  it('get_planning_instructions reports stored notes over the cap without failing', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: OVER_CAP } });
    const client = await connectDirect(userId);
    const result = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    expect(result.isError).toBeFalsy();
    const blocks = result.content.filter((c): c is { type: 'text'; text: string } => c.type === 'text');
    const meta = JSON.parse(blocks[blocks.length - 1]!.text) as { coach_notes_length: number };
    expect(meta.coach_notes_length).toBe(OVER_CAP.length);
  });

  it('get_planning_instructions reports zero length when there are no notes', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC' });
    const client = await connectDirect(userId);
    const result = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    const blocks = result.content.filter((c): c is { type: 'text'; text: string } => c.type === 'text');
    const meta = JSON.parse(blocks[blocks.length - 1]!.text) as { coach_notes_length: number; coach_notes_warnings: unknown[] };
    expect(meta).toEqual({ coach_notes_length: 0, coach_notes_warnings: [] });
  });
});
