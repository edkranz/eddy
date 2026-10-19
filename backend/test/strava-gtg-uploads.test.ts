import { env } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { countQueries } from '../src/lib/query-count';
import { enqueueEndedGtgDays, GTG_ENQUEUE_QUERIES } from '../src/strava/gtg-days';
import { resetUploadStateForTests } from '../src/strava/uploads';
import { FakeServices, gtgUploadRows, gtgUser } from './strava-helpers';

let fake: FakeServices;
beforeEach(() => {
  resetUploadStateForTests();
  fake = new FakeServices().install();
});
afterEach(() => vi.restoreAllMocks());

// Mon 2 Nov 2026 in Sydney (AEDT, +11): the window 08:00–16:00 closes at 05:00Z, so the day is due from 06:00Z.
const nineAm = '2026-11-01T22:00:00Z';

describe('enqueueEndedGtgDays', () => {
  it('queues each ended GTG day once per user, only for connected users with done sets', async () => {
    const a = await gtgUser(fake, { sets: [{ at: nineAm }, { at: '2026-11-01T23:00:00Z' }] });
    const neverConnected = await gtgUser(fake, { connectedAt: null, sets: [{ at: nineAm }] });
    const noSets = await gtgUser(fake);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T05:59:00Z'));
    expect(await gtgUploadRows(a.userId)).toEqual([]);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:00:00Z'));
    expect(await gtgUploadRows(a.userId)).toEqual([expect.objectContaining({ gtg_day: '2026-11-02', status: 'pending', attempts: 0 })]);
    expect(await gtgUploadRows(neverConnected.userId)).toEqual([]);
    expect(await gtgUploadRows(noSets.userId)).toEqual([]);
    await enqueueEndedGtgDays(env.DB, Date.parse('2026-11-02T06:15:00Z'));
    expect(await gtgUploadRows(a.userId)).toHaveLength(1);
  });

  it('spends at most GTG_ENQUEUE_QUERIES queries however many users are due', async () => {
    for (let i = 0; i < 3; i++) await gtgUser(fake, { sets: [{ at: '2026-11-08T22:00:00Z' }] });   // Mon 9 Nov
    const counted = countQueries(env.DB);
    await enqueueEndedGtgDays(counted.db, Date.parse('2026-11-09T06:00:00Z'));
    expect(counted.queries).toBeLessThanOrEqual(GTG_ENQUEUE_QUERIES);
    const again = countQueries(env.DB);
    await enqueueEndedGtgDays(again.db, Date.parse('2026-11-09T06:15:00Z'));
    expect(again.queries).toBe(1);
  });
});

