// A fake Strava gateway and a fake Strava API for the upload tests: stubs global fetch, records every call, and
// answers like the real services. Nothing here reaches the network.
import { createExecutionContext, env, waitOnExecutionContext } from 'cloudflare:test';
import { vi } from 'vitest';
import { buildApp } from '../src/app';
import type { Env } from '../src/env';
import { uuidv7 } from '../src/lib/ids';
import { localToUtcIso } from '../src/lib/time';
import { applyChanges } from '../src/sync/service';

export const GATEWAY = 'https://gateway.test';
export const GATEWAY_KEY = 'sgw_test_key_0123456789';

export const stravaEnv: Env = { ...env, STRAVA_GATEWAY_URL: GATEWAY, STRAVA_GATEWAY_KEY: GATEWAY_KEY };
/** The gateway URL var is set (wrangler.jsonc) but the key secret is not: the feature is unavailable. */
export const noKeyEnv: Env = { ...env, STRAVA_GATEWAY_URL: GATEWAY, STRAVA_GATEWAY_KEY: undefined };

export interface Call {
  host: string;
  method: string;
  path: string;
  query: URLSearchParams;
  auth: string | null;
  userAgent: string | null;
  json: Record<string, unknown> | null;
  form: URLSearchParams | null;
}

export interface FakeLink { athlete_id: number; name: string | null; scopes: string[]; connected_at: number }

/** An activity on the fake Strava account. start_date is start_date_local read in the athlete's Strava time zone. */
export interface FakeActivity {
  id: number; name: string; sport_type: string; start_date: string; start_date_local: string; elapsed_time: number; manual: boolean;
}

type Answer = (call: Call) => Response | Promise<Response>;

export class FakeServices {
  calls: Call[] = [];
  links = new Map<string, FakeLink>();
  /** One-off answers for POST /v1/token, consumed first in, first out. */
  tokenOverrides: Answer[] = [];
  /** One-off answers for Strava's POST /activities. */
  stravaOverrides: Answer[] = [];
  /** One-off answers for Strava's GET /athlete/activities (the duplicate check). */
  listOverrides: Answer[] = [];
  /** One-off answers for any other gateway route. */
  gatewayOverrides: Answer[] = [];
  nextActivityId = 9_000_000_001;
  tokenSerial = 0;
  /** What the athlete has on Strava. */
  activities: FakeActivity[] = [];
  /** The athlete's time zone in their Strava profile: Strava reads start_date_local in it. */
  athleteTimeZone = 'Australia/Sydney';

  install(): this {
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => this.handle(new Request(input as RequestInfo, init)));
    return this;
  }

  get gatewayCalls(): Call[] { return this.calls.filter((c) => c.host === 'gateway.test'); }
  get tokenCalls(): Call[] { return this.calls.filter((c) => c.host === 'gateway.test' && c.path === '/v1/token'); }
  get creates(): Call[] { return this.calls.filter((c) => c.host === 'www.strava.com' && c.method === 'POST' && c.path === '/api/v3/activities'); }
  get lookups(): Call[] { return this.calls.filter((c) => c.host === 'www.strava.com' && c.method === 'GET' && c.path === '/api/v3/athlete/activities'); }
  /** Calls that leave the Worker (gateway and Strava): each one is a subrequest. */
  get external(): Call[] { return this.calls; }

  /** Strava creates the next activity, but Eddy never sees the answer: a dropped connection, or a 5xx / an empty body. */
  loseNextCreate(how: 'network' | 'timeout' | 502 | 'no_id'): void {
    this.stravaOverrides.push((call) => {
      this.record(call);
      if (how === 'network') throw new TypeError('Network connection lost');
      if (how === 'timeout') throw new DOMException('The operation timed out', 'TimeoutError');
      if (how === 'no_id') return new Response('', { status: 201 });
      return Response.json({ message: 'Bad Gateway' }, { status: how });
    });
  }

  private record(call: Call): FakeActivity {
    const local = call.form!.get('start_date_local')!;
    const activity: FakeActivity = {
      id: this.nextActivityId++, name: call.form!.get('name')!, sport_type: call.form!.get('sport_type')!,
      start_date: localToUtcIso(local.slice(0, 19), this.athleteTimeZone)!.replace('.000Z', 'Z'), start_date_local: local,
      elapsed_time: Number(call.form!.get('elapsed_time')), manual: true,
    };
    this.activities.push(activity);
    return activity;
  }

  link(userId: string, p: Partial<FakeLink> = {}): FakeLink {
    const link: FakeLink = {
      athlete_id: 777, name: 'Eddie', scopes: ['read', 'activity:read', 'activity:write'],
      connected_at: Math.floor((Date.now() - 2 * 3_600_000) / 1000), ...p,
    };
    this.links.set(userId, link);
    return link;
  }

  private async handle(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const text = req.method === 'GET' ? '' : new TextDecoder().decode(await req.arrayBuffer());
    const isJson = req.headers.get('content-type')?.includes('application/json') ?? false;
    const call: Call = {
      host: url.hostname, method: req.method, path: url.pathname, query: url.searchParams,
      auth: req.headers.get('authorization'), userAgent: req.headers.get('user-agent'),
      json: isJson && text ? JSON.parse(text) : null, form: !isJson && text ? new URLSearchParams(text) : null,
    };
    this.calls.push(call);
    if (url.hostname === 'gateway.test') return this.gateway(call);
    if (url.hostname === 'www.strava.com') return this.strava(call);
    throw new Error(`unexpected fetch ${req.url}`);
  }

  private gateway(call: Call): Response | Promise<Response> {
    if (call.auth !== `Bearer ${GATEWAY_KEY}`) return Response.json({ error: 'unauthorized' }, { status: 401 });
    if (call.path === '/v1/token') {
      const override = this.tokenOverrides.shift();
      if (override) return override(call);
      const user = String(call.json?.client_user);
      const link = this.links.get(user);
      if (!link) return Response.json({ error: 'not_connected' }, { status: 404 });
      const required = (call.json?.require_scopes as string[] | undefined) ?? [];
      if (!required.every((s) => link.scopes.includes(s))) {
        return Response.json({ error: 'insufficient_scope', granted: link.scopes }, { status: 403 });
      }
      this.tokenSerial += 1;
      return Response.json({
        access_token: `access-${this.tokenSerial}`, expires_at: Math.floor(Date.now() / 1000) + 6 * 3600,
        athlete_id: link.athlete_id, scopes: link.scopes,
      });
    }
    const override = this.gatewayOverrides.shift();
    if (override) return override(call);
    if (call.path === '/v1/connect-ticket' && call.method === 'POST') {
      return Response.json({ ticket: 'tkt', connect_url: `${GATEWAY}/connect?ticket=tkt&return=${encodeURIComponent(String(call.json?.return))}` });
    }
    if (call.path === '/v1/link' && call.method === 'GET') {
      const link = this.links.get(call.query.get('client_user') ?? '');
      return Response.json(link ? { connected: true, ...link } : { connected: false });
    }
    if (call.path === '/v1/link' && call.method === 'DELETE') {
      this.links.delete(String(call.json?.client_user));
      return new Response(null, { status: 204 });
    }
    return Response.json({ error: 'not_found' }, { status: 404 });
  }

  private strava(call: Call): Response | Promise<Response> {
    if (call.method === 'GET' && call.path === '/api/v3/athlete/activities') {
      const override = this.listOverrides.shift();
      if (override) return override(call);
      const after = Number(call.query.get('after') ?? 0);
      const before = Number(call.query.get('before') ?? Number.MAX_SAFE_INTEGER);
      const perPage = Number(call.query.get('per_page') ?? 30);
      return Response.json(this.activities
        .filter((a) => Date.parse(a.start_date) / 1000 > after && Date.parse(a.start_date) / 1000 < before)
        .slice(0, perPage));
    }
    const override = this.stravaOverrides.shift();
    if (override) return override(call);
    if (call.method === 'POST' && call.path === '/api/v3/activities') {
      const a = this.record(call);
      return Response.json({ id: a.id, name: a.name }, { status: 201 });
    }
    return Response.json({ message: 'not found' }, { status: 404 });
  }
}

const app = buildApp();

/** Calls the app with an ExecutionContext and waits for its waitUntil work (the post-sync upload). */
export async function call(token: string | null, path: string, init: RequestInit & { json?: unknown } = {}, e: Env = stravaEnv): Promise<Response> {
  const headers = new Headers(init.headers);
  if (token) headers.set('Authorization', `Bearer ${token}`);
  let body = init.body;
  if (init.json !== undefined) {
    headers.set('Content-Type', 'application/json');
    body = JSON.stringify(init.json);
  }
  const ctx = createExecutionContext();
  const res = await app.request(path, { ...init, headers, body }, e, ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

/** Links the user at the fake gateway and records the connection the way the app's status call does. */
export async function connect(token: string, userId: string, fake: FakeServices, p: Partial<FakeLink> = {}): Promise<void> {
  fake.link(userId, p);
  const res = await call(token, '/v1/strava?refresh=1');
  if (res.status !== 200) throw new Error(`status ${res.status}`);
}

export async function insertExercise(userId: string, id: string, p: { name?: string; category?: string; tracking?: string } = {}): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO exercises (id, user_id, name, source, category, equipment, mechanic, instructions, tracking_type,
       bw_factor, eccentric_heavy, straight_arm, muscles, media, aliases, created_at, updated_at, server_seq)
     VALUES (?, ?, ?, 'custom', ?, '[]', NULL, '[]', ?, NULL, 0, 0, '[]', '[]', '[]', ?, ?, 1)`,
  ).bind(id, userId, p.name ?? id, p.category ?? 'strength', p.tracking ?? 'weight_reps', now, now).run();
}

export type Change = { table: string; row: Record<string, unknown> };
export interface PushedWorkout { workoutId: string; changes: Change[] }

/** Sync rows for a workout with one exercise. `endedAt` null leaves it live. */
export function workoutRows(p: {
  exerciseId: string; name?: string; startedAt?: string; endedAt?: string | null; source?: string;
  sets: { weight_kg?: number; reps?: number; type?: string }[];
}): PushedWorkout {
  const workoutId = uuidv7();
  const wexId = uuidv7();
  const startedAt = p.startedAt ?? new Date(Date.now() - 3_600_000).toISOString();
  const updated_at = new Date().toISOString();
  return {
    workoutId,
    changes: [
      { table: 'workouts', row: { id: workoutId, name: p.name ?? 'Push day', started_at: startedAt,
        ended_at: p.endedAt === undefined ? new Date(Date.parse(startedAt) + 3_000_000).toISOString() : p.endedAt,
        source: p.source ?? 'app', updated_at } },
      { table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: p.exerciseId, sort: 0, updated_at } },
      ...p.sets.map((s, i) => ({ table: 'sets', row: {
        id: uuidv7(), workout_exercise_id: wexId, sort: i, type: s.type ?? 'normal', weight_kg: s.weight_kg ?? null,
        reps: s.reps ?? null, updated_at,
      } })),
    ],
  };
}

export function push(token: string, changes: Change[], e: Env = stravaEnv): Promise<Response> {
  return call(token, '/v1/sync', { method: 'POST', json: { cursor: 0, changes } }, e);
}

/** Sets user_settings.preferences.strava_auto_upload, as the app's Settings toggle syncs it. */
export async function setAutoUpload(userId: string, on: boolean): Promise<void> {
  const res = await applyChanges(env.DB, userId, [{ table: 'user_settings', row: {
    id: userId, updated_at: new Date().toISOString(), preferences: { track_rir: true, strava_auto_upload: on },
  } }]);
  if (res.rejected.length > 0) throw new Error(JSON.stringify(res.rejected));
}

export interface UploadRow {
  status: string; strava_activity_id: string | null; attempts: number; next_attempt_at: number | null; last_error: string | null;
  sent_at: number | null; dedupe_check: string | null; claim_id: string | null;
}

export function uploadRow(workoutId: string): Promise<UploadRow | null> {
  return env.DB.prepare('SELECT * FROM strava_uploads WHERE workout_id = ?').bind(workoutId).first<UploadRow>();
}
