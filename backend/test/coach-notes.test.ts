import { env } from 'cloudflare:test';
import type { CallToolResult } from '@modelcontextprotocol/client';
import { describe, expect, it } from 'vitest';
import { COACH_NOTES_MAX, coachNotesTooLong, lintCoachNotes } from '../src/settings/coach-notes-lint';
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
  it('says the limit, the length and every structured home in one clean sentence run', async () => {
    const expected =
      'coach_notes is limited to 3000 characters (yours is 3,412). Keep only judgement that has no structured field and no deterministic check. ' +
      'Move the rest out: per-exercise rules (avoid, ignore_next_target, suppress_warnings with a reason, max-test interval, load steps) to set_exercise_settings; ' +
      'the weekly template and session times to set_weekly_schedule; injuries and restrictions to upsert_limitation; dated follow-ups to upsert_coach_task; ' +
      'what each location has to equipment profiles (list_equipment_profiles, update_equipment_profile). Loads and rep history are already in workout history and next_target.';
    expect(coachNotesTooLong(3412)).toBe(expected);
    expect(expected).not.toMatch(/['\n]\s*\+|\n/);

    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: {} });
    const client = await connectDirect(userId);
    expect(await callError(client, 'set_training_preferences', { coach_notes: 'x'.repeat(3412) })).toContain(expected);
    expect(await callError(client, 'update_settings', { preferences: { coach_notes: 'x'.repeat(3412) } })).toContain(expected);
  });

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
    expect(message).toContain('(yours is 3,001)');

    const viaSettings = await callError(client, 'update_settings', { preferences: { coach_notes: 'x'.repeat(COACH_NOTES_MAX + 1) } });
    for (const home of ['set_exercise_settings', 'set_weekly_schedule', 'upsert_limitation', 'equipment profiles']) {
      expect(viaSettings).toContain(home);
    }
    expect(viaSettings).toContain('(yours is 3,001)');
    expect(await callError(client, 'set_training_preferences', { coach_notes: 'x'.repeat(3412) })).toContain('(yours is 3,412)');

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
      ['Sat: easy run', 'set_weekly_schedule'],
      ['Thurs: rest', 'set_weekly_schedule'],
      ['The gym has no leg press', 'equipment profiles'],
      ['Park has a pull-up bar', 'equipment profiles'],
      ['Left shoulder is sore after pressing', 'upsert_limitation'],
      ['Tweaked a hamstring', 'upsert_limitation'],
      ['Retest lat pulldown next week', 'upsert_coach_task'],
      ['Revisit the deload on 12 Nov', 'upsert_coach_task'],
      ['Check again on 2026-11-02', 'upsert_coach_task'],
    ];
    // Each line trips its own pattern and no other.
    for (const [text, home] of cases) expect(homes(text), text).toEqual([home]);
  });

  it('does not mistake words that start like a weekday for a schedule line', () => {
    for (const text of ['Monthly deload: every 4th week', 'Monitor: RIR after each set', 'Friends session: keep social', 'Sunscreen: reapply on park days']) {
      expect(lintCoachNotes(text), text).toEqual([]);
    }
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
    // docs/coach/coach-notes-initial.md (spec §16): a header that is not part of the notes, a --- line, then the notes
    // a migration run would copy. Only the body is checked.
    const parts = leanSample.split(/\n---\n/);
    expect(parts).toHaveLength(2);
    expect(parts[0]).toContain('Not part of the notes');
    const body = parts[1]!.trim();
    expect(body.startsWith('## ')).toBe(true);
    expect(body.length).toBeLessThan(COACH_NOTES_MAX);
    expect(lintCoachNotes(body)).toEqual([]);
    // Lines that now have a structured home stay out of the body.
    for (const gone of [/beginner/i, /48 h/, /2026-09-04/, /lateral raise/i, /total of both/i, /push-up/i, /split squat/i]) {
      expect(body).not.toMatch(gone);
    }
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

  const planningText = async (client: Awaited<ReturnType<typeof connectDirect>>) => {
    const result = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    expect(result.isError).toBeFalsy();
    expect(result.content).toHaveLength(1);
    return (result.content[0] as { type: 'text'; text: string }).text;
  };
  const promptText = async (client: Awaited<ReturnType<typeof connectDirect>>) =>
    ((await client.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } })).messages[0]!.content as { text: string }).text;

  it('get_planning_instructions is the prompt text alone when the notes are clean and short', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: 'Trains early. Prefers free weights.' } });
    const client = await connectDirect(userId);
    const text = await planningText(client);
    expect(text).toBe(await promptText(client));
    expect(text).not.toContain('## Coach notes check');
  });

  it('get_planning_instructions ends with a Coach notes check naming each flagged line and its tool', async () => {
    const { userId } = await createTestUser(env);
    const notes = 'Trains early.\nShoulder is sore after pressing.\n- Mon, Gym 1: squat and bench';
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: notes } });
    const client = await connectDirect(userId);
    const text = await planningText(client);
    const prompt = await promptText(client);
    expect(text.startsWith(prompt)).toBe(true);
    const section = text.slice(prompt.length);
    expect(section).toContain('## Coach notes check');
    expect(section).toContain(`${notes.length} of 3,000 characters`);
    expect(section).toContain('line 2 → upsert_limitation');
    expect(section).toContain('Shoulder is sore');
    expect(section).toContain('line 3 → set_weekly_schedule');
    expect(section).not.toContain('and 0 more');
  });

  it('get_planning_instructions lists at most 10 flagged lines, then says how many more', async () => {
    const { userId } = await createTestUser(env);
    const notes = Array.from({ length: 13 }, (_, i) => `Shoulder ${i + 1} is sore`).join('\n');
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: notes } });
    const client = await connectDirect(userId);
    const section = (await planningText(client)).split('## Coach notes check')[1]!;
    expect(section).toContain('line 10 → upsert_limitation');
    expect(section).not.toContain('line 11 →');
    expect(section).toContain('and 3 more');
  });

  it('get_planning_instructions warns about length from 2,400 characters even without flagged lines', async () => {
    const { userId } = await createTestUser(env);
    const at = (n: number) => 'Likes variety. '.repeat(Math.ceil(n / 15)).slice(0, n);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: at(2399) } });
    const client = await connectDirect(userId);
    expect(await planningText(client)).not.toContain('## Coach notes check');
    await callJson(client, 'set_training_preferences', { coach_notes: at(2400) });
    const text = await planningText(client);
    expect(text).toContain('## Coach notes check');
    expect(text).toContain('2,400 of 3,000 characters');
    expect(text.split('## Coach notes check')[1]).not.toContain('→');
    expect(text).toContain('Shorten it');
  });

  it('get_planning_instructions still works for stored notes over the cap', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: OVER_CAP } });
    const client = await connectDirect(userId);
    const text = await planningText(client);
    expect(text).toContain('## Coach notes check');
    expect(text).toContain(`${OVER_CAP.length.toLocaleString('en-US')} of 3,000 characters`);
  });
});

describe('update_settings coach_notes_warnings', () => {
  it('returns coach_notes_warnings when preferences.coach_notes is passed', async () => {
    const { userId } = await createTestUser(env);
    const client = await connectDirect(userId);
    const r = await callJson<{ preferences: Record<string, unknown>; coach_notes_warnings?: unknown[] }>(
      client, 'update_settings', { preferences: { coach_notes: 'Trains early.\nThe gym has no leg press.' } },
    );
    expect(r.preferences.coach_notes).toBe('Trains early.\nThe gym has no leg press.');
    expect(r.coach_notes_warnings).toEqual([{ line: 2, text: 'The gym has no leg press.', home: 'equipment profiles' }]);

    const clean = await callJson<{ coach_notes_warnings?: unknown[] }>(client, 'update_settings', { preferences: { coach_notes: 'Trains early.' } });
    expect(clean.coach_notes_warnings).toEqual([]);

    // Without coach_notes the stored notes are not linted.
    const other = await callJson<{ coach_notes_warnings?: unknown[] }>(client, 'update_settings', { preferences: { goals: ['pull-up'] } });
    expect(other.coach_notes_warnings).toBeUndefined();
  });

  it('rejects a coach_notes that is not a string; null still clears it', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: 'Trains early.' } });
    const client = await connectDirect(userId);
    for (const bad of [5, true, ['a'], { a: 1 }]) {
      expect(await callError(client, 'update_settings', { preferences: { coach_notes: bad } }), JSON.stringify(bad)).toMatch(/coach_notes must be a string/);
    }
    const cleared = await callJson<{ preferences: Record<string, unknown>; coach_notes_warnings?: unknown[] }>(
      client, 'update_settings', { preferences: { coach_notes: null } },
    );
    expect(cleared.preferences).not.toHaveProperty('coach_notes');
    expect(cleared.coach_notes_warnings).toBeUndefined();
  });
});
