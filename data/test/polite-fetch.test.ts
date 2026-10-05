import { describe, expect, it } from 'vitest';
import { crawlPages, fetchJsonWithBackoff, headStatuses } from '../src/polite-fetch';

const json = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });

function recorder() {
  const sleeps: number[] = [];
  return { sleeps, sleep: async (ms: number) => { sleeps.push(ms); } };
}

describe('fetchJsonWithBackoff', () => {
  it('sends the user agent and returns the parsed body', async () => {
    const seen: string[] = [];
    const out = await fetchJsonWithBackoff<{ ok: number }>('https://x.test/a', {
      userAgent: 'Eddy-test',
      fetchImpl: async (_url, init) => { seen.push(new Headers(init?.headers).get('user-agent')!); return json(200, { ok: 1 }); },
      sleep: recorder().sleep,
    });
    expect(out).toEqual({ ok: 1 });
    expect(seen).toEqual(['Eddy-test']);
  });

  it('honours Retry-After on 429, and backs off exponentially on 5xx and network errors', async () => {
    const replies: (() => Response)[] = [
      () => json(429, { error: 'rate limited' }, { 'retry-after': '7' }),
      () => json(503, {}),
      () => { throw new TypeError('fetch failed'); },
      () => json(200, { ok: 2 }),
    ];
    const r = recorder();
    const out = await fetchJsonWithBackoff('https://x.test/a', {
      fetchImpl: async () => replies.shift()!(), sleep: r.sleep, baseBackoffMs: 1000, maxBackoffMs: 60_000,
    });
    expect(out).toEqual({ ok: 2 });
    expect(r.sleeps).toEqual([7000, 2000, 4000]);
  });

  it('caps the backoff and gives up after maxRetries', async () => {
    const r = recorder();
    await expect(fetchJsonWithBackoff('https://x.test/a', {
      fetchImpl: async () => json(429, {}), sleep: r.sleep, baseBackoffMs: 1000, maxBackoffMs: 3000, maxRetries: 3,
    })).rejects.toThrow(/https:\/\/x\.test\/a → 429 after 3 retries/);
    expect(r.sleeps).toEqual([1000, 2000, 3000]);
  });

  it('fails fast on other client errors', async () => {
    const r = recorder();
    await expect(fetchJsonWithBackoff('https://x.test/a', { fetchImpl: async () => json(404, {}), sleep: r.sleep }))
      .rejects.toThrow(/→ 404/);
    expect(r.sleeps).toEqual([]);
  });
});

describe('crawlPages', () => {
  const pages: Record<string, { items: string[]; next?: string }> = {
    start: { items: ['a', 'b'], next: 'c1' },
    c1: { items: ['c'], next: 'c2' },
    c2: { items: ['d'] },
  };

  it('follows cursors, waits between network requests, and caches every page', async () => {
    const cache = new Map<string, unknown>();
    const fetched: string[] = [];
    const r = recorder();
    const items = await crawlPages<{ items: string[]; next?: string }, string>({
      fetchPage: async (cursor) => { fetched.push(cursor ?? 'start'); return pages[cursor ?? 'start']!; },
      items: (p) => p.items,
      next: (p) => p.next,
      cache: { get: (k) => cache.get(k) as never, set: (k, v) => { cache.set(k, v); } },
      delayMs: 3000,
      sleep: r.sleep,
    });
    expect(items).toEqual(['a', 'b', 'c', 'd']);
    expect(fetched).toEqual(['start', 'c1', 'c2']);
    expect(r.sleeps).toEqual([3000, 3000]);
    expect([...cache.keys()]).toEqual(['start', 'c1', 'c2']);
  });

  it('reads cached pages without touching the network or waiting', async () => {
    const cache = new Map<string, unknown>([['start', pages.start], ['c1', pages.c1]]);
    const fetched: string[] = [];
    const r = recorder();
    const items = await crawlPages<{ items: string[]; next?: string }, string>({
      fetchPage: async (cursor) => { fetched.push(cursor ?? 'start'); return pages[cursor ?? 'start']!; },
      items: (p) => p.items,
      next: (p) => p.next,
      cache: { get: (k) => cache.get(k) as never, set: (k, v) => { cache.set(k, v); } },
      delayMs: 3000,
      sleep: r.sleep,
    });
    expect(items).toEqual(['a', 'b', 'c', 'd']);
    expect(fetched).toEqual(['c2']);
    expect(r.sleeps).toEqual([]);
  });
});

describe('headStatuses', () => {
  it('HEADs each uncached URL with a pause between requests, retries 429, and caches the final status', async () => {
    const cache = new Map<string, number>([['https://x.test/cached', 200]]);
    const calls: string[] = [];
    const replies: Record<string, number[]> = { 'https://x.test/a': [200], 'https://x.test/b': [429, 404] };
    const r = recorder();
    const out = await headStatuses(['https://x.test/cached', 'https://x.test/a', 'https://x.test/b'], {
      fetchImpl: async (url, init) => { calls.push(`${init?.method} ${url}`); return new Response(null, { status: replies[url]!.shift()! }); },
      sleep: r.sleep,
      delayMs: 500,
      baseBackoffMs: 1000,
      cache: { get: (k) => cache.get(k), set: (k, v) => { cache.set(k, v); } },
    });
    expect(Object.fromEntries(out)).toEqual({ 'https://x.test/cached': 200, 'https://x.test/a': 200, 'https://x.test/b': 404 });
    expect(calls).toEqual(['HEAD https://x.test/a', 'HEAD https://x.test/b', 'HEAD https://x.test/b']);
    expect(r.sleeps).toEqual([500, 1000]);
    expect(cache.get('https://x.test/b')).toBe(404);
  });
});
