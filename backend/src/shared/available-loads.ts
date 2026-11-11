import { z } from 'zod';

/**
 * Loads that exist at one equipment profile (#42 - Available loads per equipment profile). A stack is a cable or machine
 * weight stack that lists its loads (`kg`) or a regular step (`step_kg` from `min_kg` to `max_kg`); `exercise_ids` maps
 * exercises to it. Dumbbells are listed per dumbbell and logged as the total of a pair (2 x each).
 */
const Kg = z.number().positive().max(1000);

export const LoadStack = z
  .object({
    name: z.string().trim().min(1).max(60).describe('e.g. "Pulldown stack"'),
    exercise_ids: z.array(z.string().min(1).max(200)).max(60).default([])
      .describe('Exercises that use this stack (exercise ids, e.g. wide-grip-lat-pulldown)'),
    kg: z.array(Kg).min(1).max(200).optional().describe('Every load the stack can make, in kg (any order)'),
    step_kg: Kg.optional().describe('A regular stack: the step in kg, with min_kg and max_kg'),
    min_kg: Kg.optional(),
    max_kg: Kg.optional(),
  })
  .superRefine((s, ctx) => {
    const regular = s.step_kg !== undefined || s.min_kg !== undefined || s.max_kg !== undefined;
    if (s.kg && regular) ctx.addIssue({ code: 'custom', message: 'pass either kg or step_kg with min_kg and max_kg, not both' });
    if (!s.kg && (s.step_kg === undefined || s.min_kg === undefined || s.max_kg === undefined)) {
      ctx.addIssue({ code: 'custom', message: 'a stack needs kg, or step_kg with min_kg and max_kg' });
    }
    if (s.min_kg !== undefined && s.max_kg !== undefined && s.min_kg > s.max_kg) {
      ctx.addIssue({ code: 'custom', path: ['min_kg'], message: 'min_kg must not exceed max_kg' });
    }
    if (s.step_kg !== undefined && s.min_kg !== undefined && s.max_kg !== undefined && (s.max_kg - s.min_kg) / s.step_kg > 500) {
      ctx.addIssue({ code: 'custom', path: ['step_kg'], message: 'step_kg is too small for that range (more than 500 loads)' });
    }
  });
export type LoadStack = z.infer<typeof LoadStack>;

export const AvailableLoads = z.object({
  stacks: z.array(LoadStack).max(20).default([]),
  dumbbells_kg: z.array(Kg).max(100).default([]).describe('Per-dumbbell weights; logged weights are pairs (2 x each)'),
});
export type AvailableLoads = z.infer<typeof AvailableLoads>;

export const EMPTY_AVAILABLE_LOADS: AvailableLoads = { stacks: [], dumbbells_kg: [] };

const r2 = (v: number) => Math.round(v * 100) / 100;

/** Stored or pushed JSON → AvailableLoads; anything malformed reads as "none". */
export function parseAvailableLoads(raw: unknown): AvailableLoads {
  let v = raw;
  if (typeof v === 'string') {
    try {
      v = JSON.parse(v);
    } catch {
      return EMPTY_AVAILABLE_LOADS;
    }
  }
  const parsed = AvailableLoads.safeParse(v);
  return parsed.success ? parsed.data : EMPTY_AVAILABLE_LOADS;
}

/** All the loads of a stack, ascending and de-duplicated. */
export function stackLoads(s: LoadStack): number[] {
  let all: number[];
  if (s.kg) all = s.kg;
  else {
    all = [];
    const step = s.step_kg!, min = s.min_kg!, max = s.max_kg!;
    for (let i = 0; min + i * step <= max + 1e-9; i++) all.push(min + i * step);
  }
  return [...new Set(all.map(r2))].sort((a, b) => a - b);
}

/**
 * The logged-total loads available for an exercise: its mapped stack, else (for dumbbell exercises) pairs of the
 * dumbbells. null = this profile says nothing about the exercise.
 */
export function loadsForExercise(loads: AvailableLoads | undefined, exerciseId: string, equipment: readonly string[]): number[] | null {
  if (!loads) return null;
  const stack = loads.stacks.find((s) => s.exercise_ids.includes(exerciseId));
  if (stack) return stackLoads(stack);
  if (loads.dumbbells_kg.length > 0 && equipment.includes('dumbbell') && !equipment.includes('barbell')) {
    return [...new Set(loads.dumbbells_kg.map((kg) => r2(2 * kg)))].sort((a, b) => a - b);
  }
  return null;
}

/** Where a weight sits among sorted loads: exact, or the nearest loads below and above (null at an end). */
export function nearestLoads(sorted: readonly number[], kg: number): { exact: boolean; below: number | null; above: number | null } {
  const eps = 1e-6;
  let below: number | null = null;
  let above: number | null = null;
  for (const l of sorted) {
    if (Math.abs(l - kg) < eps) return { exact: true, below: l, above: l };
    if (l < kg) below = l;
    else if (above === null) above = l;
  }
  return { exact: false, below, above };
}

/**
 * Next target load on a list of loads: the load nearest `target`, but always above `current`. null when nothing above
 * `current` exists (the stack is topped out).
 */
export function roundUpToLoads(sorted: readonly number[], current: number, target: number): number | null {
  const above = sorted.filter((l) => l > current + 1e-6);
  if (above.length === 0) return null;
  let best = above[0]!;
  for (const l of above) if (Math.abs(l - target) < Math.abs(best - target)) best = l;
  return best;
}
