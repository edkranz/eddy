import { z } from 'zod';

export const TemplateSet = z.object({
  type: z.enum(['warmup', 'normal', 'drop', 'failure', 'negative']),
  reps_min: z.number().int().optional(),
  reps_max: z.number().int().optional(),
  // This set's aim inside the range (double progression's per-set reps, e.g. 9/9/8): the app prefills it. The range
  // stays the exercise's progression range (template-targets.ts), so an aim never narrows it.
  reps_target: z.number().int().min(1).max(1000).optional(),
  weight_kg: z.number().optional(),
  added_kg: z.number().optional(),
  assist_kg: z.number().optional(),
  // Bounded like logged sets (workouts/service.ts): the app turns these into Ints, and an unbounded one crashed it.
  hold_s: z.number().min(0).max(36_000).optional(),
  // A loaded hold builds from hold_s up to this time, then its load steps up and the hold restarts at hold_s.
  hold_s_max: z.number().min(0).max(36_000).optional(),
  duration_s: z.number().min(0).max(86_400).optional(),
  distance_m: z.number().min(0).max(1_000_000).optional(),
  rir_target: z.number().int().min(0).max(5).optional(),
  // Marks a set as a max test (to the athlete's limit): the app logs it as one. Omitted when false.
  max_test: z.boolean().optional(),
});
export const TemplateItem = z.object({
  exercise_id: z.string(),
  superset: z.string().optional(),
  rest_s: z.number().int().optional(),
  notes: z.string().optional(),
  sets: z.array(TemplateSet).min(1),
});
export const TemplateBlock = z.object({ kind: z.enum(['warmup', 'main', 'cooldown']), items: z.array(TemplateItem) });
export const TemplateDoc = z.object({
  v: z.literal(1),
  // Deprecated and ignored by the app (the follow-along player is gone; timed sets use the live workout's hold timer).
  // Still accepted and stored so older docs stay valid.
  guided: z.boolean().optional(),
  // The routine's (or plan's) default rest: items without their own rest_s use it, then the user's default_rest_s.
  // Bounded like default_rest_s.
  rest_s: z.number().int().min(0).max(900).optional(),
  blocks: z.array(TemplateBlock).min(1),
});

export type TemplateSet = z.infer<typeof TemplateSet>;
export type TemplateItem = z.infer<typeof TemplateItem>;
export type TemplateBlock = z.infer<typeof TemplateBlock>;
export type TemplateDoc = z.infer<typeof TemplateDoc>;
