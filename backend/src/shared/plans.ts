import { z } from 'zod';
import { isLocalDate } from '../lib/zoned';
import { TemplateDoc } from './template-doc';

export const WarningCode = z.enum([
  'under_recovered', 'over_weekly_max', 'equipment_missing', 'straight_arm_spacing', 'skill_step_jump', 'interference',
  'gtg_fatigue',
]);
export const Warning = z.object({
  code: WarningCode,
  muscle_id: z.string().optional(),
  exercise_id: z.string().optional(),
  message: z.string(),
});
export type Warning = z.infer<typeof Warning>;

export const PlannedStatus = z.enum(['planned', 'started', 'done', 'skipped']);
export type PlannedStatus = z.infer<typeof PlannedStatus>;

export const LocalDate = z
  .string()
  .refine(isLocalDate, { message: 'must be a real local date in YYYY-MM-DD form' })
  .describe('Local date in the user timezone, YYYY-MM-DD');

export const ValidatePlanRequest = z.object({
  date: LocalDate,
  doc: TemplateDoc,
  equipment_profile_id: z.string().min(1).optional(),
});

export interface PlannedWorkoutDto {
  id: string;
  date: string;
  name: string;
  status: PlannedStatus;
  created_by: 'claude' | 'user';
  rationale: string | null;
  equipment_profile_id: string | null;
  variant_group: string | null;
  doc: TemplateDoc;
  engine_warnings: Warning[];
  created_at: string;
  updated_at: string;
}
