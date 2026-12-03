import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { deleteLimitation, listLimitations, upsertLimitation } from '../src/coach/limitations';
import { todayLocal } from '../src/coach/today';
import { deleteCoachTask, listOpenCoachTasks, upsertCoachTask } from '../src/coach/tasks';
import { limitationRule } from '../src/engine/limitation-rule';
import { dropSuppressed, PLAN_RULES, validatePlan, type PlanExercise } from '../src/engine/validate-plan';
import { SUPPRESSIBLE_CODES } from '../src/shared/exercise-settings';
import type { StoredLimitation } from '../src/shared/coach';
import type { TemplateDoc } from '../src/shared/template-doc';
import { T0, makeInput } from './engine-gtg-fixtures';
import { api, authed, createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';
import { seedTestExercises, setUserSettings } from './m4-fixtures';

const NOW = () => Date.now();
const TODAY = () => new Date().toISOString().slice(0, 10); // the tests' timezone is UTC
const plusDays = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);

const lib = new Map<string, PlanExercise>([
  ['deadlift', { id: 'deadlift', name: 'Deadlift', equipment: ['barbell'], muscles: [{ muscle_id: 'lower_back', role: 'primary' }, { muscle_id: 'hamstrings', role: 'primary' }], straightArm: false }],
  ['curl', { id: 'curl', name: 'Curl', equipment: ['dumbbell'], muscles: [{ muscle_id: 'biceps', role: 'primary' }], straightArm: false }],
  ['hamstring-stretch', { id: 'hamstring-stretch', name: 'Hamstring Stretch', category: 'stretch', equipment: [], muscles: [{ muscle_id: 'hamstrings', role: 'primary' }], straightArm: false }],
  ['row', { id: 'row', name: 'Barbell Row', equipment: ['barbell'], muscles: [{ muscle_id: 'lats', role: 'primary' }, { muscle_id: 'lower_back', role: 'secondary' }], straightArm: false }],
]);
const docOf = (...ids: string[]): TemplateDoc => ({
  v: 1,
  blocks: [{ kind: 'main', items: ids.map((exercise_id) => ({ exercise_id, sets: [{ type: 'normal' as const, reps_min: 5 }] })) }],
});
const lowerBack = (over: Partial<StoredLimitation> = {}): StoredLimitation => ({
  id: 'lim-1', area: 'Lower back', muscle_ids: ['lower_back'], exercise_ids: [], status: 'active',
  rule: 'No spinal loading above RPE 7', started_on: '2026-09-20', resolved_on: null, ...over,
});
const validate = (doc: TemplateDoc, limitations: StoredLimitation[] | undefined) => validatePlan({
  engine: makeInput(), exercises: lib, profile: null, plan: { id: 'candidate', doc, at: T0 + 86_400_000 },
  earlierPlans: [], timezone: 'UTC', limitations,
});

describe('the limitation plan rule', () => {
  it('an active lower-back limitation warns on a deadlift and not on a curl', () => {
    const w = validate(docOf('deadlift', 'curl'), [lowerBack()]).filter((x) => x.code === 'limitation');
    expect(w).toEqual([{
      code: 'limitation', exercise_id: 'deadlift',
      message: 'Deadlift conflicts with the active limitation Lower back: No spinal loading above RPE 7',
    }]);
  });

  it('matches a listed exercise whatever its muscles, and warns once per exercise and limitation', () => {
    const w = validate(docOf('curl', 'curl'), [lowerBack({ muscle_ids: [], exercise_ids: ['curl'], area: 'Elbow', rule: 'No curls' })]);
    expect(w.filter((x) => x.code === 'limitation').map((x) => x.exercise_id)).toEqual(['curl']);
  });

  it('only a primary muscle meets a limitation muscle', () => {
    expect(validate(docOf('row'), [lowerBack()]).filter((x) => x.code === 'limitation')).toEqual([]);
  });

  it('a stretch of the limited muscle does not warn unless it is listed in exercise_ids', () => {
    const hamstrings = lowerBack({ area: 'Hamstring', muscle_ids: ['hamstrings'], rule: 'No loaded hinging' });
    expect(validate(docOf('hamstring-stretch'), [hamstrings]).filter((x) => x.code === 'limitation')).toEqual([]);
    const listed = validate(docOf('hamstring-stretch'), [{ ...hamstrings, exercise_ids: ['hamstring-stretch'] }]).filter((x) => x.code === 'limitation');
    expect(listed).toEqual([{
      code: 'limitation', exercise_id: 'hamstring-stretch',
      message: 'Hamstring Stretch conflicts with the active limitation Hamstring: No loaded hinging',
    }]);
  });

  it('a watch limitation does not warn', () => {
    expect(validate(docOf('deadlift'), [lowerBack({ status: 'watch' })]).filter((x) => x.code === 'limitation')).toEqual([]);
    expect(validate(docOf('deadlift'), [lowerBack({ status: 'resolved' })]).filter((x) => x.code === 'limitation')).toEqual([]);
    expect(validate(docOf('deadlift'), undefined).filter((x) => x.code === 'limitation')).toEqual([]);
  });

  it('is in PLAN_RULES, and the warning is never suppressible', () => {
    expect(PLAN_RULES).toContain(limitationRule);
    expect(SUPPRESSIBLE_CODES as readonly string[]).not.toContain('limitation');
    const warning = { code: 'limitation' as const, exercise_id: 'deadlift', message: 'x' };
    const settings = new Map([['deadlift', {
      exerciseId: 'deadlift', repsMin: null, repsMax: null, loadIncrementKg: null, ignoreNextTarget: false,
      suppressWarnings: ['limitation'] as unknown as never[], preference: null, maxTestIntervalDays: null, reason: 'x',
    }]]);
    expect(dropSuppressed([warning], settings)).toEqual([warning]);
  });
});

describe('limitations', () => {
  it('creates, merges an update, hides resolved ones by default and deletes', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC' });
    const ex = await seedTestExercises(userId);
    const made = await upsertLimitation(env.DB, userId, {
      area: 'Shoulder', muscle_ids: ['front_delts'], exercise_ids: [ex.bench], status: 'active', rule: 'No overhead pressing',
    }, NOW());
    expect(made).toMatchObject({ area: 'Shoulder', muscle_ids: ['front_delts'], exercise_ids: [ex.bench], status: 'active', started_on: TODAY(), resolved_on: null });

    const changed = await upsertLimitation(env.DB, userId, { id: made.id, status: 'resolved' }, NOW());
    expect(changed).toMatchObject({ id: made.id, area: 'Shoulder', rule: 'No overhead pressing', status: 'resolved', resolved_on: TODAY() });
    expect(await listLimitations(env.DB, userId, { includeResolved: false })).toEqual([]);
    expect((await listLimitations(env.DB, userId, { includeResolved: true })).map((l) => l.id)).toEqual([made.id]);

    // resolved_on cannot precede started_on, and is cleared when the status is active or watch.
    await expect(upsertLimitation(env.DB, userId, { id: made.id, started_on: '2026-09-20', resolved_on: '2026-09-19' }, NOW())).rejects.toMatchObject({ status: 400, code: 'bad_request' });
    await expect(upsertLimitation(env.DB, userId, { area: 'Hip', status: 'resolved', rule: 'r', started_on: '2026-09-20', resolved_on: '2026-09-19' }, NOW())).rejects.toThrow(/before started_on/);
    const reopened = await upsertLimitation(env.DB, userId, { id: made.id, status: 'active', resolved_on: '2026-10-01' }, NOW());
    expect(reopened).toMatchObject({ status: 'active', resolved_on: null });
    const watched = await upsertLimitation(env.DB, userId, { area: 'Neck', status: 'watch', rule: 'r', resolved_on: '2026-10-01' }, NOW());
    expect(watched.resolved_on).toBeNull();
    await upsertLimitation(env.DB, userId, { id: made.id, status: 'resolved', resolved_on: TODAY() }, NOW());
    await deleteLimitation(env.DB, userId, watched.id);

    await expect(upsertLimitation(env.DB, userId, { id: made.id, rule: 'x'.repeat(301) }, NOW())).rejects.toThrow(/rule/);
    await expect(upsertLimitation(env.DB, userId, { area: 'Knee', status: 'active' }, NOW())).rejects.toThrow(/rule/);
    await expect(upsertLimitation(env.DB, userId, { area: 'Knee', status: 'active', rule: 'r', muscle_ids: ['no_such_muscle'] }, NOW())).rejects.toThrow(/no_such_muscle/);
    await expect(upsertLimitation(env.DB, userId, { area: 'Knee', status: 'active', rule: 'r', exercise_ids: ['no-such-exercise'] }, NOW())).rejects.toThrow(/no-such-exercise/);

    await deleteLimitation(env.DB, userId, made.id);
    expect(await listLimitations(env.DB, userId, { includeResolved: true })).toEqual([]);
    await expect(deleteLimitation(env.DB, userId, made.id)).rejects.toThrow(/not found/);
  });

  it("never touches another account's limitation", async () => {
    const a = await createTestUser(env);
    const b = await createTestUser(env);
    const made = await upsertLimitation(env.DB, a.userId, { area: 'Knee', status: 'watch', rule: 'Easy on stairs' }, NOW());
    await expect(upsertLimitation(env.DB, b.userId, { id: made.id, status: 'active' }, NOW())).rejects.toThrow(/not found/);
    await expect(deleteLimitation(env.DB, b.userId, made.id)).rejects.toThrow(/not found/);
    expect(await listLimitations(env.DB, b.userId, { includeResolved: true })).toEqual([]);
  });
});

describe('coach tasks', () => {
  it('a task due today is due: true and listed first', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC' });
    const later = await upsertCoachTask(env.DB, userId, { title: 'Re-test squat', due_on: plusDays(3) }, NOW());
    const cond = await upsertCoachTask(env.DB, userId, { title: 'Add a run', condition: 'When the knee is pain-free for a week' }, NOW());
    const overdue = await upsertCoachTask(env.DB, userId, { title: 'Review deload', due_on: plusDays(-2) }, NOW());
    const today = await upsertCoachTask(env.DB, userId, { title: 'Check in on sleep', due_on: TODAY() }, NOW());

    const open = await listOpenCoachTasks(env.DB, userId, TODAY());
    expect(open.map((t) => [t.id, t.due])).toEqual([[overdue.id, true], [today.id, true], [later.id, false], [cond.id, false]]);
  });

  it('due follows the athlete\'s local date, not the UTC date', async () => {
    const { userId } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'Pacific/Auckland' });
    // 18:00 UTC on 20 Oct is 07:00 on 21 Oct in Auckland (UTC+13).
    const at = Date.parse('2026-10-20T18:00:00.000Z');
    const today = await todayLocal(env.DB, userId, at);
    expect(today).toBe('2026-10-21');
    const dueLocal = await upsertCoachTask(env.DB, userId, { title: 'Due in Auckland today', due_on: '2026-10-21' }, at);
    const tomorrow = await upsertCoachTask(env.DB, userId, { title: 'Tomorrow', due_on: '2026-10-22' }, at);
    expect((await listOpenCoachTasks(env.DB, userId, today)).map((t) => [t.id, t.due])).toEqual([[dueLocal.id, true], [tomorrow.id, false]]);
    // Read as the UTC date it would not be due yet: the zone matters.
    expect((await listOpenCoachTasks(env.DB, userId, '2026-10-20')).map((t) => t.due)).toEqual([false, false]);
  });

  it('a task needs due_on or condition', async () => {
    const { userId } = await createTestUser(env);
    await expect(upsertCoachTask(env.DB, userId, { title: 'Think about it' }, NOW())).rejects.toThrow(/due_on, a condition, or both/);
    await expect(upsertCoachTask(env.DB, userId, { due_on: TODAY() }, NOW())).rejects.toThrow(/title/);
    await expect(upsertCoachTask(env.DB, userId, { title: 'x'.repeat(201), due_on: TODAY() }, NOW())).rejects.toThrow(/title/);
  });

  it('marking done keeps the fields, records the outcome and drops it from the open list', async () => {
    const { userId } = await createTestUser(env);
    const made = await upsertCoachTask(env.DB, userId, { title: 'Re-test squat', due_on: TODAY() }, NOW());
    const done = await upsertCoachTask(env.DB, userId, { id: made.id, status: 'done', outcome: 'Squat e1RM up 5 kg' }, NOW());
    expect(done).toMatchObject({ id: made.id, title: 'Re-test squat', due_on: TODAY(), status: 'done', outcome: 'Squat e1RM up 5 kg' });
    expect(done.done_at).toMatch(/^\d{4}-\d{2}-\d{2}T/);
    expect(await listOpenCoachTasks(env.DB, userId, TODAY())).toEqual([]);

    await deleteCoachTask(env.DB, userId, made.id);
    await expect(deleteCoachTask(env.DB, userId, made.id)).rejects.toThrow(/not found/);
    const other = await createTestUser(env);
    const theirs = await upsertCoachTask(env.DB, other.userId, { title: 'Theirs', due_on: TODAY() }, NOW());
    await expect(upsertCoachTask(env.DB, userId, { id: theirs.id, status: 'dropped' }, NOW())).rejects.toThrow(/not found/);
  });
});

describe('coach structure tools', () => {
  async function setup() {
    const u = await createTestUser(env);
    await setUserSettings(u.userId, { timezone: 'UTC' });
    return { ...u, client: await connectDirect(u.userId) };
  }
  type State = { limitations: { id: string; status: string }[]; coach_tasks: { id: string; due: boolean }[] };

  it('resolved limitations are left out of training state', async () => {
    const { client } = await setup();
    const active = (await callJson<{ limitation: { id: string } }>(client, 'upsert_limitation', { area: 'Lower back', muscle_ids: ['lower_back'], status: 'active', rule: 'No heavy hinging' })).limitation;
    const watch = (await callJson<{ limitation: { id: string } }>(client, 'upsert_limitation', { area: 'Wrist', status: 'watch', rule: 'Use straps for pulling' })).limitation;
    const resolved = (await callJson<{ limitation: { id: string } }>(client, 'upsert_limitation', { area: 'Ankle', status: 'resolved', rule: 'Cleared' })).limitation;
    const state = await callJson<State>(client, 'get_training_state');
    expect(state.limitations.map((l) => l.id).sort()).toEqual([active.id, watch.id].sort());
    expect(state.limitations.map((l) => l.id)).not.toContain(resolved.id);
    await callJson(client, 'delete_limitation', { id: active.id });
    expect((await callJson<State>(client, 'get_training_state')).limitations.map((l) => l.id)).toEqual([watch.id]);
  });

  it('training state lists open coach tasks, due first', async () => {
    const { client } = await setup();
    const later = (await callJson<{ coach_task: { id: string } }>(client, 'upsert_coach_task', { title: 'Later', due_on: plusDays(5) })).coach_task;
    const now = (await callJson<{ coach_task: { id: string } }>(client, 'upsert_coach_task', { title: 'Now', due_on: TODAY() })).coach_task;
    const closed = (await callJson<{ coach_task: { id: string } }>(client, 'upsert_coach_task', { title: 'Closed', due_on: TODAY() })).coach_task;
    await callJson(client, 'upsert_coach_task', { id: closed.id, status: 'done', outcome: 'Done' });
    expect((await callJson<State>(client, 'get_training_state')).coach_tasks.map((t) => [t.id, t.due])).toEqual([[now.id, true], [later.id, false]]);
    await callJson(client, 'delete_coach_task', { id: later.id });
    expect((await callJson<State>(client, 'get_training_state')).coach_tasks.map((t) => t.id)).toEqual([now.id]);
  });

  it('reports a task without due_on or condition as a tool error, and registers the four tools', async () => {
    const { client } = await setup();
    expect(await callError(client, 'upsert_coach_task', { title: 'Vague' })).toMatch(/due_on, a condition, or both/);
    expect(await callError(client, 'delete_limitation', { id: 'nope' })).toMatch(/not found/);
    const { tools } = await client.listTools();
    for (const n of ['upsert_limitation', 'delete_limitation', 'upsert_coach_task', 'delete_coach_task']) {
      expect(tools.map((t) => t.name)).toContain(n);
    }
    for (const t of tools.filter((x) => x.name === 'delete_limitation' || x.name === 'delete_coach_task')) expect(t.annotations?.destructiveHint).toBe(true);
  });

  it('a plan with a listed exercise is validated with the active limitation', async () => {
    const { client, userId } = await setup();
    const ex = await seedTestExercises(userId);
    await callJson(client, 'upsert_limitation', { area: 'Shoulder', exercise_ids: [ex.bench], status: 'active', rule: 'No flat pressing' });
    const planned = await callJson<{ warnings: { code: string; exercise_id?: string; message: string }[] }>(client, 'create_planned_workout', {
      date: plusDays(3), name: 'Push A', rationale: 'Pressing day', doc: { v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: ex.bench, sets: [{ type: 'normal', reps_min: 5, weight_kg: 60 }] }] }] },
    });
    expect(planned.warnings.filter((w) => w.code === 'limitation')).toEqual([
      expect.objectContaining({ exercise_id: ex.bench, message: expect.stringContaining('conflicts with the active limitation Shoulder: No flat pressing') }),
    ]);
  });
});

describe('GET /v1/coach', () => {
  it('returns all four', async () => {
    const { userId, accessToken } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC', preferences: { coach_notes: 'Trains early. Prefers heavy singles.' } });
    const lim = await upsertLimitation(env.DB, userId, { area: 'Knee', status: 'active', rule: 'No deep squats' }, NOW());
    await upsertLimitation(env.DB, userId, { area: 'Ankle', status: 'resolved', rule: 'Cleared' }, NOW());
    const task = await upsertCoachTask(env.DB, userId, { title: 'Re-test', due_on: TODAY() }, NOW());
    await upsertCoachTask(env.DB, userId, { title: 'Closed', due_on: TODAY(), status: 'done' }, NOW());
    const client = await connectDirect(userId);
    await callJson(client, 'set_weekly_schedule', { days: [{ weekday: 1, sessions: [{ kind: 'rest' }] }] });

    const res = await authed(api, accessToken)('/v1/coach');
    expect(res.status).toBe(200);
    expect(res.headers.get('cache-control')).toBe('no-store');
    expect(await res.json()).toEqual({
      weekly_schedule: { days: [{ weekday: 1, sessions: [{ kind: 'rest' }] }] },
      limitations: [expect.objectContaining({ id: lim.id, area: 'Knee', status: 'active' })],
      coach_tasks: [expect.objectContaining({ id: task.id, title: 'Re-test', due: true })],
      coach_notes: 'Trains early. Prefers heavy singles.',
    });
  });

  it('marks a limitation untouched for a week as due a check-in, and a check-in clears it', async () => {
    const { userId, accessToken } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC' });
    const fresh = await upsertLimitation(env.DB, userId, { area: 'Wrist', status: 'watch', rule: 'Easy on push-ups' }, NOW());
    const old = await upsertLimitation(env.DB, userId, { area: 'Knee', status: 'active', rule: 'No deep squats' }, NOW());
    const stale = new Date(Date.now() - 8 * 86_400_000).toISOString();
    await env.DB.prepare('UPDATE limitations SET updated_at = ? WHERE id = ?').bind(stale, old.id).run();
    const fetchDue = async () => {
      const body = (await (await authed(api, accessToken)('/v1/coach')).json()) as { limitations: { id: string; check_in_due: boolean }[] };
      return Object.fromEntries(body.limitations.map((l) => [l.id, l.check_in_due]));
    };
    expect(await fetchDue()).toEqual({ [fresh.id]: false, [old.id]: true });

    const post = (id: string, body: unknown) => authed(api, accessToken)(`/v1/coach/limitations/${id}/check-in`, {
      method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
    });
    const res = await post(old.id, { status: 'watch' });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ limitation: expect.objectContaining({ id: old.id, status: 'watch' }) });
    expect(await fetchDue()).toEqual({ [fresh.id]: false, [old.id]: false });

    expect((await post(old.id, { status: 'resolved' })).status).toBe(200);
    expect(Object.keys(await fetchDue())).toEqual([fresh.id]);
    expect((await post(old.id, { status: 'bogus' })).status).toBe(400);
    expect((await post('nope', { status: 'active' })).status).toBe(404);
  });

  it('answers empty lists and null notes for a new account, and 401 without a token', async () => {
    const { userId, accessToken } = await createTestUser(env);
    await setUserSettings(userId, { timezone: 'UTC' });
    const body = await (await authed(api, accessToken)('/v1/coach')).json();
    expect(body).toEqual({ weekly_schedule: { days: [] }, limitations: [], coach_tasks: [], coach_notes: null });
    expect((await api('/v1/coach')).status).toBe(401);
  });
});
