import { env } from 'cloudflare:test';
import { api as appFetch } from './helpers';

export const T0 = '2026-09-30T00:00:00.000Z';

export interface ApiResult<T> {
  status: number;
  body: T;
}

/** Calls the Hono app in-process (same isolate as the test), so vi.spyOn(globalThis, 'fetch') is visible to handlers. */
export async function api<T = any>(token: string, method: string, path: string, body?: unknown): Promise<ApiResult<T>> {
  const headers: Record<string, string> = { authorization: `Bearer ${token}` };
  const init: RequestInit = { method, headers };
  if (body !== undefined) {
    headers['content-type'] = 'application/json';
    init.body = JSON.stringify(body);
  }
  const res = await appFetch(path, init);
  const text = await res.text();
  return { status: res.status, body: (text ? JSON.parse(text) : null) as T };
}

export interface TestFood {
  id: string;
  name: string;
  protein: number;
  brand?: string | null;
  barcode?: string | null;
  kcal?: number | null;
  servings?: { label: string; grams: number }[];
}

export async function insertGlobalFood(
  f: TestFood & { source: 'afcd' | 'off' | 'usda'; refVersion?: number | null },
): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO foods (id, user_id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings, ref_version, created_at, updated_at, server_seq)
     VALUES (?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
  )
    .bind(f.id, f.source, f.name, f.brand ?? null, f.barcode ?? null, f.protein, f.kcal ?? null,
      JSON.stringify(f.servings ?? []), f.refVersion ?? null, T0, T0)
    .run();
}

export async function insertCustomFood(userId: string, f: TestFood & { deleted?: boolean }): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO foods (id, user_id, source, name, brand, barcode, protein_per_100g, kcal_per_100g, servings, ref_version, created_at, updated_at, deleted_at, server_seq)
     VALUES (?, ?, 'custom', ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, 1)`,
  )
    .bind(f.id, userId, f.name, f.brand ?? null, f.barcode ?? null, f.protein, f.kcal ?? null,
      JSON.stringify(f.servings ?? []), T0, T0, f.deleted ? T0 : null)
    .run();
}
