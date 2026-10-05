/**
 * Polite crawling for optional network steps (ExerciseDB). oss.exercisedb.dev sits behind Cloudflare and answered a
 * fast crawler with error 1015 (HTTP 429), so requests are spaced out, retried with backoff, and every page is cached
 * under data/sources/ so a re-run or a resumed crawl does not hit the API again.
 */

export type Sleep = (ms: number) => Promise<void>;
export const realSleep: Sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export interface BackoffOptions {
  fetchImpl?: (url: string, init?: RequestInit) => Promise<Response>;
  sleep?: Sleep;
  userAgent?: string;
  /** Retries after the first attempt. */
  maxRetries?: number;
  /** First backoff; doubles on each retry up to maxBackoffMs. A Retry-After header wins when present. */
  baseBackoffMs?: number;
  maxBackoffMs?: number;
  log?: (message: string) => void;
}

const retryable = (status: number) => status === 429 || status >= 500;

function retryAfterMs(res: Response): number | null {
  const h = res.headers.get('retry-after');
  if (!h) return null;
  const seconds = Number(h);
  if (Number.isFinite(seconds)) return Math.max(0, seconds * 1000);
  const at = Date.parse(h);
  return Number.isNaN(at) ? null : Math.max(0, at - Date.now());
}

/** GET a JSON document, retrying 429/5xx/network failures with backoff. Other statuses fail at once. */
export async function fetchJsonWithBackoff<T>(url: string, opts: BackoffOptions = {}): Promise<T> {
  const doFetch = opts.fetchImpl ?? ((u, init) => fetch(u, init));
  const sleep = opts.sleep ?? realSleep;
  const maxRetries = opts.maxRetries ?? 6;
  const base = opts.baseBackoffMs ?? 15_000;
  const cap = opts.maxBackoffMs ?? 300_000;
  const headers = { accept: 'application/json', ...(opts.userAgent ? { 'user-agent': opts.userAgent } : {}) };
  let lastProblem = '';
  for (let attempt = 0; ; attempt++) {
    let wait: number;
    try {
      const res = await doFetch(url, { headers });
      if (res.ok) return (await res.json()) as T;
      lastProblem = String(res.status);
      if (!retryable(res.status)) throw new Error(`GET ${url} → ${res.status}`);
      wait = retryAfterMs(res) ?? Math.min(cap, base * 2 ** attempt);
    } catch (err) {
      if (err instanceof Error && err.message.startsWith('GET ')) throw err;
      lastProblem = err instanceof Error ? err.message : String(err);
      wait = Math.min(cap, base * 2 ** attempt);
    }
    if (attempt >= maxRetries) throw new Error(`GET ${url} → ${lastProblem} after ${maxRetries} retries`);
    opts.log?.(`GET ${url} → ${lastProblem}; retrying in ${Math.round(wait / 1000)}s`);
    await sleep(wait);
  }
}

export interface PageCache<P> {
  get(key: string): P | undefined;
  set(key: string, page: P): void;
}

/** Follows a cursor-paginated API from the start, reading cached pages first and pausing between network requests. */
export async function crawlPages<P, I>(opts: {
  fetchPage: (cursor: string | undefined) => Promise<P>;
  items: (page: P) => I[];
  next: (page: P) => string | undefined;
  cache: PageCache<P>;
  delayMs: number;
  sleep?: Sleep;
}): Promise<I[]> {
  const sleep = opts.sleep ?? realSleep;
  const out: I[] = [];
  let cursor: string | undefined;
  let fetchedBefore = false;
  for (;;) {
    const key = cursor ?? 'start';
    let page = opts.cache.get(key);
    if (page === undefined) {
      if (fetchedBefore) await sleep(opts.delayMs);
      page = await opts.fetchPage(cursor);
      opts.cache.set(key, page);
      fetchedBefore = true;
    }
    out.push(...opts.items(page));
    cursor = opts.next(page);
    if (!cursor) return out;
  }
}

/**
 * The HTTP status of each URL by HEAD (hotlinked media must exist). Cached statuses are reused; uncached URLs are
 * checked one at a time with a pause between them, retrying 429/5xx/network failures with backoff.
 */
export async function headStatuses(urls: readonly string[], opts: BackoffOptions & {
  delayMs: number;
  cache: PageCache<number>;
}): Promise<Map<string, number>> {
  const doFetch = opts.fetchImpl ?? ((u, init) => fetch(u, init));
  const sleep = opts.sleep ?? realSleep;
  const maxRetries = opts.maxRetries ?? 6;
  const base = opts.baseBackoffMs ?? 15_000;
  const cap = opts.maxBackoffMs ?? 300_000;
  const headers = opts.userAgent ? { 'user-agent': opts.userAgent } : {};
  const out = new Map<string, number>();
  let fetchedBefore = false;
  for (const url of urls) {
    const cached = opts.cache.get(url);
    if (cached !== undefined) {
      out.set(url, cached);
      continue;
    }
    if (fetchedBefore) await sleep(opts.delayMs);
    fetchedBefore = true;
    for (let attempt = 0; ; attempt++) {
      let status: number | null = null;
      let wait = Math.min(cap, base * 2 ** attempt);
      try {
        const res = await doFetch(url, { method: 'HEAD', headers });
        status = res.status;
        if (retryable(res.status)) wait = retryAfterMs(res) ?? wait;
      } catch {
        status = null;
      }
      if (status !== null && !retryable(status)) {
        out.set(url, status);
        opts.cache.set(url, status);
        break;
      }
      if (attempt >= maxRetries) throw new Error(`HEAD ${url} → ${status ?? 'network error'} after ${maxRetries} retries`);
      opts.log?.(`HEAD ${url} → ${status ?? 'network error'}; retrying in ${Math.round(wait / 1000)}s`);
      await sleep(wait);
    }
  }
  return out;
}
