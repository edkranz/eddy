import { env } from 'cloudflare:test';
import { api, authed } from './helpers';

export interface ActivityInsert {
  id: string;
  hk_uuid?: string;
  type?: string;
  started_at: string;
  ended_at: string;
  distance_m?: number | null;
  hr_avg?: number | null;
  hr_max?: number | null;
  ascent_m?: number | null;
  descent_m?: number | null;
  intensity_override?: string | null;
  deleted_at?: string | null;
  meta?: unknown;
  duplicate_of?: string | null;
}

/** Writes an activities row straight into D1 (bypasses sync validation, so tests can store bad rows). */
export async function insertActivity(userId: string, a: ActivityInsert): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO activities (id, hk_uuid, type, started_at, ended_at, distance_m, hr_avg, hr_max, ascent_m, descent_m,
       intensity_override, user_id, created_at, updated_at, deleted_at, meta, duplicate_of, server_seq)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
  )
    .bind(
      a.id, a.hk_uuid ?? `hk-${a.id}`, a.type ?? 'run', a.started_at, a.ended_at,
      a.distance_m ?? null, a.hr_avg ?? null, a.hr_max ?? null, a.ascent_m ?? null, a.descent_m ?? null,
      a.intensity_override ?? null, userId, now, now, a.deleted_at ?? null,
      a.meta === undefined || a.meta === null ? null : JSON.stringify(a.meta), a.duplicate_of ?? null,
    )
    .run();
}

export interface HealthSettings {
  timezone?: string;
  preferred_training_time?: string;
  sex?: string | null;
  birth_year?: number | null;
  hr_rest?: number | null;
  hr_max?: number | null;
}

/** Upserts the user's settings row with the HR-related fields used by M6 tests. */
export async function setHealthSettings(userId: string, s: HealthSettings): Promise<void> {
  const now = new Date().toISOString();
  await env.DB.prepare(
    `INSERT INTO user_settings (id, timezone, preferred_training_time, sex, birth_year, hr_rest, hr_max,
       plates, bands, preferences, user_id, created_at, updated_at)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, '[]', '[]', '{}', ?1, ?8, ?8)
     ON CONFLICT(id) DO UPDATE SET timezone = excluded.timezone,
       preferred_training_time = excluded.preferred_training_time, sex = excluded.sex,
       birth_year = excluded.birth_year, hr_rest = excluded.hr_rest, hr_max = excluded.hr_max`,
  )
    .bind(
      userId, s.timezone ?? 'Australia/Sydney', s.preferred_training_time ?? '07:00',
      s.sex ?? null, s.birth_year ?? null, s.hr_rest ?? null, s.hr_max ?? null, now,
    )
    .run();
}

/** POST /v1/sync as the token's user (in-process app, like the other REST tests). */
export async function syncAs(token: string, body: unknown): Promise<{ status: number; json: any }> {
  const res = await authed(api, token)('/v1/sync', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  });
  return { status: res.status, json: await res.json() };
}
