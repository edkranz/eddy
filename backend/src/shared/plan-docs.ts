// Plan kinds and their docs (docs/superpowers/specs/2026-10-08-rest-and-run-plans-design.md §3). A plan's `doc`
// column holds a TemplateDoc for strength, a RunDoc for run and a RestDoc for rest. The Swift mirror decodes by kind.
import { z } from 'zod';
import { TemplateDoc } from './template-doc';

export const PLAN_KINDS = ['strength', 'run', 'rest'] as const;
export const PlanKind = z.enum(PLAN_KINDS);
export type PlanKind = z.infer<typeof PlanKind>;

export const RUN_TYPES = ['easy', 'recovery', 'tempo', 'intervals', 'long', 'race'] as const;
export const RunType = z.enum(RUN_TYPES);
export type RunType = z.infer<typeof RunType>;

/** Pace as min:sec per km, e.g. "5:15". */
const PACE = /^(\d{1,2}):([0-5]\d)$/;
export const PACE_MESSAGE = 'pace must be min:sec per km, e.g. "5:15"';

/** Seconds per km of a "m:ss" pace, or null when malformed. */
export function paceSeconds(pace: string): number | null {
  const m = PACE.exec(pace);
  return m ? Number(m[1]) * 60 + Number(m[2]) : null;
}

const Pace = z.string().refine((s) => PACE.test(s), { message: PACE_MESSAGE });

/** RunDoc's fields; `v` is optional here so MCP callers can leave it out (RunDoc requires it). */
export const RunFields = z.object({
  v: z.literal(1).optional(),
  type: RunType.describe('easy | recovery | tempo | intervals | long | race'),
  distance_km: z.number().min(0.1, 'distance_km must be 0.1-100').max(100, 'distance_km must be 0.1-100').optional()
    .describe('Target distance in km, 0.1-100'),
  duration_min: z.number().min(1, 'duration_min must be 1-600').max(600, 'duration_min must be 1-600').optional()
    .describe('Target duration in minutes, 1-600'),
  pace: z.object({ from: Pace, to: Pace }).optional()
    .describe('Target pace range in min:sec per km, from (faster) <= to (slower), e.g. {"from":"5:15","to":"5:30"}; not with hr_zone'),
  hr_zone: z.number().int('hr_zone must be a whole number 1-5').min(1, 'hr_zone must be 1-5').max(5, 'hr_zone must be 1-5').optional()
    .describe('Target heart-rate zone 1-5; not with pace'),
  description: z.string().trim().min(1).max(500).optional().describe('Workout structure, e.g. "6 x 800 m @ 5k pace, 2 min jog"; max 500 chars'),
  notes: z.string().trim().min(1).max(500).optional().describe('Cues or route notes; max 500 chars'),
});

type RunFieldsValue = z.infer<typeof RunFields>;

function checkRun(d: RunFieldsValue, ctx: z.RefinementCtx): void {
  if (d.distance_km === undefined && d.duration_min === undefined && d.description === undefined) {
    ctx.addIssue({ code: 'custom', message: 'a run needs a target: at least one of distance_km, duration_min or description' });
  }
  if (d.pace !== undefined && d.hr_zone !== undefined) {
    ctx.addIssue({ code: 'custom', path: ['hr_zone'], message: 'give pace or hr_zone, not both' });
  }
  if (d.pace !== undefined) {
    const from = paceSeconds(d.pace.from);
    const to = paceSeconds(d.pace.to);
    if (from !== null && to !== null && from > to) {
      ctx.addIssue({ code: 'custom', path: ['pace', 'from'], message: 'pace.from (the faster pace) must be at or below pace.to, e.g. {"from":"5:15","to":"5:30"}' });
    }
  }
}

/** MCP `run` input: RunDoc's fields with the same rules, `v` optional. */
export const RunInput = RunFields.superRefine(checkRun);

/**
 * §3.2 the stored doc of a run plan. Strict, like RestDoc: a doc with other keys (a TemplateDoc's blocks, from a build
 * that does not know the plan's kind) is not a RunDoc.
 */
export const RunDoc = RunFields.extend({ v: z.literal(1) }).strict().superRefine(checkRun);
export type RunDoc = z.infer<typeof RunDoc>;

/** §3.3 the stored doc of a rest plan. Strict: every key of RestFields is optional, so without it a TemplateDoc would pass. */
export const RestFields = z.object({
  v: z.literal(1).optional(),
  note: z.string().trim().min(1).max(300, 'note must be at most 300 characters').optional()
    .describe('Optional line shown on the rest card, e.g. "Walk 30 min, mobility optional"; max 300 chars'),
});
export const RestDoc = RestFields.extend({ v: z.literal(1) }).strict();
export type RestDoc = z.infer<typeof RestDoc>;

export type PlanDoc = TemplateDoc | RunDoc | RestDoc;

/** The doc schema a plan of `kind` stores. */
export function planDocSchema(kind: PlanKind): z.ZodType<PlanDoc> {
  switch (kind) {
    case 'run':
      return RunDoc;
    case 'rest':
      return RestDoc;
    default:
      return TemplateDoc;
  }
}

/** True when `doc` is a valid doc for a plan of `kind`. */
export function isValidPlanDoc(kind: PlanKind, doc: unknown): boolean {
  return planDocSchema(kind).safeParse(doc).success;
}

/** Hard runs for the run_leg_spacing warning (§3.4). */
export const HARD_RUN_TYPES: ReadonlySet<RunType> = new Set<RunType>(['tempo', 'intervals', 'long', 'race']);

const RUN_TITLES: Record<RunType, string> = {
  easy: 'Easy run', recovery: 'Recovery run', tempo: 'Tempo run', intervals: 'Intervals', long: 'Long run', race: 'Race',
};

/** The default name of a run plan: "Easy run", "Intervals", … */
export function runTitle(type: RunType): string {
  return RUN_TITLES[type];
}
