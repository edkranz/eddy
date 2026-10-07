// Plan pushes: links to an activity in the same push, rest exclusivity and old clients
// (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.1, §3.4, §6).
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { createPlannedWorkout } from '../src/plans/service';
import { RestDoc, RunDoc } from '../src/shared/plan-docs';
import { acts, DATE, legacy, plan, plans, push, run, runPlan, setup, stamp, strengthPlan, templateDoc, type Row } from './plan-sync-helpers';


describe('links to an activity in the same push (spec 6)', () => {
  it('accepts a plan linked to a run pushed with it, in either order, and keeps that link', async () => {
    for (const planFirst of [false, true]) {
      const { accessToken } = await setup();
      const a = uuidv7();
      const p = uuidv7();
      const planRows = plans(runPlan(p, { start_time: '07:00', activity_id: a, match_locked: 1, status: 'done' }));
      // The other run is nearer the plan's start, so auto-match would prefer it.
      const actRows = acts(run(a, `${DATE}T09:30:00.000Z`), run(uuidv7(), `${DATE}T07:00:00.000Z`));
      const body = await push(accessToken, planFirst ? [...planRows, ...actRows] : [...actRows, ...planRows]);
      expect(body.rejected, `planFirst=${planFirst}`).toEqual([]);
      expect(await plan(p)).toMatchObject({ status: 'done', activity_id: a, match_locked: 1 });
    }
  });

  it('still rejects a link to an activity in the same push that is not a run, not on the date or deleted', async () => {
    const { accessToken } = await setup();
    const cases: Row[] = [{ type: 'walk' }, { started_at: '2026-10-02T07:00:00.000Z', ended_at: '2026-10-02T07:40:00.000Z' }, { deleted_at: stamp() }];
    for (const extra of cases) {
      const a = uuidv7();
      const body = await push(accessToken, [...acts(run(a, `${DATE}T07:00:00.000Z`, extra)), ...plans(runPlan(uuidv7(), { activity_id: a, match_locked: 1, status: 'done' }))]);
      expect(body.rejected.map((r) => `${r.table}:${r.reason}`), JSON.stringify(extra)).toEqual(['planned_workouts:invalid_activity']);
    }
  });

  it("does not accept another user's activity id pushed again in the same push", async () => {
    const me = await setup();
    const other = await setup();
    const theirs = uuidv7();
    await push(other.accessToken, acts(run(theirs, `${DATE}T07:00:00.000Z`)));
    const body = await push(me.accessToken, [...acts(run(theirs, `${DATE}T07:00:00.000Z`)), ...plans(runPlan(uuidv7(), { activity_id: theirs, match_locked: 1, status: 'done' }))]);
    expect(body.rejected.map((r) => `${r.table}:${r.reason}`).sort()).toEqual(['activities:forbidden', 'planned_workouts:invalid_activity']);
  });
});

describe('rest exclusivity on sync (spec 3.4, 6)', () => {
  const writeRest = (userId: string, date = DATE) =>
    createPlannedWorkout(env.DB, userId, { date, kind: 'rest', rationale: 'Rest.' }, { createdBy: 'claude', now: Date.now() });

  it('rejects restoring a skipped or deleted plan onto a date Claude made a rest day, and new plans there', async () => {
    const s = await setup();
    const skipped = uuidv7();
    const deleted = uuidv7();
    const skippedRow = strengthPlan(skipped);
    const deletedRow = strengthPlan(deleted);
    await push(s.accessToken, plans(skippedRow, deletedRow));
    await push(s.accessToken, plans({ ...skippedRow, updated_at: stamp(), status: 'skipped' }, { ...deletedRow, updated_at: stamp(), deleted_at: stamp() }));
    await writeRest(s.userId);
    const body = await push(s.accessToken, plans({ ...skippedRow, updated_at: stamp(), status: 'planned' }, { ...deletedRow, updated_at: stamp(), deleted_at: null }));
    expect(body.rejected.map((r) => [r.id, r.reason])).toEqual([[skipped, 'rest_conflict'], [deleted, 'rest_conflict']]);
    expect(await plan(skipped)).toMatchObject({ status: 'skipped' });

    const fresh = await push(s.accessToken, plans(strengthPlan(uuidv7())));
    expect(fresh.rejected.map((r) => r.reason)).toEqual(['rest_conflict']);
    // A new rest plan on a date with a live session is rejected the same way.
    await push(s.accessToken, plans(strengthPlan(uuidv7(), { date: '2026-10-05' })));
    const restId = uuidv7();
    const rest = await push(s.accessToken, plans(runPlan(restId, { date: '2026-10-05', kind: 'rest', name: 'Rest', doc: { v: 1 } })));
    expect(rest.rejected.map((r) => [r.id, r.reason])).toEqual([[restId, 'rest_conflict']]);
  });

  it('accepts edits to plans that were already live, and a restore when the same push deletes the rest day', async () => {
    const s = await setup();
    const started = uuidv7();
    const row = strengthPlan(started, { status: 'skipped' });
    await push(s.accessToken, plans(row));
    await writeRest(s.userId);
    // Live alongside the rest day (e.g. written before this rule): the phone's edits still land.
    await env.DB.prepare("UPDATE planned_workouts SET status = 'started' WHERE id = ?").bind(started).run();
    expect((await push(s.accessToken, plans({ ...row, updated_at: stamp(), status: 'done' }))).rejected).toEqual([]);
    expect(await plan(started)).toMatchObject({ status: 'done' });

    const later = uuidv7();
    const laterRow = strengthPlan(later, { date: '2026-10-06', status: 'skipped' });
    await push(s.accessToken, plans(laterRow));
    const { planned_workout: rest } = await writeRest(s.userId, '2026-10-06');
    const body = await push(s.accessToken, plans(
      { id: rest.id, updated_at: '2099-01-01T00:00:00.000Z', deleted_at: '2099-01-01T00:00:00.000Z' },
      { ...laterRow, updated_at: stamp(), status: 'planned' },
    ));
    expect(body.rejected).toEqual([]);
    expect(await plan(later)).toMatchObject({ status: 'planned' });
  });
});

describe('old clients and run or rest plans (spec 3.1, 6)', () => {
  it('rejects a TemplateDoc for a stored rest plan when the row has no kind', async () => {
    const s = await setup();
    const id = uuidv7();
    const row = runPlan(id, { kind: 'rest', name: 'Rest', doc: { v: 1, note: 'Walk' } });
    await push(s.accessToken, plans(row));
    const body = await push(s.accessToken, plans({ ...legacy(row), updated_at: stamp(), doc: templateDoc }));
    expect(body.rejected.map((r) => r.reason)).toEqual(['invalid_doc']);
    expect(await env.DB.prepare('SELECT doc FROM planned_workouts WHERE id = ?').bind(id).first()).toEqual({ doc: JSON.stringify({ v: 1, note: 'Walk' }) });
  });

  it('rejects any change from a client below contract 4 to a stored run or rest plan', async () => {
    const s = await setup();
    const runId = uuidv7();
    const restId = uuidv7();
    const runRow = runPlan(runId);
    const restRow = runPlan(restId, { date: '2026-10-04', kind: 'rest', name: 'Rest', doc: { v: 1 } });
    await push(s.accessToken, plans(runRow, restRow));
    for (const contract of [3, null]) {
      const body = await push(s.accessToken, plans(
        { ...legacy(runRow), updated_at: stamp(), status: 'skipped', doc: undefined },
        { ...legacy(restRow), updated_at: stamp(), doc: templateDoc },
      ), contract);
      expect(body.rejected.map((r) => [r.id, r.reason]), String(contract)).toEqual([[runId, 'invalid_kind'], [restId, 'invalid_doc']]);
      const gone = await push(s.accessToken, plans({ ...legacy(runRow), updated_at: stamp(), deleted_at: stamp() }), contract);
      expect(gone.rejected.map((r) => r.reason)).toEqual(['invalid_kind']);
    }
    expect(await plan(runId)).toMatchObject({ status: 'planned' });
    expect(await env.DB.prepare('SELECT deleted_at FROM planned_workouts WHERE id = ?').bind(runId).first()).toEqual({ deleted_at: null });
    // Strength plans behave as before for old clients.
    const strengthRow = legacy(strengthPlan(uuidv7()));
    expect((await push(s.accessToken, plans(strengthRow), 3)).rejected).toEqual([]);
    expect((await push(s.accessToken, plans({ ...strengthRow, updated_at: stamp(), status: 'skipped' }), 3)).rejected).toEqual([]);
  });

  it('RunDoc and RestDoc reject unknown keys', () => {
    expect(RestDoc.safeParse(templateDoc).success).toBe(false);
    expect(RestDoc.safeParse({ v: 1, note: 'Walk' }).success).toBe(true);
    expect(RunDoc.safeParse({ v: 1, type: 'easy', distance_km: 5, blocks: [] }).success).toBe(false);
    expect(RunDoc.safeParse({ v: 1, type: 'easy', distance_km: 5 }).success).toBe(true);
  });
});
