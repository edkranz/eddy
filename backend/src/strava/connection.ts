import type { Env } from '../env';
import { nowIso } from '../lib/time';
import { parseJsonColumn } from '../lib/json';
import { clearTokenCache, gatewayConfig, getLink, type GatewayLink, UPLOAD_SCOPE } from './gateway';

/** Synced preferences key (user_settings.preferences): false turns auto-upload off. Absent = on. */
export const AUTO_UPLOAD_PREF = 'strava_auto_upload';
/** Synced preferences key: { strength, mobility, gtg }, each feed | hidden | off. Absent or unknown = feed. */
export const VISIBILITY_PREF = 'strava_visibility';
export type UploadKind = 'strength' | 'mobility' | 'gtg';
export type StravaVisibility = 'feed' | 'hidden' | 'off';
const VISIBILITIES: readonly StravaVisibility[] = ['feed', 'hidden', 'off'];
export const UPLOAD_KINDS: readonly UploadKind[] = ['strength', 'mobility', 'gtg'];
/** How long a gateway link check is reused for GET /v1/strava (opening Settings twice costs one gateway call). */
export const STATUS_TTL_MS = 60_000;

export type ReconnectReason = 'not_connected' | 'insufficient_scope';

export interface ConnectionRow {
  user_id: string;
  athlete_id: string;
  athlete_name: string | null;
  scopes: string;
  connected_at: string;
  needs_reconnect: ReconnectReason | null;
  checked_at: number;
}

/** GET /v1/strava. `available` is false when the gateway key is unset or the gateway can't be reached. */
export interface StravaStatus {
  available: boolean;
  connected: boolean;
  athlete_name: string | null;
  connected_at: string | null;
  /** Uploads stopped: the athlete must connect again (a permission was unticked, or Strava revoked access). */
  needs_reconnect: boolean;
}

export function loadConnection(db: D1Database, userId: string): Promise<ConnectionRow | null> {
  return db.prepare('SELECT * FROM strava_connections WHERE user_id = ?').bind(userId).first<ConnectionRow>();
}

/**
 * The connection and the user's preferences in ONE query (the sender reads both for every row): null without a
 * connection, `preferences` {} without settings (or deleted ones), as loadPreferences reads them.
 */
export async function loadConnectionAndPreferences(
  db: D1Database, userId: string,
): Promise<{ conn: ConnectionRow; preferences: Record<string, unknown> } | null> {
  const row = await db.prepare(
    `SELECT c.*, s.preferences AS preferences_json FROM strava_connections c
     LEFT JOIN user_settings s ON s.id = c.user_id AND s.user_id = c.user_id AND s.deleted_at IS NULL WHERE c.user_id = ?`,
  ).bind(userId).first<ConnectionRow & { preferences_json: string | null }>();
  if (!row) return null;
  const { preferences_json: raw, ...conn } = row;
  let preferences: unknown = null;
  try {
    preferences = raw === null ? null : parseJsonColumn<unknown>(raw);
  } catch {
    // unreadable preferences read as none
  }
  return { conn, preferences: preferences && typeof preferences === 'object' && !Array.isArray(preferences) ? (preferences as Record<string, unknown>) : {} };
}

/**
 * What the athlete chose for each kind of upload (user_settings.preferences.strava_visibility): feed (the default),
 * hidden (uploaded, then hidden from the home feed) or off (not uploaded). strava_auto_upload stays the master switch.
 */
export function stravaVisibility(prefs: Record<string, unknown>): Record<UploadKind, StravaVisibility> {
  const raw = prefs[VISIBILITY_PREF];
  const chosen = raw && typeof raw === 'object' && !Array.isArray(raw) ? (raw as Record<string, unknown>) : {};
  const pick = (kind: UploadKind): StravaVisibility => {
    const v = chosen[kind];
    return VISIBILITIES.find((x) => x === v) ?? 'feed';
  };
  return { strength: pick('strength'), mobility: pick('mobility'), gtg: pick('gtg') };
}

/** Saves what the gateway reported. needs_reconnect follows the granted scopes: a fresh connect clears it. */
async function saveLink(db: D1Database, userId: string, link: Extract<GatewayLink, { connected: true }>, now: number): Promise<ConnectionRow> {
  const row: ConnectionRow = {
    user_id: userId,
    athlete_id: String(link.athlete_id),
    athlete_name: link.name,
    scopes: link.scopes.join(','),
    connected_at: new Date(link.connected_at * 1000).toISOString(),
    needs_reconnect: link.scopes.includes(UPLOAD_SCOPE) ? null : 'insufficient_scope',
    checked_at: now,
  };
  await db.prepare(
    `INSERT INTO strava_connections (user_id, athlete_id, athlete_name, scopes, connected_at, needs_reconnect, checked_at, updated_at)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
     ON CONFLICT(user_id) DO UPDATE SET athlete_id = ?2, athlete_name = ?3, scopes = ?4, connected_at = ?5,
       needs_reconnect = ?6, checked_at = ?7, updated_at = ?8`,
  ).bind(row.user_id, row.athlete_id, row.athlete_name, row.scopes, row.connected_at, row.needs_reconnect, row.checked_at, nowIso()).run();
  return row;
}

/** The user is no longer linked: forget the connection and stop their queued uploads. */
export async function forgetConnection(db: D1Database, userId: string, reason: string): Promise<void> {
  const at = nowIso();
  await db.batch([
    db.prepare('DELETE FROM strava_connections WHERE user_id = ?').bind(userId),
    db.prepare(
      `UPDATE strava_uploads SET status = 'skipped', last_error = ?, next_attempt_at = NULL, updated_at = ?
       WHERE user_id = ? AND status = 'pending'`,
    ).bind(reason, at, userId),
    db.prepare(
      `UPDATE strava_gtg_uploads SET status = 'skipped', last_error = ?, next_attempt_at = NULL, updated_at = ?
       WHERE user_id = ? AND status = 'pending'`,
    ).bind(reason, at, userId),
  ]);
  clearTokenCache(userId);
}

/** An upload hit 404 not_connected / 403 insufficient_scope: flag it and let the next status call re-check. */
export async function markNeedsReconnect(db: D1Database, userId: string, reason: ReconnectReason): Promise<void> {
  await db.prepare('UPDATE strava_connections SET needs_reconnect = ?, checked_at = 0, updated_at = ? WHERE user_id = ?')
    .bind(reason, nowIso(), userId).run();
}

const unavailable: StravaStatus = { available: false, connected: false, athlete_name: null, connected_at: null, needs_reconnect: false };

function fromRow(row: ConnectionRow): StravaStatus {
  return {
    available: true,
    connected: true,
    athlete_name: row.athlete_name,
    connected_at: row.connected_at,
    needs_reconnect: row.needs_reconnect !== null,
  };
}

/**
 * The user's Strava status: the gateway's GET /v1/link, cached for STATUS_TTL_MS unless `refresh` (the app asks for a
 * fresh check right after the connect callback). A gateway failure falls back to the last known link.
 */
export async function stravaStatus(env: Env, userId: string, opts: { refresh?: boolean; now?: number } = {}): Promise<StravaStatus> {
  const config = gatewayConfig(env);
  if (!config) return unavailable;
  const now = opts.now ?? Date.now();
  const row = await loadConnection(env.DB, userId);
  if (row && !opts.refresh && now - row.checked_at < STATUS_TTL_MS) return fromRow(row);
  let link: GatewayLink;
  try {
    link = await getLink(config, userId);
  } catch (err) {
    console.warn(JSON.stringify({ msg: 'strava link check failed', user_id: userId, error: String(err) }));
    return row ? fromRow(row) : unavailable;
  }
  if (!link.connected) {
    if (row) await forgetConnection(env.DB, userId, 'not_connected');
    return { ...unavailable, available: true };
  }
  return fromRow(await saveLink(env.DB, userId, link, now));
}
