import type { Context } from 'hono';
import type { z } from 'zod';
import { badRequest } from './errors';

/** Parses the JSON body with a zod schema. Malformed JSON and schema failures become 400 bad_request. */
export async function readJson<T extends z.ZodType>(c: Context, schema: T): Promise<z.output<T>> {
  let raw: unknown;
  try {
    raw = await c.req.json();
  } catch {
    throw badRequest('Body must be valid JSON');
  }
  const parsed = schema.safeParse(raw);
  if (!parsed.success) throw badRequest('Invalid request body', parsed.error.issues);
  return parsed.data;
}
