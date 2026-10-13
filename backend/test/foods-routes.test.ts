import { afterEach, describe, it, expect, vi } from 'vitest';
import { env } from 'cloudflare:test';
import { createTestUser } from './helpers';
import { api } from './protein-helpers';
import { buildApp } from '../src/app';

const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { 'content-type': 'application/json' } });

afterEach(() => vi.restoreAllMocks());

describe('/v1/foods', () => {
  it('requires auth', async () => {
    const res = await buildApp().request('/v1/foods/search?q=egg', {}, env);
    expect(res.status).toBe(401);
  });

  it('searches through the real global fetch with the OFF User-Agent', async () => {
    const { accessToken } = await createTestUser(env);
    const spy = vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
      const url = new URL(input.toString());
      if (url.host === 'search.openfoodfacts.org') {
        expect(new Headers(init?.headers).get('user-agent')).toBe('Eddy/1.0 (+https://api.eddy.au)');
        return json({ hits: [{ code: '9300000000109', product_name: 'Snorkelwhey', brands: ['X'], nutriments: { proteins_100g: 80 } }] });
      }
      return json({ foods: [] });
    });
    const res = await api(accessToken, 'GET', '/v1/foods/search?q=snorkelwhey');
    expect(res.status).toBe(200);
    expect(res.body.foods.map((f: any) => [f.id, f.confidence])).toEqual([['off-9300000000109', 'high']]);
    expect(spy).toHaveBeenCalled();
  });

  it('uses DEMO_KEY for USDA when USDA_API_KEY is unset', async () => {
    const { accessToken } = await createTestUser(env);
    const keys: (string | null)[] = [];
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
      const url = new URL(input.toString());
      if (url.host === 'api.nal.usda.gov') keys.push(url.searchParams.get('api_key'));
      return url.host === 'world.openfoodfacts.org' ? json({ status: 0 }, 404) : json({ hits: [], foods: [] });
    });
    expect((await api(accessToken, 'GET', '/v1/foods/barcode/9300000000130')).status).toBe(200);
    expect(keys).toEqual(['DEMO_KEY']);
  });

  it('400s a malformed barcode with the contract error shape', async () => {
    const { accessToken } = await createTestUser(env);
    const res = await api(accessToken, 'GET', '/v1/foods/barcode/abc');
    expect(res.status).toBe(400);
    expect(res.body).toEqual({ error: expect.objectContaining({ code: 'bad_request' }) });
  });

  it('returns { food: null } on a clean miss and 502 upstream_error when every upstream fails', async () => {
    const { accessToken } = await createTestUser(env);
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) =>
      new URL(input.toString()).host === 'world.openfoodfacts.org' ? json({ status: 0 }, 404) : json({ foods: [] }));
    expect((await api(accessToken, 'GET', '/v1/foods/barcode/9300000000116')).body).toEqual({ food: null });

    vi.restoreAllMocks();
    vi.spyOn(globalThis, 'fetch').mockImplementation(async () => json({}, 503));
    const res = await api(accessToken, 'GET', '/v1/foods/barcode/9300000000123');
    expect(res.status).toBe(502);
    expect(res.body.error.code).toBe('upstream_error');
  });
});
