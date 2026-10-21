/**
 * Strava's own API, called with an access token from the gateway. Nothing here logs or returns a token: error
 * messages carry the status and Strava's (token-free) error body only.
 */

export const STRAVA_API_URL = 'https://www.strava.com/api/v3';
const CREATE_TIMEOUT_MS = 20_000;
const LIST_TIMEOUT_MS = 10_000;
const POLL_TIMEOUT_MS = 5_000;

export class StravaHttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
    /** For 429: when Strava's rate-limit window resets (epoch ms). */
    readonly retryAt?: number,
    /**
     * The request may have been carried out even though Eddy saw no success: a network error or timeout after
     * sending, a 5xx, or a 2xx without an activity or upload id. Only a create or an upload can be ambiguous.
     */
    readonly ambiguous = false,
  ) {
    super(message);
    this.name = 'StravaHttpError';
  }
}

/**
 * POST /activities (createActivity, a manual activity; scope activity:write; form fields; 201 on success). Strava's
 * reference lists name, sport_type, start_date_local and elapsed_time as required, plus optional type, description,
 * distance, trainer and commute. There is no external_id or idempotency key here (Strava only takes an external_id on
 * POST /uploads, a file upload), so a create whose answer was lost is checked with findActivity before it is re-sent.
 * Eddy sends a manual activity only when Strava refuses the workout's strength file (uploadActivity).
 */
export interface CreateActivity {
  name: string;
  sport_type: string;
  /** Local wall-clock time; Strava ignores the trailing Z. */
  start_date_local: string;
  elapsed_time: number;
  description: string;
  trainer: boolean;
}

const FIFTEEN_MIN_MS = 15 * 60_000;
const DAY_MS = 86_400_000;

function pair(v: string | null): [number, number] | null {
  const parts = (v ?? '').split(',').map((s) => Number(s.trim()));
  return parts.length === 2 && parts.every(Number.isFinite) ? [parts[0]!, parts[1]!] : null;
}

function dailySpent(headers: Headers, prefix: 'X-RateLimit' | 'X-ReadRateLimit'): boolean {
  const limit = pair(headers.get(`${prefix}-Limit`));
  const usage = pair(headers.get(`${prefix}-Usage`));
  return !!limit && !!usage && usage[1] >= limit[1];
}

/**
 * When to try again after a Strava 429. Strava counts requests in fixed 15-minute windows (:00, :15, :30, :45) and per
 * UTC day, overall (`X-RateLimit-*`) and for reads (`X-ReadRateLimit-*`: every endpoint but the uploads and activity
 * create). A daily usage at or past its limit means wait for midnight UTC.
 */
export function rateLimitRetryAt(headers: Headers, now: number): number {
  if (dailySpent(headers, 'X-RateLimit') || dailySpent(headers, 'X-ReadRateLimit')) return Math.floor(now / DAY_MS) * DAY_MS + DAY_MS + 5_000;
  return Math.floor(now / FIFTEEN_MIN_MS) * FIFTEEN_MIN_MS + FIFTEEN_MIN_MS + 5_000;
}

async function body(res: Response): Promise<string> {
  try {
    return await res.text();
  } catch {
    return ''; // body unreadable: the status says enough
  }
}

function failed(res: Response, text: string, what: string, now: number, ambiguous: boolean): StravaHttpError {
  const detail = text.slice(0, 200);
  const retryAt = res.status === 429 ? rateLimitRetryAt(res.headers, now) : undefined;
  return new StravaHttpError(res.status, `Strava ${what} failed: HTTP ${res.status}${detail ? ` ${detail}` : ''}`, retryAt, ambiguous);
}

async function failure(res: Response, what: string, now: number, ambiguous: boolean): Promise<StravaHttpError> {
  return failed(res, await body(res), what, now, ambiguous);
}

/** Creates the activity and returns its Strava id. Throws StravaHttpError (status 0 for a network failure). */
export async function createActivity(accessToken: string, a: CreateActivity, now = Date.now()): Promise<string> {
  const body = new URLSearchParams({
    name: a.name,
    sport_type: a.sport_type,
    start_date_local: a.start_date_local,
    elapsed_time: String(a.elapsed_time),
    description: a.description,
    trainer: a.trainer ? '1' : '0',
  });
  let res: Response;
  try {
    res = await fetch(`${STRAVA_API_URL}/activities`, {
      method: 'POST', headers: { Authorization: `Bearer ${accessToken}` }, body, signal: AbortSignal.timeout(CREATE_TIMEOUT_MS),
    });
  } catch (err) {
    // The request may have reached Strava before the connection dropped or the timeout fired.
    throw new StravaHttpError(0, `Strava create activity failed: ${err instanceof Error ? err.name : 'network error'}`, undefined, true);
  }
  if (!res.ok) throw await failure(res, 'create activity', now, res.status >= 500);
  const json = (await res.json().catch(() => ({}))) as { id?: unknown };
  if (typeof json.id !== 'number' && typeof json.id !== 'string') {
    throw new StravaHttpError(502, 'Strava create activity returned no id', undefined, true);
  }
  return String(json.id);
}

/**
 * POST /uploads (createUpload; scope activity:write; multipart/form-data; 201 on success) with data_type json: the
 * workout's strength file, plus the name, description, sport_type and trainer flag that override what Strava would
 * take from the file. external_id is Eddy's own, stable per workout, so Strava's duplicate check sees a re-sent file.
 */
export interface UploadActivity {
  /** The StrengthFile as JSON. */
  file: string;
  name: string;
  sport_type: string;
  description: string;
  trainer: boolean;
  external_id: string;
}

/**
 * Strava's upload status (POST /uploads answer, GET /uploads/:id). Ids are strings: Strava warns they will outgrow 32
 * bits and a JavaScript number, so the upload id comes from id_str and the activity id from the raw digits.
 */
export interface UploadStatus {
  /** Null only for an upload Strava refused at once without giving it an id. */
  id: string | null;
  /** The activity Strava made from the file, or the one the file duplicates (when the error names it). */
  activityId: string | null;
  /** Strava's processing error (English, may hold HTML), or null. */
  error: string | null;
  /** "Your activity is still being processed.", "Your activity is ready.", "The created activity has been deleted.", … */
  status: string;
  /** Strava already has this activity: the error says "… duplicate of activity N". */
  duplicate: boolean;
}

/** Still processing: no activity, no error, and not deleted on Strava since. */
export function isProcessing(u: UploadStatus): boolean {
  return u.activityId === null && u.error === null && !u.duplicate && !/deleted/i.test(u.status);
}

const ENTITIES: Record<string, string> = { '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'", '&#x27;': "'", '&amp;': '&' };

/**
 * Whether Strava's error says the file duplicates an activity it already has ("eddy-….json duplicate of activity
 * 21234316"; the activity may come as an HTML link, escaped or not), and that activity's id when it gives one.
 */
export function duplicateOf(error: string): { activityId: string | null } | null {
  const text = error.replace(/&(?:lt|gt|quot|#39|#x27|amp);/g, (e) => ENTITIES[e] ?? e);
  const plain = text.replace(/<[^>]*>/g, '');
  if (!/duplicate of/i.test(plain)) return null;
  const m = /duplicate of\s+activity\s+(\d+)/i.exec(plain) ?? /\/activities\/(\d+)/.exec(text);
  return { activityId: m?.[1] ?? null };
}

/** The digits of a top-level integer field, read from the raw body so a 64-bit id keeps every digit. */
function rawId(text: string, key: string): string | null {
  return new RegExp(`"${key}"\\s*:\\s*"?(\\d+)`).exec(text)?.[1] ?? null;
}

/** An upload status from a response body, or null when the body is not one (no id and no error). */
function parseUpload(text: string): UploadStatus | null {
  let json: unknown;
  try {
    json = JSON.parse(text);
  } catch {
    return null;
  }
  if (typeof json !== 'object' || json === null || Array.isArray(json)) return null;
  const o = json as { id_str?: unknown; id?: unknown; error?: unknown; status?: unknown; activity_id?: unknown };
  const id = typeof o.id_str === 'string' && /^\d+$/.test(o.id_str) ? o.id_str : o.id === null || o.id === undefined ? null : rawId(text, 'id');
  const error = typeof o.error === 'string' && o.error.trim() !== '' ? o.error : null;
  if (id === null && error === null) return null;
  const dup = error === null ? null : duplicateOf(error);
  const made = o.activity_id === null || o.activity_id === undefined ? null : rawId(text, 'activity_id');
  return { id, activityId: made ?? dup?.activityId ?? null, error, status: typeof o.status === 'string' ? o.status : '', duplicate: dup !== null };
}

/**
 * Uploads the strength file and returns Strava's first status (usually still processing; poll with getUpload). A
 * refusal Strava reports as an upload status (a 4xx with an error, e.g. a duplicate) is returned, not thrown. Throws
 * StravaHttpError like createActivity: 429 with retryAt; ambiguous for a network error, a timeout, a 5xx or a 2xx
 * without an upload id; any other 4xx means Strava did not take the file.
 */
export async function uploadActivity(accessToken: string, u: UploadActivity, now = Date.now()): Promise<UploadStatus> {
  const form = new FormData();
  form.append('data_type', 'json');
  form.append('name', u.name);
  form.append('sport_type', u.sport_type);
  form.append('description', u.description);
  form.append('trainer', u.trainer ? '1' : '0');
  form.append('external_id', u.external_id);
  form.append('file', new Blob([u.file], { type: 'application/json' }), `${u.external_id}.json`);
  let res: Response;
  try {
    res = await fetch(`${STRAVA_API_URL}/uploads`, {
      method: 'POST', headers: { Authorization: `Bearer ${accessToken}` }, body: form, signal: AbortSignal.timeout(CREATE_TIMEOUT_MS),
    });
  } catch (err) {
    // The file may have reached Strava before the connection dropped or the timeout fired.
    throw new StravaHttpError(0, `Strava upload failed: ${err instanceof Error ? err.name : 'network error'}`, undefined, true);
  }
  const text = await body(res);
  if (res.status === 401 || res.status === 429 || res.status >= 500) throw failed(res, text, 'upload', now, res.status >= 500);
  const status = parseUpload(text);
  if (status?.error) return status; // refused at once, or a duplicate: whatever the HTTP status, Strava made nothing new
  if (!res.ok) throw failed(res, text, 'upload', now, false);
  if (status === null || status.id === null) throw new StravaHttpError(502, 'Strava upload returned no upload id', undefined, true);
  return status;
}

/** GET /uploads/:id: the upload's status now. Throws StravaHttpError (never ambiguous: it only reads). */
export async function getUpload(accessToken: string, uploadId: string, now = Date.now()): Promise<UploadStatus> {
  let res: Response;
  try {
    res = await fetch(`${STRAVA_API_URL}/uploads/${encodeURIComponent(uploadId)}`, {
      headers: { Authorization: `Bearer ${accessToken}` }, signal: AbortSignal.timeout(POLL_TIMEOUT_MS),
    });
  } catch (err) {
    throw new StravaHttpError(0, `Strava upload status failed: ${err instanceof Error ? err.name : 'network error'}`);
  }
  if (!res.ok) throw await failure(res, 'upload status', now, false);
  const status = parseUpload(await body(res));
  if (status === null) throw new StravaHttpError(502, 'Strava upload status returned no upload');
  return status;
}

/**
 * PUT /activities/:id (updateActivityById; scope activity:write, and activity:read_all for an "Only Me" activity) with
 * hide_from_home: Strava's "mute", which keeps the activity on the athlete's profile and out of followers' home feeds
 * (#27 - Strava visibility per type). Neither an upload nor a create takes it. Throws StravaHttpError (never
 * ambiguous: hiding twice is harmless).
 */
export async function hideActivity(accessToken: string, activityId: string, now = Date.now()): Promise<void> {
  let res: Response;
  try {
    res = await fetch(`${STRAVA_API_URL}/activities/${encodeURIComponent(activityId)}`, {
      method: 'PUT', headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ hide_from_home: true }), signal: AbortSignal.timeout(POLL_TIMEOUT_MS),
    });
  } catch (err) {
    throw new StravaHttpError(0, `Strava hide activity failed: ${err instanceof Error ? err.name : 'network error'}`);
  }
  if (!res.ok) throw await failure(res, 'hide activity', now, false);
  await body(res);
}

/** Scopes that let a token list the athlete's activities (activity:read_all also sees "Only Me" ones). */
export const READ_SCOPES: readonly string[] = ['activity:read', 'activity:read_all'];
/** Two starts within this many seconds are the same start. */
export const MATCH_WINDOW_S = 60;
/**
 * Strava reads start_date_local in the athlete's Strava profile time zone, which may not be the one set in Eddy, so
 * the created activity's UTC start can differ from the workout's by up to 26 hours (UTC+14 against UTC−12). The list
 * is filtered on the UTC start, so the window covers that; the match itself is on the local start Eddy sent.
 */
const ZONE_SLACK_S = 26 * 3600;
const PER_PAGE = 200;

interface ListedActivity { id?: unknown; name?: unknown; sport_type?: unknown; start_date?: unknown; start_date_local?: unknown; external_id?: unknown }

function near(a: unknown, b: number): boolean {
  if (typeof a !== 'string') return false;
  const t = Date.parse(a);
  return Number.isFinite(t) && Math.abs(t - b) <= MATCH_WINDOW_S * 1000;
}

/**
 * Whether `listed` is the activity Eddy created for `a`: the same start (the local start Eddy sent, or the workout's UTC
 * start) within MATCH_WINDOW_S, and the same name or the same sport type (the athlete may have renamed it).
 */
export function isSameActivity(listed: ListedActivity, a: CreateActivity, startedAtMs: number): boolean {
  const sameStart = near(listed.start_date_local, Date.parse(a.start_date_local)) || near(listed.start_date, startedAtMs);
  if (!sameStart) return false;
  const sameName = typeof listed.name === 'string' && listed.name.trim() === a.name.trim();
  return sameName || listed.sport_type === a.sport_type;
}

/**
 * GET /athlete/activities (getLoggedInAthleteActivities; scope activity:read, and "Only Me" activities are left out
 * unless the token has activity:read_all; `after` / `before` are epoch seconds on the UTC start). Returns the id of
 * the activity matching `a` with the external_id Strava lists for it (null when it lists none: a manual activity has no
 * external_id, and an activity from another app carries that app's), or null. Throws StravaHttpError (never ambiguous:
 * it only reads).
 */
export interface FoundActivity { id: string; externalId: string | null }
export async function findActivity(accessToken: string, a: CreateActivity, startedAtMs: number, now = Date.now()): Promise<FoundActivity | null> {
  const start = Math.floor(startedAtMs / 1000);
  const query = new URLSearchParams({
    after: String(start - MATCH_WINDOW_S - ZONE_SLACK_S),
    before: String(start + MATCH_WINDOW_S + ZONE_SLACK_S),
    per_page: String(PER_PAGE),
  });
  let res: Response;
  try {
    res = await fetch(`${STRAVA_API_URL}/athlete/activities?${query}`, {
      headers: { Authorization: `Bearer ${accessToken}` }, signal: AbortSignal.timeout(LIST_TIMEOUT_MS),
    });
  } catch (err) {
    throw new StravaHttpError(0, `Strava list activities failed: ${err instanceof Error ? err.name : 'network error'}`);
  }
  if (!res.ok) throw await failure(res, 'list activities', now, false);
  const list = (await res.json().catch(() => null)) as unknown;
  if (!Array.isArray(list)) throw new StravaHttpError(502, 'Strava list activities returned no list');
  const match = (list as ListedActivity[]).find((x) => isSameActivity(x, a, startedAtMs));
  if (!match || (typeof match.id !== 'number' && typeof match.id !== 'string')) return null;
  return { id: String(match.id), externalId: typeof match.external_id === 'string' && match.external_id !== '' ? match.external_id : null };
}
