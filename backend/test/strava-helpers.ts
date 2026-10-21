// A fake Strava gateway and a fake Strava API for the upload tests: stubs global fetch, records every call, and
// answers like the real services. Nothing here reaches the network.
import { createExecutionContext, env, waitOnExecutionContext } from 'cloudflare:test';
import { vi } from 'vitest';
import { buildApp } from '../src/app';
import type { Env } from '../src/env';
import { uuidv7 } from '../src/lib/ids';
import { localToUtcIso } from '../src/lib/time';
import { startDateLocal, type StrengthFile } from '../src/strava/activity';
import { applyChanges } from '../src/sync/service';
import { createTestUser } from './helpers';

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
  /** A multipart POST /uploads: its text fields, the file's name and the parsed file. */
  upload: { fields: Record<string, string>; filename: string; file: StrengthFile } | null;
}

export interface FakeLink { athlete_id: number; name: string | null; scopes: string[]; connected_at: number }

/**
 * An activity on the fake Strava account. A manual one's start_date is start_date_local read in the athlete's Strava
 * time zone; an uploaded one's comes from the file (external_id is the upload's).
 */
export interface FakeActivity {
  id: number; name: string; sport_type: string; start_date: string; start_date_local: string; elapsed_time: number; manual: boolean;
  external_id?: string;
  /** Hidden from followers' home feeds (PUT /activities/:id with hide_from_home). */
  hide_from_home?: boolean;
}

/** A file Strava took: it answers "still processing" `pollsLeft` more times, then ends with `error` or an activity. */
export interface FakeUpload { id: string; external_id: string; call: Call; pollsLeft: number; error: string | null; activityId: number | null }

const PROCESSING = 'Your activity is still being processed.';

/** Strava's upload status body, with the ids as bare JSON integers (64-bit ones too) the way Strava writes them. */
export function uploadBody(u: { id: string | null; external_id?: string | null; error?: string | null; status: string; activity_id?: string | number | null }): string {
  const id = u.id ?? 'null';
  return `{"id": ${id}, "id_str": ${u.id === null ? 'null' : `"${u.id}"`}, "external_id": ${JSON.stringify(u.external_id ?? null)}, ` +
    `"error": ${JSON.stringify(u.error ?? null)}, "status": ${JSON.stringify(u.status)}, "activity_id": ${u.activity_id ?? 'null'}}`;
}

export const uploadResponse = (u: Parameters<typeof uploadBody>[0], status = 200): Response =>
  new Response(uploadBody(u), { status, headers: { 'Content-Type': 'application/json' } });

type Answer = (call: Call) => Response | Promise<Response>;

export class FakeServices {
  calls: Call[] = [];
  links = new Map<string, FakeLink>();
  /** One-off answers for POST /v1/token, consumed first in, first out. */
  tokenOverrides: Answer[] = [];
  /** One-off answers for Strava's POST /activities. */
  stravaOverrides: Answer[] = [];
  /** One-off answers for Strava's POST /uploads. */
  uploadOverrides: Answer[] = [];
  /** One-off answers for Strava's GET /uploads/:id. */
  pollOverrides: Answer[] = [];
  /** How many polls a new upload answers "still processing" before it is ready. */
  processingPolls = 0;
  /** Processing errors the next uploads end with (Strava refusing the file), first in, first out. */
  fileErrors: string[] = [];
  /** Files Strava took, by upload id. Upload ids start past 2^53, as Strava warns they will. */
  stravaUploads = new Map<string, FakeUpload>();
  nextUploadId = 9_007_199_254_740_993n;
  /** One-off answers for Strava's GET /athlete/activities (the duplicate check). */
  listOverrides: Answer[] = [];
  /** One-off answers for Strava's PUT /activities/:id (the hide from the feed). */
  hideOverrides: Answer[] = [];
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
  get uploads(): Call[] { return this.calls.filter((c) => c.host === 'www.strava.com' && c.method === 'POST' && c.path === '/api/v3/uploads'); }
  get polls(): Call[] { return this.calls.filter((c) => c.host === 'www.strava.com' && c.method === 'GET' && c.path.startsWith('/api/v3/uploads/')); }
  /** Strava's PUT /activities/:id calls (hideActivity). */
  get hides(): Call[] { return this.calls.filter((c) => c.host === 'www.strava.com' && c.method === 'PUT' && c.path.startsWith('/api/v3/activities/')); }
  /** Both kinds of send: uploads and manual creates. */
  get sends(): Call[] { return this.calls.filter((c) => c.host === 'www.strava.com' && c.method === 'POST'); }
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

  /** Strava takes the next file and makes its activity at once, but Eddy never sees the answer. */
  loseNextUpload(how: 'network' | 'timeout' | 502 | 'no_id'): void {
    this.uploadOverrides.push((call) => {
      const u = this.take(call);
      u.pollsLeft = 0;
      this.ready(u);
      if (how === 'network') throw new TypeError('Network connection lost');
      if (how === 'timeout') throw new DOMException('The operation timed out', 'TimeoutError');
      if (how === 'no_id') return new Response('', { status: 201 });
      return Response.json({ message: 'Bad Gateway' }, { status: how });
    });
  }

  /** Records a file Strava took. */
  take(call: Call): FakeUpload {
    const u: FakeUpload = {
      id: String(this.nextUploadId++), external_id: call.upload!.fields.external_id!, call, pollsLeft: this.processingPolls,
      error: this.fileErrors.shift() ?? null, activityId: null,
    };
    this.stravaUploads.set(u.id, u);
    return u;
  }

  /** Processes a file: Strava's duplicate check on external_id, else a new activity from the file. */
  private ready(u: FakeUpload): void {
    if (u.error !== null || u.activityId !== null) return;
    const twin = this.activities.find((a) => a.external_id === u.external_id);
    if (twin) {
      u.error = `${u.call.upload!.filename} duplicate of activity ${twin.id}`;
      return;
    }
    const { fields, file } = u.call.upload!;
    const activity: FakeActivity = {
      id: this.nextActivityId++, name: fields.name!, sport_type: fields.sport_type!, start_date: file.start_time,
      start_date_local: startDateLocal(file.start_time, this.athleteTimeZone), elapsed_time: file.elapsed_time, manual: false,
      external_id: u.external_id,
    };
    this.activities.push(activity);
    u.activityId = activity.id;
  }

  private status(u: FakeUpload): Response {
    if (u.pollsLeft > 0) {
      u.pollsLeft -= 1;
      return uploadResponse({ id: u.id, external_id: `${u.external_id}.json`, status: PROCESSING });
    }
    this.ready(u);
    if (u.error !== null) {
      return uploadResponse({ id: u.id, external_id: `${u.external_id}.json`, error: u.error, status: 'There was an error processing your activity.' });
    }
    return uploadResponse({ id: u.id, external_id: `${u.external_id}.json`, status: 'Your activity is ready.', activity_id: u.activityId });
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
    const isMultipart = req.headers.get('content-type')?.includes('multipart/form-data') ?? false;
    let upload: Call['upload'] = null;
    let text = '';
    if (isMultipart) {
      const data = await req.formData();
      const fields: Record<string, string> = {};
      let file: File | null = null;
      for (const [k, v] of data) {
        if (typeof v === 'string') fields[k] = v;
        else file = v;
      }
      upload = { fields, filename: file?.name ?? '', file: JSON.parse(file ? await file.text() : 'null') as StrengthFile };
    } else if (req.method !== 'GET') {
      text = new TextDecoder().decode(await req.arrayBuffer());
    }
    const isJson = req.headers.get('content-type')?.includes('application/json') ?? false;
    const call: Call = {
      host: url.hostname, method: req.method, path: url.pathname, query: url.searchParams,
      auth: req.headers.get('authorization'), userAgent: req.headers.get('user-agent'),
      json: isJson && text ? JSON.parse(text) : null, form: !isJson && text ? new URLSearchParams(text) : null, upload,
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
    if (call.method === 'POST' && call.path === '/api/v3/uploads') {
      const override = this.uploadOverrides.shift();
      if (override) return override(call);
      const u = this.take(call);
      return uploadResponse({ id: u.id, external_id: `${u.external_id}.json`, status: PROCESSING }, 201);
    }
    if (call.method === 'GET' && call.path.startsWith('/api/v3/uploads/')) {
      const override = this.pollOverrides.shift();
      if (override) return override(call);
      const u = this.stravaUploads.get(call.path.slice('/api/v3/uploads/'.length));
      return u ? this.status(u) : Response.json({ message: 'Record Not Found' }, { status: 404 });
    }
    if (call.method === 'PUT' && call.path.startsWith('/api/v3/activities/')) {
      const override = this.hideOverrides.shift();
      if (override) return override(call);
      const a = this.activities.find((x) => String(x.id) === call.path.slice('/api/v3/activities/'.length));
      if (!a) return Response.json({ message: 'Record Not Found' }, { status: 404 });
      if (typeof call.json?.hide_from_home === 'boolean') a.hide_from_home = call.json.hide_from_home;
      return Response.json({ id: a.id, name: a.name, hide_from_home: a.hide_from_home ?? false, private: false });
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

export async function insertExercise(
  userId: string, id: string,
  p: { name?: string; category?: string; tracking?: string; muscles?: { muscle_id: string; role: string }[]; equipment?: string[] } = {},
): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO exercises (id, user_id, name, source, category, equipment, mechanic, instructions, tracking_type,
       bw_factor, eccentric_heavy, straight_arm, muscles, media, aliases, created_at, updated_at, server_seq)
     VALUES (?, ?, ?, 'custom', ?, ?, NULL, '[]', ?, NULL, 0, 0, ?, '[]', '[]', ?, ?, 1)`,
  ).bind(id, userId, p.name ?? id, p.category ?? 'strength', JSON.stringify(p.equipment ?? []), p.tracking ?? 'weight_reps',
    JSON.stringify(p.muscles ?? []), now, now).run();
}

export type Change = { table: string; row: Record<string, unknown> };
export interface PushedWorkout { workoutId: string; changes: Change[] }

export type SetInput = Partial<Record<'weight_kg' | 'reps' | 'hold_s' | 'duration_s' | 'distance_m' | 'added_kg' | 'assist_kg', number>>
  & { type?: string; side?: string; completed_at?: string; is_max_test?: boolean };

/** Sync rows for a workout with one exercise (and any `more`, in order). `endedAt` null leaves it live. */
export function workoutRows(p: {
  exerciseId: string; name?: string; startedAt?: string; endedAt?: string | null; source?: string;
  sets: SetInput[]; more?: { exerciseId: string; sets: SetInput[] }[];
}): PushedWorkout {
  const workoutId = uuidv7();
  const startedAt = p.startedAt ?? new Date(Date.now() - 3_600_000).toISOString();
  const updated_at = new Date().toISOString();
  const entries = [{ exerciseId: p.exerciseId, sets: p.sets }, ...(p.more ?? [])];
  return {
    workoutId,
    changes: [
      { table: 'workouts', row: { id: workoutId, name: p.name ?? 'Push day', started_at: startedAt,
        ended_at: p.endedAt === undefined ? new Date(Date.parse(startedAt) + 3_000_000).toISOString() : p.endedAt,
        source: p.source ?? 'app', updated_at } },
      ...entries.flatMap((e, k) => {
        const wexId = uuidv7();
        return [
          { table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: e.exerciseId, sort: k, updated_at } },
          ...e.sets.map((s, i) => ({ table: 'sets', row: {
            id: uuidv7(), workout_exercise_id: wexId, sort: i, type: 'normal', weight_kg: null, reps: null, ...s, updated_at,
          } })),
        ];
      }),
    ],
  };
}

export function push(token: string, changes: Change[], e: Env = stravaEnv): Promise<Response> {
  return call(token, '/v1/sync', { method: 'POST', json: { cursor: 0, changes } }, e);
}

/** Sets user_settings.preferences.strava_auto_upload, as the app's Settings toggle syncs it. */
export function setAutoUpload(userId: string, on: boolean): Promise<void> {
  return setPreferences(userId, { track_rir: true, strava_auto_upload: on });
}

/** Sets user_settings.preferences.strava_visibility, as Settings › Strava syncs it (#27 - Strava visibility per type). */
export function setVisibility(userId: string, visibility: Record<string, string>): Promise<void> {
  return setPreferences(userId, { track_rir: true, strava_visibility: visibility });
}

async function setPreferences(userId: string, preferences: Record<string, unknown>): Promise<void> {
  const res = await applyChanges(env.DB, userId, [{ table: 'user_settings', row: {
    id: userId, updated_at: new Date().toISOString(), preferences,
  } }]);
  if (res.rejected.length > 0) throw new Error(JSON.stringify(res.rejected));
}

export interface UploadRow {
  status: string; strava_activity_id: string | null; attempts: number; next_attempt_at: number | null; last_error: string | null;
  sent_at: number | null; dedupe_check: string | null; claim_id: string | null; strava_upload_id: string | null;
  sent_as: 'file' | 'manual' | null; file_error: string | null; hide_from_home: number; hidden: 'done' | 'failed' | null;
}

export function uploadRow(workoutId: string): Promise<UploadRow | null> {
  return env.DB.prepare('SELECT * FROM strava_uploads WHERE workout_id = ?').bind(workoutId).first<UploadRow>();
}

/** A GTG program row, written straight to D1 (the upload tests need no sync round trip). */
export async function insertGtgProgram(userId: string, p: {
  id: string; exerciseId: string; windowStart?: string; windowEnd?: string; weekdays?: number[]; active?: boolean;
}): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO gtg_programs (id, exercise_id, reps_per_set, window_start, window_end, interval_min, weekdays, active,
       user_id, created_at, updated_at, server_seq) VALUES (?, ?, 5, ?, ?, 60, ?, ?, ?, ?, ?, 1)`,
  ).bind(p.id, p.exerciseId, p.windowStart ?? '08:00', p.windowEnd ?? '16:00', JSON.stringify(p.weekdays ?? [1, 2, 3, 4, 5, 6, 7]),
    p.active === false ? 0 : 1, userId, now, now).run();
}

/** GTG sets of one program, written straight to D1: done with 5 reps unless given. */
export async function insertGtgSets(userId: string, programId: string, exerciseId: string, sets: {
  at: string; reps?: number; status?: 'done' | 'skipped'; deleted?: boolean;
}[]): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.batch(sets.map((s) => env.DB.prepare(
    `INSERT INTO gtg_sets (id, program_id, exercise_id, reps, status, at, user_id, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)`,
  ).bind(uuidv7(), programId, exerciseId, s.reps ?? 5, s.status ?? 'done', s.at, userId, now, now, s.deleted ? now : null)));
}

/** A connected Sydney user with a Pull-up GTG program (08:00–16:00 every day unless `window`) and the given done sets. */
export async function gtgUser(fake: FakeServices, opts: {
  sets?: { at: string; reps?: number; status?: 'done' | 'skipped' }[]; connectedAt?: string | null; window?: [string, string];
} = {}): Promise<{ userId: string; accessToken: string; programId: string; exerciseId: string }> {
  const { userId, accessToken } = await createTestUser();
  if (opts.connectedAt !== null) {
    await connect(accessToken, userId, fake, { connected_at: Math.floor(Date.parse(opts.connectedAt ?? '2026-10-01T00:00:00Z') / 1000) });
  }
  await env.DB.prepare("UPDATE user_settings SET timezone = 'Australia/Sydney' WHERE id = ?").bind(userId).run();
  const exerciseId = `gtg-pull-${crypto.randomUUID()}`;
  await insertExercise(userId, exerciseId, { name: 'Pull-up', category: 'calisthenics', tracking: 'bodyweight_reps' });
  const programId = uuidv7();
  await insertGtgProgram(userId, { id: programId, exerciseId, windowStart: opts.window?.[0], windowEnd: opts.window?.[1] });
  if (opts.sets?.length) await insertGtgSets(userId, programId, exerciseId, opts.sets);
  return { userId, accessToken, programId, exerciseId };
}

export interface GtgUploadRow {
  gtg_day: string; status: string; attempts: number; strava_activity_id: string | null; last_error: string | null;
  sent_as: 'file' | 'manual' | null; claim_id: string | null; next_attempt_at: number | null; hide_from_home: number;
  hidden: 'done' | 'failed' | null;
}

export async function gtgUploadRows(userId: string): Promise<GtgUploadRow[]> {
  const { results } = await env.DB.prepare('SELECT * FROM strava_gtg_uploads WHERE user_id = ? ORDER BY gtg_day').bind(userId).all<GtgUploadRow>();
  return results;
}
