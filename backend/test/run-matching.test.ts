import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { assignRuns } from '../src/plans/run-matching';
import { createTestUser } from './helpers';
import { apiFetch, setUserSettings } from './m4-fixtures';

type Row = Record<string, unknown>;
type SyncBody = { cursor: number; rejected: { table: string; id: string; reason: string }[]; changes: { table: string; row: Row }[] };

const DATE = '2026-10-01';
const T0 = '2026-09-30T20:00:00.000Z';
const runDoc = { v: 1, type: 'easy', distance_km: 8 };

let seq = 0;
/** Later each call, so a re-push of the same row wins last-writer-wins. */
function stamp(): string {
  seq += 1;
  return new Date(Date.parse(T0) + seq * 1000).toISOString();
}

function runPlan(id: string, extra: Row = {}): Row {
  const at = stamp();
  return {
    id, date: DATE, name: 'Easy run', status: 'planned', created_by: 'claude', rationale: null, equipment_profile_id: null,
    variant_group: null, doc: runDoc, engine_warnings: [], start_time: null, remind_before_min: null, kind: 'run',
    activity_id: null, match_locked: 0, created_at: at, updated_at: at, deleted_at: null, ...extra,
  };
}

function run(id: string, startedAt: string, extra: Row = {}): Row {
  const at = stamp();
  return {
    id, hk_uuid: `hk-${id}`, type: 'run', started_at: startedAt, ended_at: new Date(Date.parse(startedAt) + 40 * 60_000).toISOString(),
    distance_m: 8200, hr_avg: 150, hr_max: 170, ascent_m: null, descent_m: null, intensity_override: null, meta: null,
    created_at: at, updated_at: at, deleted_at: null, ...extra,
  };
}

async function push(token: string, changes: { table: string; row: Row }[], contract = 4): Promise<SyncBody> {
  const res = await apiFetch('/v1/sync', token, { method: 'POST', body: JSON.stringify({ cursor: 0, changes, contract }) });
  expect(res.status).toBe(200);
  return res.json<SyncBody>();
}
const plans = (...rows: Row[]) => rows.map((row) => ({ table: 'planned_workouts', row }));
const acts = (...rows: Row[]) => rows.map((row) => ({ table: 'activities', row }));

async function plan(id: string): Promise<{ status: string; activity_id: string | null; match_locked: number; updated_at: string }> {
  return (await env.DB.prepare('SELECT status, activity_id, match_locked, updated_at FROM planned_workouts WHERE id = ?').bind(id)
    .first<{ status: string; activity_id: string | null; match_locked: number; updated_at: string }>())!;
}

async function setup(timezone = 'UTC') {
  const u = await createTestUser(env);
  await setUserSettings(u.userId, { timezone, preferredTrainingTime: '07:00' });
  return u;
}

describe('assignRuns (spec 3.5 step 2)', () => {
  it('gives each activity its nearest plan, ties to the earlier-created plan', () => {
    const plans = [
      { id: 'p-evening', at: 18 * 3600_000, createdAt: '2026-01-01T00:00:01Z', timed: true },
      { id: 'p-morning', at: 6 * 3600_000, createdAt: '2026-01-01T00:00:02Z', timed: true },
    ];
    expect(assignRuns(plans, [{ id: 'a-pm', startedAt: 17 * 3600_000 }, { id: 'a-am', startedAt: 7 * 3600_000 }]))
      .toEqual(new Map([['a-am', 'p-morning'], ['a-pm', 'p-evening']]));
    const tied = [
      { id: 'p-late', at: 12 * 3600_000, createdAt: '2026-01-01T00:00:02Z', timed: false },
      { id: 'p-early', at: 12 * 3600_000, createdAt: '2026-01-01T00:00:01Z', timed: false },
    ];
    expect(assignRuns(tied, [{ id: 'a', startedAt: 10 * 3600_000 }])).toEqual(new Map([['a', 'p-early']]));
    expect(assignRuns([], [{ id: 'a', startedAt: 0 }])).toEqual(new Map());
  });
});

describe('run matching on sync (spec 3.5)', () => {
  it('matches a run that arrives after the plan, and returns the matched plan in the same pull', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const a = uuidv7();
    await push(accessToken, plans(runPlan(p, { start_time: '06:30' })));
    const before = await plan(p);
    const body = await push(accessToken, acts(run(a, `${DATE}T06:40:00.000Z`)));
    expect(body.rejected).toEqual([]);
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: a, match_locked: 0, updated_at: before.updated_at });
    const pulled = body.changes.find((c) => c.table === 'planned_workouts' && c.row.id === p);
    expect(pulled?.row).toMatchObject({ kind: 'run', status: 'done', activity_id: a, match_locked: 0 });
  });

  it('matches a plan that arrives after the run', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const a = uuidv7();
    await push(accessToken, acts(run(a, `${DATE}T17:00:00.000Z`)));
    const body = await push(accessToken, plans(runPlan(p)));
    expect(body.rejected).toEqual([]);
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: a });
  });

  it('gives each of two runs on one day the plan nearest its start', async () => {
    const { accessToken } = await setup();
    const morning = uuidv7();
    const evening = uuidv7();
    await push(accessToken, plans(runPlan(morning, { start_time: '06:30' }), runPlan(evening, { start_time: '18:00' })));
    const pm = uuidv7();
    // 15:30 is within 3 h of the 18:00 plan only.
    await push(accessToken, acts(run(pm, `${DATE}T15:30:00.000Z`)));
    expect(await plan(evening)).toMatchObject({ status: 'done', activity_id: pm });
    expect(await plan(morning)).toMatchObject({ status: 'planned', activity_id: null });
    const am = uuidv7();
    await push(accessToken, acts(run(am, `${DATE}T06:10:00.000Z`)));
    expect(await plan(morning)).toMatchObject({ status: 'done', activity_id: am });
  });

  it('places untimed plans at noon, and a tie goes to the earlier-created plan', async () => {
    const { accessToken } = await setup();
    const first = uuidv7();
    const second = uuidv7();
    await push(accessToken, plans(runPlan(first, { created_at: '2026-09-29T00:00:00.000Z' }), runPlan(second, { created_at: '2026-09-29T00:00:05.000Z' })));
    const a = uuidv7();
    await push(accessToken, acts(run(a, `${DATE}T09:00:00.000Z`)));
    expect(await plan(first)).toMatchObject({ status: 'done', activity_id: a });
    expect(await plan(second)).toMatchObject({ status: 'planned', activity_id: null });

    // A timed plan at 11:00 beats an untimed one (noon) for a 10:00 run.
    const { accessToken: t2 } = await setup();
    const untimed = uuidv7();
    const timed = uuidv7();
    await push(t2, plans(runPlan(untimed), runPlan(timed, { start_time: '11:00' })));
    const b = uuidv7();
    await push(t2, acts(run(b, `${DATE}T10:00:00.000Z`)));
    expect(await plan(timed)).toMatchObject({ activity_id: b });
    expect(await plan(untimed)).toMatchObject({ activity_id: null });
  });

  it('uses the local date in the settings time zone', async () => {
    const { accessToken } = await setup('Australia/Sydney');
    const p = uuidv7();
    await push(accessToken, plans(runPlan(p)));
    // 2026-09-30T21:00Z is 07:00 on 1 Oct in Sydney (AEST, +10:00 until 4 Oct).
    const a = uuidv7();
    await push(accessToken, acts(run(a, '2026-09-30T21:00:00.000Z')));
    expect(await plan(p)).toMatchObject({ activity_id: a });
    // The UTC date matches, the local date does not.
    const q = uuidv7();
    await push(accessToken, plans(runPlan(q, { date: '2026-10-02' })));
    await push(accessToken, acts(run(uuidv7(), '2026-10-02T15:00:00.000Z')));
    expect(await plan(q)).toMatchObject({ activity_id: null });
  });

  it('ignores walks, strength plans, skipped plans and runs on other dates', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const skipped = uuidv7();
    await push(accessToken, plans(runPlan(p), runPlan(skipped, { status: 'skipped' })));
    await push(accessToken, acts(run(uuidv7(), `${DATE}T07:00:00.000Z`, { type: 'walk' }), run(uuidv7(), '2026-10-02T07:00:00.000Z')));
    expect(await plan(p)).toMatchObject({ status: 'planned', activity_id: null });
    expect(await plan(skipped)).toMatchObject({ status: 'skipped', activity_id: null });
  });

  it('never matches a duplicate copy, and moves the match to the kept copy', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    await push(accessToken, plans(runPlan(p)));
    const strava = uuidv7();
    await push(accessToken, acts(run(strava, `${DATE}T07:00:00.000Z`, { meta: { source_bundle_id: 'com.strava.stravaride', source_name: 'Strava' } })));
    expect(await plan(p)).toMatchObject({ activity_id: strava });
    // The Watch copy of the same run wins the duplicate rule, so the Strava copy is hidden and the match moves.
    const watch = uuidv7();
    await push(accessToken, acts(run(watch, `${DATE}T07:01:00.000Z`, { meta: { product_type: 'Watch7,1', source_name: 'Apple Watch' } })));
    const hidden = await env.DB.prepare('SELECT duplicate_of FROM activities WHERE id = ?').bind(strava).first<{ duplicate_of: string | null }>();
    expect(hidden?.duplicate_of).toBe(watch);
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: watch });
  });

  it('returns the plan to planned when its matched run is deleted', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const a = uuidv7();
    await push(accessToken, plans(runPlan(p)));
    const row = run(a, `${DATE}T07:00:00.000Z`);
    await push(accessToken, acts(row));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: a });
    const body = await push(accessToken, acts({ ...row, updated_at: stamp(), deleted_at: stamp() }));
    expect(await plan(p)).toMatchObject({ status: 'planned', activity_id: null, match_locked: 0 });
    expect(body.changes.find((c) => c.table === 'planned_workouts' && c.row.id === p)?.row).toMatchObject({ status: 'planned', activity_id: null });
  });

  it('respects match_locked: no auto-match, and a hand link survives the run being deleted', async () => {
    const { accessToken } = await setup();
    const unlinked = uuidv7();
    await push(accessToken, plans(runPlan(unlinked, { match_locked: 1 })));
    const a = uuidv7();
    const row = run(a, `${DATE}T07:00:00.000Z`);
    await push(accessToken, acts(row));
    expect(await plan(unlinked)).toMatchObject({ status: 'planned', activity_id: null, match_locked: 1 });

    const linked = uuidv7();
    const body = await push(accessToken, plans(runPlan(linked, { activity_id: a, match_locked: 1, status: 'done' })));
    expect(body.rejected).toEqual([]);
    await push(accessToken, acts({ ...row, updated_at: stamp(), deleted_at: stamp() }));
    expect(await plan(linked)).toMatchObject({ status: 'done', activity_id: a, match_locked: 1 });
  });

  it('supports unlink, mark done and link from the app', async () => {
    const { accessToken } = await setup();
    const p = uuidv7();
    const a = uuidv7();
    const b = uuidv7();
    const planRow = runPlan(p);
    await push(accessToken, plans(planRow));
    // The untimed plan counts as noon: the 07:00 run is nearer than the 18:00 one.
    await push(accessToken, acts(run(a, `${DATE}T07:00:00.000Z`), run(b, `${DATE}T18:00:00.000Z`)));
    expect(await plan(p)).toMatchObject({ activity_id: a });
    // Unlink: stays unlinked although two runs are free that day.
    await push(accessToken, plans({ ...planRow, updated_at: stamp(), activity_id: null, match_locked: 1, status: 'planned' }));
    expect(await plan(p)).toMatchObject({ status: 'planned', activity_id: null, match_locked: 1 });
    // Link to the evening run by hand.
    await push(accessToken, plans({ ...planRow, updated_at: stamp(), activity_id: b, match_locked: 1, status: 'done' }));
    expect(await plan(p)).toMatchObject({ status: 'done', activity_id: b, match_locked: 1 });
    // Mark done with no run.
    const q = uuidv7();
    await push(accessToken, plans(runPlan(q, { date: '2026-10-03', status: 'done', match_locked: 1 })));
    expect(await plan(q)).toMatchObject({ status: 'done', activity_id: null, match_locked: 1 });
  });

  it('validates a linked activity: it exists, is the user\'s, is a run and is on the plan\'s date', async () => {
    const { accessToken } = await setup();
    const other = await setup();
    const theirs = uuidv7();
    await push(other.accessToken, acts(run(theirs, `${DATE}T07:00:00.000Z`)));
    const walk = uuidv7();
    const nextDay = uuidv7();
    const deleted = uuidv7();
    await push(accessToken, acts(
      run(walk, `${DATE}T07:00:00.000Z`, { type: 'walk' }),
      run(nextDay, '2026-10-02T07:00:00.000Z'),
      run(deleted, `${DATE}T05:00:00.000Z`, { deleted_at: stamp() }),
    ));
    for (const activityId of [uuidv7(), theirs, walk, nextDay, deleted]) {
      const body = await push(accessToken, plans(runPlan(uuidv7(), { activity_id: activityId, match_locked: 1, status: 'done' })));
      expect(body.rejected.map((r) => r.reason), activityId).toEqual(['invalid_activity']);
    }
    // activity_id only belongs on run plans.
    const strength = { v: 1, blocks: [{ kind: 'main', items: [] }] };
    const own = uuidv7();
    await push(accessToken, acts(run(own, `${DATE}T08:00:00.000Z`)));
    const body = await push(accessToken, plans(runPlan(uuidv7(), { kind: 'strength', doc: strength, activity_id: own })));
    expect(body.rejected.map((r) => r.reason)).toEqual(['invalid_activity']);
  });

  it("never matches another user's runs", async () => {
    const me = await setup();
    const other = await setup();
    const p = uuidv7();
    await push(me.accessToken, plans(runPlan(p)));
    await push(other.accessToken, acts(run(uuidv7(), `${DATE}T07:00:00.000Z`)));
    expect(await plan(p)).toMatchObject({ status: 'planned', activity_id: null });
    const theirPlan = uuidv7();
    await push(other.accessToken, plans(runPlan(theirPlan)));
    const mine = uuidv7();
    await push(me.accessToken, acts(run(mine, `${DATE}T08:00:00.000Z`)));
    expect(await plan(p)).toMatchObject({ activity_id: mine });
    expect((await plan(theirPlan)).activity_id).not.toBe(mine);
  });
});

describe('planned_workouts kind on sync (spec 6)', () => {
  it('rejects a bad kind, a doc of the wrong shape, a run in a variant group and a bad match_locked', async () => {
    const { accessToken } = await setup();
    const cases: [Row, string][] = [
      [{ kind: 'swim' }, 'invalid_kind'],
      [{ doc: { v: 1, blocks: [{ kind: 'main', items: [] }] } }, 'invalid_doc'],
      [{ kind: 'rest', doc: { v: 1, type: 'easy', distance_km: 5, note: 5 } }, 'invalid_doc'],
      [{ doc: { v: 1, type: 'easy' } }, 'invalid_doc'],
      [{ variant_group: DATE }, 'invalid_variant_group'],
      [{ kind: 'rest', doc: { v: 1 }, variant_group: DATE }, 'invalid_variant_group'],
      [{ match_locked: 2 }, 'invalid_match_locked'],
    ];
    for (const [extra, reason] of cases) {
      const body = await push(accessToken, plans(runPlan(uuidv7(), extra)));
      expect(body.rejected.map((r) => r.reason), JSON.stringify(extra)).toEqual([reason]);
    }
    const rest = uuidv7();
    expect((await push(accessToken, plans(runPlan(rest, { kind: 'rest', doc: { v: 1, note: 'Walk' } })))).rejected).toEqual([]);
  });

  it('checks a doc pushed without kind (older builds) against the stored kind', async () => {
    const { accessToken } = await setup();
    const id = uuidv7();
    const row = runPlan(id);
    await push(accessToken, plans(row));
    const { kind: _kind, activity_id: _a, match_locked: _m, ...oldBuildRow } = row;
    const body = await push(accessToken, plans({ ...oldBuildRow, updated_at: stamp(), doc: { v: 1, blocks: [{ kind: 'main', items: [] }] } }));
    expect(body.rejected.map((r) => r.reason)).toEqual(['invalid_doc']);
    // Without a doc it applies and keeps the stored kind.
    const ok = await push(accessToken, plans({ ...oldBuildRow, doc: undefined, updated_at: stamp(), name: 'Renamed' }));
    expect(ok.rejected).toEqual([]);
    const stored = await env.DB.prepare('SELECT kind, name FROM planned_workouts WHERE id = ?').bind(id).first();
    expect(stored).toEqual({ kind: 'run', name: 'Renamed' });
  });

  it('keeps the stored kind and match_locked when a build pushes them as null, and defaults new rows to strength', async () => {
    const { accessToken } = await setup();
    const id = uuidv7();
    const row = runPlan(id, { match_locked: 1 });
    await push(accessToken, plans(row));
    expect((await push(accessToken, plans({ ...row, updated_at: stamp(), kind: null, match_locked: null }))).rejected).toEqual([]);
    expect(await env.DB.prepare('SELECT kind, match_locked FROM planned_workouts WHERE id = ?').bind(id).first()).toEqual({ kind: 'run', match_locked: 1 });

    const strength = uuidv7();
    const { kind: _k, activity_id: _a, match_locked: _m, ...legacy } = runPlan(strength, { doc: { v: 1, blocks: [{ kind: 'main', items: [] }] } });
    expect((await push(accessToken, plans(legacy))).rejected).toEqual([]);
    expect(await env.DB.prepare('SELECT kind, activity_id, match_locked FROM planned_workouts WHERE id = ?').bind(strength).first())
      .toEqual({ kind: 'strength', activity_id: null, match_locked: 0 });
  });
});
