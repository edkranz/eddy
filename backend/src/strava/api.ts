/**
 * Strava's own API, called with an access token from the gateway. Nothing here logs or returns a token: error
 * messages carry the status and Strava's (token-free) error body only.
 */

export const STRAVA_API_URL = 'https://www.strava.com/api/v3';
const CREATE_TIMEOUT_MS = 20_000;
const LIST_TIMEOUT_MS = 10_000;

export class StravaHttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
    /** For 429: when Strava's rate-limit window resets (epoch ms). */
    readonly retryAt?: number,
    /**
     * The request may have been carried out even though Eddy saw no success: a network error or timeout after
     * sending, a 5xx, or a 2xx without an activity id. Only a create can be ambiguous.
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

async function failure(res: Response, what: string, now: number, ambiguous: boolean): Promise<StravaHttpError> {
  let detail = '';
  try {
    detail = (await res.text()).slice(0, 200);
  } catch {
    // body unreadable: the status says enough
  }
  const retryAt = res.status === 429 ? rateLimitRetryAt(res.headers, now) : undefined;
  return new StravaHttpError(res.status, `Strava ${what} failed: HTTP ${res.status}${detail ? ` ${detail}` : ''}`, retryAt, ambiguous);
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

interface ListedActivity { id?: unknown; name?: unknown; sport_type?: unknown; start_date?: unknown; start_date_local?: unknown }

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
 * the activity matching `a`, or null. Throws StravaHttpError (never ambiguous: it only reads).
 */
export async function findActivity(accessToken: string, a: CreateActivity, startedAtMs: number, now = Date.now()): Promise<string | null> {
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
  return match && (typeof match.id === 'number' || typeof match.id === 'string') ? String(match.id) : null;
}
