import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { createTestUser } from './helpers';
import { connectDirect } from './mcp-harness';
import { setUserSettings } from './m4-fixtures';
import type { CallToolResult } from '@modelcontextprotocol/client';
import { SERVER_INSTRUCTIONS } from '../src/mcp/instructions';
import { buildMorningPlanPrompt } from '../src/mcp/morning-plan';
import skill from '../../skills/eddy-coach/SKILL.md?raw';
import scheduledPrompt from '../../docs/coach/scheduled-prompt.md?raw';
import claudeSetup from '../../docs/claude-setup.md?raw';

/** docs/coach/scheduled-prompt.md and the routine block in docs/claude-setup.md carry this text exactly. */
const ROUTINE_PROMPT =
  "Run the eddy-coach morning check-in for today. Use the Eddy connector for everything; Strava is not used. Follow the eddy-coach skill. If it isn't available, call get_planning_instructions and follow it. Write today's session into Eddy as a planned workout, or a rest plan, so it shows on the Today screen. Reply with the short output only.";

async function setup() {
  const { userId } = await createTestUser(env);
  await setUserSettings(userId, { timezone: 'UTC' });
  return connectDirect(userId);
}

describe('training-science resource', () => {
  it('is listed and readable as markdown', async () => {
    const client = await setup();
    const { resources } = await client.listResources();
    expect(resources.map((r) => r.uri)).toContain('eddy://docs/training-science');
    const read = await client.readResource({ uri: 'eddy://docs/training-science' });
    const content = read.contents[0] as { text: string; mimeType: string };
    expect(content.mimeType).toBe('text/markdown');
    expect(content.text.startsWith('# Training science reference')).toBe(true);
    expect(content.text).toContain('10–20 hard sets per muscle');
  });
});

describe('morning_plan prompt', () => {
  it('builds the plan for a given date', async () => {
    const client = await setup();
    const { prompts } = await client.listPrompts();
    expect(prompts.map((p) => p.name)).toContain('morning_plan');
    const r = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2027-03-01' } });
    const text = (r.messages[0]!.content as { text: string }).text;
    expect(text).toContain('Plan Eddy training for 2027-03-01');
    expect(text).toContain('get_planned_workouts with from = 2027-03-01 and to = 2027-03-07');
    expect(text).toContain('create_planned_workout');
    expect(text).toContain('"v":1');
  });

  it("defaults to today in the user's timezone and rejects bad dates", async () => {
    const client = await setup();
    const today = new Date().toISOString().slice(0, 10);
    const r = await client.getPrompt({ name: 'morning_plan', arguments: {} });
    expect((r.messages[0]!.content as { text: string }).text).toContain(`Plan Eddy training for today, ${today}`);
    await expect(client.getPrompt({ name: 'morning_plan', arguments: { date: 'tomorrow' } })).rejects.toThrow(/YYYY-MM-DD/);
  });

  it('includes the preferences the user saved', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { goals: ['front lever'], session_minutes: 45 } });
    const client = await connectDirect(userId);
    const r = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } });
    expect((r.messages[0]!.content as { text: string }).text).toContain('My saved preferences: {"goals":["front lever"],"session_minutes":45}');
  });

  it('get_planning_instructions returns the same text as the prompt, plus a Coach notes check when the notes need one', async () => {
    const client = await setup();
    const prompt = await client.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } });
    const promptText = (prompt.messages[0]!.content as { text: string }).text;
    const tool = (await client.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    // One text block, equal to the prompt when the notes are clean.
    expect(tool.content).toEqual([{ type: 'text', text: promptText }]);

    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: 'Left shoulder is sore after pressing.' } });
    const flagged = await connectDirect(userId);
    const flaggedPrompt = ((await flagged.getPrompt({ name: 'morning_plan', arguments: { date: '2026-10-02' } })).messages[0]!.content as { text: string }).text;
    const flaggedTool = (await flagged.callTool({ name: 'get_planning_instructions', arguments: { date: '2026-10-02' } })) as CallToolResult;
    expect(flaggedTool.content).toHaveLength(1);
    const text = (flaggedTool.content[0] as { text: string }).text;
    expect(text.startsWith(flaggedPrompt)).toBe(true);
    expect(text.slice(flaggedPrompt.length)).toContain('## Coach notes check');

    const { tools } = await flagged.listTools();
    expect(tools.find((t) => t.name === 'get_planning_instructions')!.description).toMatch(/Coach notes check/);
  });

});

// Spec §16 (#35 - Coach notes safety, #36 - Skill §6): every place that tells the coach how to work puts structured data first.
const PRINCIPLE =
  'Structured data first: if Eddy has a field or a check for it, put it there. coach_notes holds only judgement that has no field and no check.';

describe('coach instructions put structured data first', () => {
  const plan = buildMorningPlanPrompt('2026-10-08', '2026-10-14', true, { coach_notes: 'Prefers free weights.' });

  it('server instructions carry the structured-first principle', () => {
    expect(SERVER_INSTRUCTIONS).toContain(PRINCIPLE);
    for (const tool of ['set_exercise_settings', 'set_weekly_schedule', 'upsert_limitation', 'upsert_coach_task', 'set_trend_exclusion']) {
      expect(SERVER_INSTRUCTIONS).toContain(tool);
    }
  });

  it('planning instructions no longer say coach notes override the rules', () => {
    expect(plan).toContain(PRINCIPLE);
    expect(plan).not.toMatch(/override the generic rules/i);
    expect(plan).not.toMatch(/coach notes[^.\n]*override/i);
    // The notes are still shown, as judgement.
    expect(plan).toContain('Prefers free weights.');
  });

  it('planning instructions name weekly_schedule, exercise_settings, limitations, coach_tasks and max_tests', () => {
    for (const field of ['weekly_schedule', 'exercise_settings', 'limitations', 'coach_tasks', 'max_tests']) {
      expect(plan).toContain(field);
    }
    expect(plan).toContain('set_weekly_schedule');
    expect(plan).toMatch(/get_workout_history[^\n]*format "summary"/);
    expect(plan).toContain('3,000 characters');
    expect(plan).toContain('coach_notes_warnings');
  });

  it('the skill carries the principle and the "Where things live" table, and notes no longer override it', () => {
    expect(skill).toContain(PRINCIPLE);
    expect(skill).toContain('Where things live');
    expect(skill).not.toMatch(/Coach notes override/i);
    expect(skill).not.toMatch(/progression milestone/i);
    expect(skill).not.toMatch(/lives only in `?coach_notes/);
    for (const tool of ['set_weekly_schedule', 'set_exercise_settings', 'upsert_limitation', 'upsert_coach_task', 'set_trend_exclusion']) {
      expect(skill).toContain(tool);
    }
  });

  it('the routine prompt is the short one', () => {
    expect(scheduledPrompt.trim()).toBe(ROUTINE_PROMPT);
    expect(claudeSetup).toContain(`\`\`\`text\n${ROUTINE_PROMPT}\n\`\`\``);
  });
});

describe('get_training_state description', () => {
  it('says max_tests[].last.weight_kg is the total load and hold max tests report hold_s', async () => {
    const client = await setup();
    const { tools } = await client.listTools();
    const description = tools.find((t) => t.name === 'get_training_state')!.description!;
    expect(description).toMatch(/weight_kg is the total load moved/);
    expect(description).toMatch(/body weight \+ added − assist/);
    expect(description).toMatch(/hold_s/);
  });
});

// N2 fix round 1: unattended runs, gated homes and the memory of proposals (#35 - Coach notes safety, #36 - Skill §6).
describe('coach notes migration on unattended runs', () => {
  const plan = buildMorningPlanPrompt('2026-10-08', '2026-10-14', true);

  it('a started plan still runs the notes check', () => {
    expect(plan).toContain('tell me, then skip to step 9');
    expect(plan).not.toMatch(/tell me, then stop/);
  });

  it('splits flagged lines into move-at-once and confirm-first, remembered as coach tasks', () => {
    for (const text of [plan, skill]) {
      expect(text).toMatch(/Move it at once/);
      expect(text).toMatch(/Confirm first/);
      expect(text).toContain('condition "athlete confirms"');
      expect(text).toContain('<why, from the note> (from coach_notes; decided before <migration date>)');
      expect(text).toMatch(/"agreed <date>" only when the note gives that date/);
      expect(text).not.toContain('athlete agreed <date>');
      expect(text).toMatch(/`?due_on`? about a week out/);
      expect(text).toMatch(/if no, close it with that outcome/);
      expect(text).toMatch(/GTG `?reps_per_set`?/);
      expect(text).toMatch(/rephrase it so it no longer matches/);
    }
    expect(SERVER_INSTRUCTIONS).toContain('condition "athlete confirms"');
    expect(SERVER_INSTRUCTIONS).toMatch(/already made counts as confirmed/);
    expect(SERVER_INSTRUCTIONS).toMatch(/close the task with the outcome when the athlete answers/);
  });

  it('a proposal task is never carried out unconfirmed: when due it is raised and its due date moves on', () => {
    const step1 = plan.slice(plan.indexOf('1. Call get_training_state'), plan.indexOf('2. Call get_planned_workouts'));
    const section4 = skill.slice(skill.indexOf('## 4. Decide today'), skill.indexOf('## 5.'));
    for (const text of [step1, section4]) {
      expect(text).toMatch(/condition "athlete confirms" is a proposal: never make that change yourself/);
      expect(text).toMatch(/move its `?due_on`? about a week on/);
    }
  });

  it('tables agree on GTG and recovery speed; progressions come from skill ladders first', () => {
    for (const text of [plan, skill]) {
      expect(text).toMatch(/reps_per_set: confirm first/);
      expect(text).toContain('set_muscle_override');
    }
    expect(skill).toContain('skill goals and their ladders first, then the coach notes');
    expect(skill.length).toBeLessThanOrEqual(21_500);
  });

  it('the plan table agrees with the skill table, and both keep preferences.notes to the athlete\'s words', () => {
    for (const text of [plan, skill]) {
      for (const home of ['update_gtg_program', 'training_status', 'preferences.notes', 'set_skill_goals']) expect(text).toContain(home);
    }
    expect(SERVER_INSTRUCTIONS).toMatch(/preferences\.notes holds the athlete's own words only/);
  });

  it('the output has a line for a pending proposal or question', () => {
    expect(skill).toMatch(/4\. A pending proposal or question \(one line\)/);
    expect(plan).toMatch(/one line for a pending proposal or question/);
  });

  it('the cron example runs the routine prompt', () => {
    expect(claudeSetup).toContain(`claude -p "${ROUTINE_PROMPT}"`);
  });
});

describe('tool descriptions point at structured homes', () => {
  it('plan times come from the weekly schedule, not coach notes; preferences.notes is the athlete\'s words', async () => {
    const client = await setup();
    const { tools } = await client.listTools();
    const describe = (name: string) => JSON.stringify(tools.find((t) => t.name === name));
    for (const name of ['create_planned_workout', 'update_planned_workout']) {
      expect(describe(name)).toContain('the weekly schedule, start_time_suggestion, or what they told you');
      expect(describe(name)).not.toContain('coach notes, preferences');
    }
    expect(describe('set_weekly_schedule')).toContain('Confirm the week with the athlete before changing it');
    const prefs = describe('set_training_preferences');
    expect(prefs).toMatch(/notes \(the athlete's own words only/);
    expect(prefs).not.toMatch(/Overrides generic planning rules/);
    expect(prefs).not.toMatch(/injuries, schedule, likes/);
  });
});

describe('equipment-fit searches and proposal tasks', () => {
  it('the morning plan searches by the day\'s equipment profile, and the instructions say equipment_profile counts alternatives', () => {
    const plan = buildMorningPlanPrompt('2026-10-08', '2026-10-14', true);
    expect(plan).toContain("search_exercises(muscle=…, equipment_profile=<today's profile id>)");
    expect(plan).not.toContain('search_exercises(muscle=…, equipment=…)');
    expect(SERVER_INSTRUCTIONS).toContain('search_exercises counts equipment_alternatives with equipment_profile');
  });

  it('upsert_coach_task says a proposal is an open task that is never carried out unconfirmed', async () => {
    const client = await setup();
    const { tools } = await client.listTools();
    const description = tools.find((t) => t.name === 'upsert_coach_task')!.description!;
    expect(description).toContain('A proposal is an open task with condition "athlete confirms"');
    expect(description).toMatch(/never carried out unconfirmed/);
    expect(description).toMatch(/close it with the outcome when the athlete answers/);
  });
});
