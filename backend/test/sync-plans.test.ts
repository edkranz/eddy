// A stale phone push must not undo a coach edit of a plan's doc (backlog batch §13, #33 - Edit a started plan).
import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../src/lib/ids';
import { plans, push, setup, stamp, strengthPlan, templateDoc, type Row } from './plan-sync-helpers';

const doc = (exerciseId: string) => ({ v: 1, blocks: [{ kind: 'main', items: [{ exercise_id: exerciseId, sets: [{ type: 'normal', reps_min: 5, reps_max: 8 }] }] }] });
const OLD = doc('ex-old');
const REVISED = doc('ex-revised');

async function stored(id: string) {
  const r = await env.DB.prepare('SELECT status, doc, doc_rev, name FROM planned_workouts WHERE id = ?').bind(id)
    .first<{ status: string; doc: string; doc_rev: number; name: string }>();
  return { ...r!, doc: JSON.parse(r!.doc) as unknown };
}

/** A plan the coach has revised once: the server holds REVISED at doc_rev 1. */
async function revisedPlan() {
  const { accessToken } = await setup();
  const id = uuidv7();
  const row = strengthPlan(id, { doc: OLD });
  await push(accessToken, plans(row), 6);
  await push(accessToken, plans({ ...row, updated_at: stamp(), doc: REVISED, doc_rev: 1 }), 6);
  expect(await stored(id)).toMatchObject({ doc: REVISED, doc_rev: 1 });
  return { accessToken, id, row };
}

describe('doc_rev on push', () => {
  it('keeps a newer doc when a push carries an older doc_rev', async () => {
    const { accessToken, id, row } = await revisedPlan();
    // The phone started the plan from its copy of the old doc.
    const body = await push(accessToken, plans({ ...row, updated_at: stamp(), status: 'started', name: 'Push A (started)', doc: OLD, doc_rev: 0 }), 6);
    expect(body.rejected).toEqual([]);
    expect(await stored(id)).toMatchObject({ status: 'started', name: 'Push A (started)', doc: REVISED, doc_rev: 1 });
    // The pull hands the revised doc back to the phone.
    const pulled = await push(accessToken, [], 6);
    const back = pulled.changes.find((c) => c.table === 'planned_workouts' && c.row.id === id)!.row as Row;
    expect(back).toMatchObject({ status: 'started', doc: REVISED, doc_rev: 1 });
  });

  it('applies status done from a stale push and keeps the doc', async () => {
    const { accessToken, id, row } = await revisedPlan();
    await push(accessToken, plans({ ...row, updated_at: stamp(), status: 'done', doc: OLD, doc_rev: 0 }), 6);
    expect(await stored(id)).toMatchObject({ status: 'done', doc: REVISED, doc_rev: 1 });
  });

  it('a push without doc_rev counts as 0', async () => {
    const { accessToken, id, row } = await revisedPlan();
    const { doc_rev: _omit, ...legacyRow } = row;
    await push(accessToken, plans({ ...legacyRow, updated_at: stamp(), status: 'started', doc: OLD }), 5);
    expect(await stored(id)).toMatchObject({ status: 'started', doc: REVISED, doc_rev: 1 });
    // A null doc_rev is "not sent" too.
    await push(accessToken, plans({ ...row, updated_at: stamp(), status: 'done', doc: OLD, doc_rev: null }), 6);
    expect(await stored(id)).toMatchObject({ status: 'done', doc: REVISED, doc_rev: 1 });
  });

  it('a push with an equal or higher doc_rev updates the doc', async () => {
    const { accessToken, id, row } = await revisedPlan();
    const equal = doc('ex-equal');
    await push(accessToken, plans({ ...row, updated_at: stamp(), doc: equal, doc_rev: 1 }), 6);
    expect(await stored(id)).toMatchObject({ doc: equal, doc_rev: 1 });
    const higher = doc('ex-higher');
    await push(accessToken, plans({ ...row, updated_at: stamp(), doc: higher, doc_rev: 4 }), 6);
    expect(await stored(id)).toMatchObject({ doc: higher, doc_rev: 4 });
  });

  it('still takes the whole row when the stored doc_rev is 0', async () => {
    const { accessToken } = await setup();
    const id = uuidv7();
    const row = strengthPlan(id, { doc: templateDoc });
    await push(accessToken, plans(row), 6);
    await push(accessToken, plans({ ...row, updated_at: stamp(), doc: OLD }), 5);
    expect(await stored(id)).toMatchObject({ doc: OLD, doc_rev: 0 });
  });

  it('keeps the stored kind with the stored doc', async () => {
    const { accessToken, id, row } = await revisedPlan();
    await push(accessToken, plans({ ...row, updated_at: stamp(), kind: 'rest', doc: { v: 1 }, doc_rev: 0 }), 6);
    const r = await env.DB.prepare('SELECT kind FROM planned_workouts WHERE id = ?').bind(id).first<{ kind: string }>();
    expect(r!.kind).toBe('strength');
  });
});
