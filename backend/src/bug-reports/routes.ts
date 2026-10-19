import { Hono } from 'hono';
import { z } from 'zod';
import { requireUser } from '../auth/middleware';
import type { AppEnv } from '../env';
import { badRequest } from '../lib/errors';
import { BUG_REPORT_KINDS } from './issue';
import { MAX_TELEMETRY_BYTES, submitBugReport, tooLarge } from './service';

/**
 * The app's bug reports and feature suggestions (shake the phone, or Settings → report a bug).
 *
 *   POST /v1/bug-reports {title, description, telemetry, kind?} → 201 {id, status: "posted" | "queued", issue_number, issue_url}
 *
 * 400 invalid body, 413 telemetry over 64 KB, 429 past 20 reports in 24 hours. "queued": stored, and posted to GitHub
 * later by the server; the app has nothing to retry.
 */
export const bugReportRoutes = new Hono<AppEnv>();
bugReportRoutes.use('*', requireUser);

const BugReportBody = z.object({
  title: z.string().trim().min(1).max(120),
  description: z.string().trim().min(1).max(8000),
  /** Anything the app knows about the moment: screen, breadcrumbs, versions, device, active workout (bug-reports/issue.ts). */
  telemetry: z.record(z.string(), z.unknown()),
  /** 'feature' for a suggestion; older app builds send none, so a missing kind is a bug. */
  kind: z.enum(BUG_REPORT_KINDS).default('bug'),
});

/** The largest body worth reading: the telemetry limit plus the title and description at 4 bytes a character. */
const MAX_BODY_BYTES = MAX_TELEMETRY_BYTES + 4 * (120 + 8000) + 4096;

bugReportRoutes.post('/', async (c) => {
  if (Number(c.req.header('Content-Length') ?? 0) > MAX_BODY_BYTES) throw tooLarge();
  const text = await c.req.text();
  if (text.length > MAX_BODY_BYTES) throw tooLarge();
  let raw: unknown;
  try {
    raw = JSON.parse(text);
  } catch {
    throw badRequest('Body must be valid JSON');
  }
  const parsed = BugReportBody.safeParse(raw);
  if (!parsed.success) throw badRequest('Invalid request body', parsed.error.issues);
  c.header('Cache-Control', 'no-store');
  return c.json(await submitBugReport(c.env, c.var.userId, { source: 'app', ...parsed.data }), 201);
});
