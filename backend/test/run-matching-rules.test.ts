// Run matching: the ±3 h window and nearest pairs, mark done, guarded match writes and re-match dates
// (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3.5).
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { addDays } from '../src/lib/zoned';
import { applyRunMatches, assignRuns, planRunMatches, reconcileRunMatches } from '../src/plans/run-matching';
import { updatePlannedWorkout } from '../src/plans/service';
import { insertActivity } from './health-helpers';
import { acts, DATE, plan, plans, push, run, runPlan, setup, stamp, templateDoc, type Row } from './plan-sync-helpers';

const H = 3600_000;

describe('matching window and nearest pairs (spec 3.5)', () => {
  it('pairs globally nearest first, and a timed plan only takes a run within 3 h of its start', () => {
    // In start order, the 09:40 run would take the 10:00 plan and leave the 10:00 run the 09:00 plan.
    const twoPlans = [
      { id: 'p9', at: 9 * H, createdAt: '2026-01-01T00:00:01Z', timed: true },
      { id: 'p10', at: 10 * H, createdAt: '2026-01-01T00:00:02Z', timed: true },
    ];
    expect(assignRuns(twoPlans, [{ id: 'x', startedAt: 9 * H + 40 * 60_000 }, { id: 'y', startedAt: 10 * H }]))
      .toEqual(new Map([['y', 'p10'], ['x', 'p9']]));
    // One evening plan: the morning shakeout is outside the window, the evening run takes it.
    const evening = [{ id: 'p18', at: 18 * H, createdAt: '2026-01-01T00:00:01Z', timed: true }];
    expect(assignRuns(evening, [{ id: 'am', startedAt: 7 * H }, { id: 'pm', startedAt: 18 * H + 5 * 60_000 }])).toEqual(new Map([['pm', 'p18']]));
    expect(assignRuns(evening, [{ id: 'am', startedAt: 7 * H }])).toEqual(new Map());
    expect(assignRuns(evening, [{ id: 'edge', startedAt: 15 * H }])).toEqual(new Map([['edge', 'p18']]));
    expect(assignRuns(evening, [{ id: 'out', startedAt: 15 * H - 1 }])).toEqual(new Map());
    // An untimed plan (noon) takes a run at any time of its day.
    expect(assignRuns([{ id: 'u', at: 12 * H, createdAt: '2026-01-01T00:00:01Z', timed: false }], [{ id: 'late', startedAt: 22 * H }]))
      .toEqual(new Map([['late', 'u']]));
    // Equal distance: the earlier-created plan first, then the earlier activity.
    const twins = [
      { id: 'b', at: 12 * H, createdAt: '2026-01-01T00:00:02Z', timed: true },
      { id: 'a', at: 12 * H, createdAt: '2026-01-01T00:00:01Z', timed: true },
    ];
    expect(assignRuns(twins, [{ id: 'r2', startedAt: 13 * H }, { id: 'r1', startedAt: 11 * H }])).toEqual(new Map([['r1', 'a'], ['r2', 'b']]));
  });

  const shakeout = `${DATE}T07:00:00.000Z`;
  const intervals = `${DATE}T18:05:00.000Z`;
  const intervalsPlan = (id: string) => runPlan(id, { name: 'Intervals', start_time: '18:00', doc: { v: 1, type: 'intervals', description: '6 x 800 m' } });

  it('gives an 18:00 intervals plan the 18:05 run, not the 07:00 shakeout, when both arrive in one push', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    await push(accessToken, plans(intervalsPlan(p)));
    const am = uuidv7();
    const pm = uuidv7();
    await push(accessToken, acts(run(am, shakeout), run(pm, intervals)));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: pm });
  });

  it('leaves the plan alone for the shakeout, then matches the intervals run (separate pushes, shakeout first)', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    await push(accessToken, plans(intervalsPlan(p)));
    await push(accessToken, acts(run(uuidv7(), shakeout)));
    expect(await plan(p)).toMatchObject({ status: 'planned', activity_id: null });
    const pm = uuidv7();
    await push(accessToken, acts(run(pm, intervals)));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: pm });
  });

  it('keeps the intervals match when the shakeout arrives later (separate pushes, intervals first)', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    await push(accessToken, plans(intervalsPlan(p)));
    const pm = uuidv7();
    await push(accessToken, acts(run(pm, intervals)));
    await push(accessToken, acts(run(uuidv7(), shakeout)));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: pm });
  });

  it('picks the intervals run when the plan arrives after both runs', async () => {
    const { accessToken } = await setup();
    const pm = uuidv7();
    await push(accessToken, acts(run(uuidv7(), shakeout)));
    await push(accessToken, acts(run(pm, intervals)));
    const p = uuidv7();
    await push(accessToken, plans(intervalsPlan(p)));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: pm });
  });
});

describe('mark done keeps auto-linking (spec 3.5)', () => {
  it('attaches a later run to a plan marked done without a run (match_locked 0), and keeps it done', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const row = runPlan(p, { start_time: '07:00' });
    await push(accessToken, plans(row));
    await push(accessToken, plans({ ...row, updated_at: stamp(), status: 'done', match_locked: 0, activity_id: null }));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: null, match_locked: 0 });
    const a = uuidv7();
    const body = await push(accessToken, acts(run(a, `${DATE}T07:20:00.000Z`)));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: a, match_locked: 0 });
    expect(body.changes.find((c) => c.table === 'planned_workouts' && c.row.id === p)?.row).toMatchObject({ status: 'done', activity_id: a });
  });

  it('attaches a run already imported when the plan is marked done, within the window only', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const row = runPlan(p, { start_time: '18:00', match_locked: 1 });
    await push(accessToken, plans(row));
    const near = uuidv7();
    await push(accessToken, acts(run(uuidv7(), `${DATE}T07:00:00.000Z`), run(near, `${DATE}T17:30:00.000Z`)));
    expect(await plan(p)).toMatchObject({ status: 'planned', activity_id: null });
    await push(accessToken, plans({ ...row, updated_at: stamp(), status: 'done', match_locked: 0 }));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: near, match_locked: 0 });
  });

  it('leaves a locked done plan and an unlinked plan alone', async () => {
    const { accessToken } = await setup();
    const done = uuidv7();
    const unlinked = uuidv7();
    await push(accessToken, plans(runPlan(done, { status: 'done', match_locked: 1 }), runPlan(unlinked, { status: 'planned', match_locked: 1 })));
    await push(accessToken, acts(run(uuidv7(), `${DATE}T07:00:00.000Z`), run(uuidv7(), `${DATE}T08:00:00.000Z`)));
    expect(await plan(done)).toMatchObject({ status: 'done', activity_id: null, match_locked: 1 });
    expect(await plan(unlinked)).toMatchObject({ status: 'planned', activity_id: null, match_locked: 1 });
  });
});

describe('guarded match writes (spec 3.5)', () => {
  async function seedPlanAndRun() {
    const u = await setup();
    const p = uuidv7();
    await push(u.accessToken, plans(runPlan(p, { start_time: '07:00' })));
    const a = uuidv7();
    // Inserted directly, so nothing has matched it yet.
    await insertActivity(u.userId, { id: a, type: 'run', started_at: `${DATE}T07:05:00.000Z`, ended_at: `${DATE}T07:45:00.000Z`, distance_m: 8000 });
    return { ...u, p, a };
  }

  async function matchRead() {
    const s = await seedPlanAndRun();
    const changes = await planRunMatches(env.DB, s.userId, [DATE]);
    expect(changes).toEqual([expect.objectContaining({ id: s.p, activityId: s.a })]);
    return { ...s, changes };
  }

  it('does not match a plan that was skipped, deleted, locked or moved after matching read it', async () => {
    const races: [string, Row][] = [
      ["status = 'skipped'", { status: 'skipped', activity_id: null, match_locked: 0 }],
      ["deleted_at = '2026-10-01T00:00:00.000Z'", { status: 'planned', activity_id: null, match_locked: 0 }],
      ['match_locked = 1', { status: 'planned', activity_id: null, match_locked: 1 }],
      ["date = '2026-10-02'", { status: 'planned', activity_id: null, match_locked: 0 }],
    ];
    for (const [set, expected] of races) {
      const s = await matchRead();
      await env.DB.prepare(`UPDATE planned_workouts SET ${set} WHERE id = ?`).bind(s.p).run();
      expect(await applyRunMatches(env.DB, s.userId, s.changes), set).toBe(0);
      expect(await plan(s.p), set).toMatchObject(expected);
    }
  });

  it('does not overwrite a link the user made after matching read the plan', async () => {
    const s = await matchRead();
    const b = uuidv7();
    await env.DB.prepare("UPDATE planned_workouts SET activity_id = ?, match_locked = 1, status = 'done' WHERE id = ?").bind(b, s.p).run();
    expect(await applyRunMatches(env.DB, s.userId, s.changes)).toBe(0);
    expect(await plan(s.p)).toMatchObject({ activity_id: b, match_locked: 1 });
  });

  it('does not unmatch a plan the user linked by hand after matching read it', async () => {
    const s = await seedPlanAndRun();
    expect(await reconcileRunMatches(env.DB, s.userId, [DATE])).toBe(1);
    expect(await plan(s.p)).toMatchObject({ activity_id: s.a, status: 'done' });
    await env.DB.prepare('UPDATE activities SET deleted_at = ? WHERE id = ?').bind('2026-10-01T09:00:00.000Z', s.a).run();
    const changes = await planRunMatches(env.DB, s.userId, [DATE]);
    expect(changes).toEqual([expect.objectContaining({ id: s.p, activityId: null })]);
    const b = uuidv7();
    await env.DB.prepare('UPDATE planned_workouts SET activity_id = ?, match_locked = 1 WHERE id = ?').bind(b, s.p).run();
    expect(await applyRunMatches(env.DB, s.userId, changes)).toBe(0);
    expect(await plan(s.p)).toMatchObject({ activity_id: b, match_locked: 1, status: 'done' });
  });
});

describe('re-match dates (spec 3.5)', () => {
  it('reconciles every date it is given, not just the first 400', async () => {
    const s = await setup();
    const day = '2027-12-31';
    const a = uuidv7();
    const p = uuidv7();
    await push(s.accessToken, acts(run(a, `${day}T07:00:00.000Z`)));
    await push(s.accessToken, plans(runPlan(p, { date: day, match_locked: 1 })));
    await env.DB.prepare('UPDATE planned_workouts SET match_locked = 0 WHERE id = ?').bind(p).run();
    const days = Array.from({ length: 450 }, (_, i) => addDays('2026-01-01', i));
    expect(await reconcileRunMatches(env.DB, s.userId, [...days, day])).toBe(1);
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: a });
  });

  it("re-matches a plan's old date when Claude moves it or changes its kind", async () => {
    const changes = [{ date: '2026-10-02' }, { kind: 'strength' as const, name: 'Push A', doc: templateDoc }];
    for (const change of changes) {
      const s = await setup();
      const a = uuidv7();
      const holder = uuidv7();
      const waiting = uuidv7();
      await push(s.accessToken, acts(run(a, `${DATE}T07:00:00.000Z`)));
      // The holder has the run while still planned (an unlocked link), so the waiting plan has no run to take.
      await push(s.accessToken, plans(runPlan(holder, { activity_id: a, status: 'planned' }), runPlan(waiting)));
      expect(await plan(waiting)).toMatchObject({ activity_id: null });
      await updatePlannedWorkout(env.DB, s.userId, { id: holder, ...change } as Parameters<typeof updatePlannedWorkout>[2], Date.now());
      expect(await plan(holder), JSON.stringify(change)).toMatchObject({ activity_id: null });
      expect(await plan(waiting), JSON.stringify(change)).toMatchObject({ status: 'done', activity_id: a });
    }
  });
});
