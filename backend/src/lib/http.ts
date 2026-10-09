import type { Context } from 'hono';
import type { z } from 'zod';
import { badRequest } from './errors';

/**
 * Parses the JSON body and hands it to `parse`, which validates it (and throws its own ApiError when it does not
 * fit). Malformed JSON becomes 400 bad_request.
 */
export async function readJsonWith<T>(c: Context, parse: (raw: unknown) => T): Promise<T> {
  let raw: unknown;
  try {
    raw = await c.req.json();
  } catch {
    throw badRequest('Body must be valid JSON');
  }
  return parse(raw);
}

/** Parses the JSON body with a zod schema. Malformed JSON and schema failures become 400 bad_request. */
export async function readJson<T extends z.ZodType>(c: Context, schema: T): Promise<z.output<T>> {
  return readJsonWith(c, (raw) => {
    const parsed = schema.safeParse(raw);
    if (!parsed.success) throw badRequest('Invalid request body', parsed.error.issues);
    return parsed.data;
  });
}
