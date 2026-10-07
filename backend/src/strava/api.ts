/**
 * Strava's own API, called with an access token from the gateway. Nothing here logs or returns a token: error
 * messages carry the status and Strava's (token-free) error body only.
 */

export const STRAVA_API_URL = 'https://www.strava.com/api/v3';

export class StravaHttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
    /** For 429: when Strava's rate-limit window resets (epoch ms). */
    readonly retryAt?: number,
  ) {
    super(message);
    this.name = 'StravaHttpError';
  }
}

/**
 * POST /activities (createActivity, a manual activity; scope activity:write; form fields; 201 on success). Strava's
 * reference lists name, sport_type, start_date_local and elapsed_time as required, plus optional type, description,
 * distance, trainer and commute. There is no external_id here: Strava only takes one on POST /uploads (a file upload),
 * so idempotency is Eddy's own (strava_uploads.workout_id is unique).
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

/**
 * When to try again after a Strava 429. Strava counts requests in fixed 15-minute windows (:00, :15, :30, :45 UTC) and
 * per UTC day; `X-RateLimit-Usage` at or past the daily `X-RateLimit-Limit` means wait for midnight UTC.
 */
export function rateLimitRetryAt(headers: Headers, now: number): number {
  const limit = pair(headers.get('X-RateLimit-Limit'));
  const usage = pair(headers.get('X-RateLimit-Usage'));
  if (limit && usage && usage[1] >= limit[1]) return Math.floor(now / DAY_MS) * DAY_MS + DAY_MS + 5_000;
  return Math.floor(now / FIFTEEN_MIN_MS) * FIFTEEN_MIN_MS + FIFTEEN_MIN_MS + 5_000;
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
      method: 'POST', headers: { Authorization: `Bearer ${accessToken}` }, body, signal: AbortSignal.timeout(20_000),
    });
  } catch (err) {
    throw new StravaHttpError(0, `Strava create activity failed: ${err instanceof Error ? err.name : 'network error'}`);
  }
  if (!res.ok) {
    let detail = '';
    try {
      detail = (await res.text()).slice(0, 200);
    } catch {
      // body unreadable: the status says enough
    }
    const retryAt = res.status === 429 ? rateLimitRetryAt(res.headers, now) : undefined;
    throw new StravaHttpError(res.status, `Strava create activity failed: HTTP ${res.status}${detail ? ` ${detail}` : ''}`, retryAt);
  }
  const json = (await res.json().catch(() => ({}))) as { id?: unknown };
  if (typeof json.id !== 'number' && typeof json.id !== 'string') throw new StravaHttpError(502, 'Strava create activity returned no id');
  return String(json.id);
}
