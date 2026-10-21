import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createActivity, rateLimitRetryAt, StravaHttpError } from '../src/strava/api';
import { describeSets, describeWorkout, sportType, startDateLocal, workingSets, type SummaryExercise, type SummarySet } from '../src/strava/activity';
import {
  accessToken, clearTokenCache, connectTicket, deleteLink, gatewayConfig, GatewayError, GATEWAY_USER_AGENT, getLink,
} from '../src/strava/gateway';
import { backoffMs } from '../src/strava/uploads';
import { FakeServices, GATEWAY, GATEWAY_KEY, noKeyEnv, stravaEnv } from './strava-helpers';

const config = gatewayConfig(stravaEnv)!;

function stubFetch(answer: () => Response) {
  return vi.spyOn(globalThis, 'fetch').mockImplementation(async () => answer());
}

async function codeOf(p: Promise<unknown>): Promise<GatewayError> {
  try {
    await p;
  } catch (err) {
    if (err instanceof GatewayError) return err;
    throw err;
  }
  throw new Error('expected a GatewayError');
}

beforeEach(() => clearTokenCache());
afterEach(() => vi.restoreAllMocks());

describe('gateway config', () => {
  it('is unavailable without the client key', () => {
    expect(gatewayConfig(noKeyEnv)).toBeNull();
    expect(gatewayConfig({ ...stravaEnv, STRAVA_GATEWAY_URL: undefined })).toBeNull();
    expect(gatewayConfig({ ...stravaEnv, STRAVA_GATEWAY_URL: `${GATEWAY}/` })).toEqual({ url: GATEWAY, key: GATEWAY_KEY });
  });
});

describe('gateway client', () => {
  it('asks for an activity:write token with the client key and the eddy-backend user agent', async () => {
    const fake = new FakeServices().install();
    fake.link('user-1');
    const token = await accessToken(config, 'user-1');
    expect(token.access_token).toBe('access-1');
    const [c] = fake.tokenCalls;
    expect(c!.method).toBe('POST');
    expect(c!.auth).toBe(`Bearer ${GATEWAY_KEY}`);
    expect(c!.userAgent).toBe(GATEWAY_USER_AGENT);
    expect(GATEWAY_USER_AGENT).toBe('eddy-backend/1.0');
    expect(c!.json).toEqual({ client_user: 'user-1', require_scopes: ['activity:write'] });
  });

  it('caches the token until 5 minutes before it expires', async () => {
    const fake = new FakeServices().install();
    fake.link('user-1');
    await accessToken(config, 'user-1');
    await accessToken(config, 'user-1');
    expect(fake.tokenCalls).toHaveLength(1);
    const sixHours = Date.now() + 6 * 3_600_000 - 200_000; // inside the 5-minute margin
    await accessToken(config, 'user-1', sixHours);
    expect(fake.tokenCalls).toHaveLength(2);
  });

  it('maps 404 not_connected and 403 insufficient_scope', async () => {
    const fake = new FakeServices().install();
    expect((await codeOf(accessToken(config, 'nobody'))).code).toBe('not_connected');
    fake.link('user-2', { scopes: ['read'] });
    const err = await codeOf(accessToken(config, 'user-2'));
    expect(err.code).toBe('insufficient_scope');
    expect(err.status).toBe(403);
  });

  it('maps 429 and 503 with retry_after (body first, then the Retry-After header)', async () => {
    stubFetch(() => Response.json({ error: 'rate_limited' }, { status: 429, headers: { 'Retry-After': '30' } }));
    const limited = await codeOf(accessToken(config, 'u'));
    expect([limited.code, limited.retryAfterS]).toEqual(['rate_limited', 30]);
    vi.restoreAllMocks();
    stubFetch(() => Response.json({ error: 'strava_unavailable', retry_after: 120 }, { status: 503, headers: { 'Retry-After': '120' } }));
    const down = await codeOf(accessToken(config, 'u'));
    expect([down.code, down.status, down.retryAfterS]).toEqual(['strava_unavailable', 503, 120]);
    vi.restoreAllMocks();
    stubFetch(() => new Response('error code: 1010', { status: 503, headers: { 'Retry-After': '9' } }));
    expect((await codeOf(accessToken(config, 'u'))).retryAfterS).toBe(9);
  });

  it('maps 401, network failures and unexpected bodies', async () => {
    stubFetch(() => Response.json({ error: 'unauthorized' }, { status: 401 }));
    expect((await codeOf(accessToken(config, 'u'))).code).toBe('unauthorized');
    vi.restoreAllMocks();
    vi.spyOn(globalThis, 'fetch').mockRejectedValue(new TypeError('network down'));
    expect((await codeOf(accessToken(config, 'u'))).code).toBe('network');
    vi.restoreAllMocks();
    stubFetch(() => Response.json({ nope: true }));
    expect((await codeOf(accessToken(config, 'u'))).code).toBe('unexpected');
  });

  it('gets a connect ticket for eddy://strava/connected, reads and deletes the link', async () => {
    const fake = new FakeServices().install();
    const url = await connectTicket(config, 'user-3');
    expect(url).toContain('/connect?ticket=');
    expect(fake.gatewayCalls[0]!.json).toEqual({ client_user: 'user-3', return: 'eddy://strava/connected' });
    expect(await getLink(config, 'user-3')).toEqual({ connected: false });
    fake.link('user-3', { connected_at: 1_790_000_000 });
    expect(await getLink(config, 'user-3')).toEqual({
      connected: true, athlete_id: 777, name: 'Eddie', scopes: ['read', 'activity:read', 'activity:write'], connected_at: 1_790_000_000,
    });
    await deleteLink(config, 'user-3');
    const del = fake.gatewayCalls.at(-1)!;
    expect([del.method, del.path, del.json]).toEqual(['DELETE', '/v1/link', { client_user: 'user-3' }]);
    expect(fake.gatewayCalls.every((c) => c.userAgent === 'eddy-backend/1.0' && c.auth === `Bearer ${GATEWAY_KEY}`)).toBe(true);
  });
});

describe('Strava create activity', () => {
  it('posts a form-encoded manual activity and returns its id', async () => {
    const fake = new FakeServices().install();
    const id = await createActivity('tok', {
      name: 'Push day', sport_type: 'WeightTraining', start_date_local: '2026-10-08T07:00:00Z', elapsed_time: 3600,
      description: 'Bench Press 3×8 @ 60 kg', trainer: true,
    });
    expect(id).toBe('9000000001');
    const c = fake.creates[0]!;
    expect(c.auth).toBe('Bearer tok');
    expect(Object.fromEntries(c.form!)).toEqual({
      name: 'Push day', sport_type: 'WeightTraining', start_date_local: '2026-10-08T07:00:00Z', elapsed_time: '3600',
      description: 'Bench Press 3×8 @ 60 kg', trainer: '1',
    });
  });

  it('reports 429 with the next rate-limit window', async () => {
    stubFetch(() => new Response('{}', { status: 429 }));
    const err = await createActivity('tok', { name: 'x', sport_type: 'WeightTraining', start_date_local: 'x', elapsed_time: 60, description: '', trainer: true })
      .catch((e: unknown) => e);
    expect(err).toBeInstanceOf(StravaHttpError);
    expect((err as StravaHttpError).status).toBe(429);
    expect((err as StravaHttpError).retryAt).toBeGreaterThan(Date.now());
  });

  it('waits for the next 15-minute window, or for midnight UTC once the daily limit is spent', () => {
    const at = Date.parse('2026-10-07T10:07:00.000Z');
    expect(new Date(rateLimitRetryAt(new Headers({ 'X-RateLimit-Limit': '200,2000', 'X-RateLimit-Usage': '201,500' }), at)).toISOString())
      .toBe('2026-10-07T10:15:05.000Z');
    expect(new Date(rateLimitRetryAt(new Headers({ 'X-RateLimit-Limit': '200,2000', 'X-RateLimit-Usage': '50,2000' }), at)).toISOString())
      .toBe('2026-10-08T00:00:05.000Z');
    // The duplicate check is a read: its daily limit is in the X-ReadRateLimit headers.
    expect(new Date(rateLimitRetryAt(new Headers({
      'X-RateLimit-Limit': '600,6000', 'X-RateLimit-Usage': '20,300', 'X-ReadRateLimit-Limit': '300,3000', 'X-ReadRateLimit-Usage': '20,3000',
    }), at)).toISOString()).toBe('2026-10-08T00:00:05.000Z');
  });

  it('flags the outcomes where Strava may have created the activity anyway', async () => {
    const activity = { name: 'x', sport_type: 'WeightTraining', start_date_local: 'x', elapsed_time: 60, description: '', trainer: true };
    const outcome = async (answer: () => Response) => {
      vi.restoreAllMocks();
      stubFetch(answer);
      return (await createActivity('tok', activity).catch((e: unknown) => e)) as StravaHttpError;
    };
    expect((await outcome(() => { throw new TypeError('lost'); })).ambiguous).toBe(true);
    expect((await outcome(() => new Response('{}', { status: 502 }))).ambiguous).toBe(true);
    expect((await outcome(() => new Response('', { status: 201 }))).ambiguous).toBe(true);
    expect((await outcome(() => new Response('{}', { status: 429 }))).ambiguous).toBe(false);
    expect((await outcome(() => new Response('{}', { status: 400 }))).ambiguous).toBe(false);
    expect((await outcome(() => new Response('{}', { status: 401 }))).ambiguous).toBe(false);
  });

  it('backs off exponentially up to 6 hours', () => {
    expect([1, 2, 3, 4].map(backoffMs)).toEqual([60_000, 120_000, 240_000, 480_000]);
    expect(backoffMs(20)).toBe(6 * 3_600_000);
  });
});

const set = (p: Partial<SummarySet>): SummarySet => ({
  type: 'normal', side: null, weight_kg: null, added_kg: null, assist_kg: null, reps: null, hold_s: null, duration_s: null,
  distance_m: null, ...p,
});

describe('workout to Strava activity text', () => {
  it('collapses sets and formats loads', () => {
    const sets = [set({ type: 'warmup', weight_kg: 20, reps: 10 }), ...[1, 2, 3].map(() => set({ weight_kg: 62.5, reps: 8 }))];
    expect(describeSets(sets, 'weight_reps', false)).toBe('3×8 @ 62.5 kg');
    expect(describeSets([8, 8, 6].map((reps) => set({ weight_kg: 62.5, reps })), 'weight_reps', false)).toBe('8/8/6 @ 62.5 kg');
    expect(describeSets([set({ reps: 5, assist_kg: 15 })], 'bodyweight_reps', false)).toBe('5 @ −15 kg assist');
    expect(describeSets([set({ weight_kg: 100, reps: 5 })], 'weight_reps', true)).toBe('5 @ 220.5 lb');
    expect(describeSets([30, 30, 30].map((hold_s) => set({ hold_s, weight_kg: 16 })), 'hold_per_side', false)).toBe('3×30 s/side @ 16 kg');
    expect(describeSets([set({ hold_s: 60 })], 'hold', false)).toBe('60 s');
    const sides = [set({ side: 'left', reps: 10, weight_kg: 20 }), set({ side: 'right', reps: 10, weight_kg: 20 })];
    expect(workingSets(sides)).toHaveLength(1);
  });

  it('writes one line per exercise and the Eddy credit; mobility-only is a Workout', () => {
    const exercises: SummaryExercise[] = [
      { name: 'Bench Press', category: 'strength', trackingType: 'weight_reps', pr: true, sets: [1, 2, 3].map(() => set({ weight_kg: 62.5, reps: 8 })) },
      { name: 'Plank', category: 'strength', trackingType: 'hold', pr: false, sets: [set({ hold_s: 60 })] },
    ];
    expect(describeWorkout(exercises, false)).toBe('Bench Press 3×8 @ 62.5 kg 🏆\nPlank 60 s\n\nLogged with Eddy');
    expect(sportType(exercises)).toBe('WeightTraining');
    expect(sportType([{ name: 'Couch stretch', category: 'stretch', trackingType: 'hold_per_side', pr: false, sets: [set({ hold_s: 60 })] }]))
      .toBe('Workout');
  });

  it('sends the local wall-clock start', () => {
    expect(startDateLocal('2026-10-06T21:30:00.000Z', 'Australia/Sydney')).toBe('2026-10-07T08:30:00Z');
  });

  it('uses the offset in force at the start, across daylight-saving changes', () => {
    // Sydney springs forward at 02:00 AEST on 2026-10-04 (16:00 UTC on the 3rd): 01:59 is followed by 03:00.
    expect(startDateLocal('2026-10-03T15:59:00.000Z', 'Australia/Sydney')).toBe('2026-10-04T01:59:00Z');
    expect(startDateLocal('2026-10-03T16:00:00.000Z', 'Australia/Sydney')).toBe('2026-10-04T03:00:00Z');
    // …and falls back at 03:00 AEDT on 2026-04-05 (16:00 UTC on the 4th): 02:30 happens twice.
    expect(startDateLocal('2026-04-04T15:30:00.000Z', 'Australia/Sydney')).toBe('2026-04-05T02:30:00Z');
    expect(startDateLocal('2026-04-04T16:30:00.000Z', 'Australia/Sydney')).toBe('2026-04-05T02:30:00Z');
    expect(startDateLocal('2026-03-08T10:30:00.000Z', 'America/New_York')).toBe('2026-03-08T06:30:00Z');
  });
});
