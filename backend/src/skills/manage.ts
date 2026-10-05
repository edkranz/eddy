import { z } from 'zod';
import { liveRowsWhere, writeSyncedRow, writeSyncedRows } from '../db/server-write';
import type { EngineSkill } from '../engine/types';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { MeasurementUnit, type MeasurementCriterionT } from '../shared/skills';
import { loadSkillCatalog, loadSkillGoalRows } from './repo';
import { getSkillProgress } from './service';
import { suggestIds } from './suggest';

const UNIT_RANGE: Record<MeasurementUnit, { min: number; max: number }> = {
  cm: { min: -100, max: 300 }, deg: { min: 0, max: 360 }, s: { min: 0, max: 36_000 },
};

export const LogSkillMeasurementInput = z.object({
  skill_id: z.string().min(1).max(100).describe('Flexibility skill id, e.g. "ankle-dorsiflexion" or "front-splits-left"'),
  value: z.number().describe('The measurement in the step unit (cm, deg or s)'),
  metric: z.string().regex(/^[a-z][a-z0-9_]*$/).optional().describe("Defaults to the metric of the goal's current step"),
  unit: MeasurementUnit.optional(),
  step_id: z.string().min(1).max(100).optional().describe("Defaults to the goal's current step"),
  at: z.string().datetime({ offset: true }).optional().describe('When it was measured; defaults to now'),
});
export type LogSkillMeasurementInput = z.infer<typeof LogSkillMeasurementInput>;

function requireSkill(catalog: Map<string, EngineSkill>, id: string): EngineSkill {
  const skill = catalog.get(id);
  if (skill) return skill;
  const s = suggestIds(id, [...catalog.values()]);
  throw new ApiError(404, 'not_found', `skill '${id}' not found${s.length ? `; did you mean ${s.map((x) => `'${x}'`).join(' or ')}?` : '; call get_skill_progress to list skills'}`);
}

export async function logSkillMeasurement(db: D1Database, userId: string, input: LogSkillMeasurementInput, now: number) {
  const catalog = await loadSkillCatalog(db);
  const skill = requireSkill(catalog, input.skill_id);
  const measured = skill.steps.filter((s) => s.criterion.type === 'measurement');
  const goal = (await loadSkillGoalRows(db, userId)).filter((g) => g.skill_id === skill.id).sort((a, b) => b.updated_at.localeCompare(a.updated_at))[0];

  let stepId = input.step_id ?? goal?.current_step_id ?? measured[0]?.id ?? null;
  const step = stepId ? skill.steps.find((s) => s.id === stepId) : undefined;
  if (input.step_id && !step) {
    const s = suggestIds(input.step_id, skill.steps);
    throw new ApiError(400, 'bad_request', `step '${input.step_id}' is not part of skill '${skill.id}'${s.length ? `; did you mean ${s.map((x) => `'${x}'`).join(' or ')}?` : ''}`);
  }
  const fromStep = step?.criterion.type === 'measurement' ? step.criterion : (measured[0]?.criterion as MeasurementCriterionT | undefined);
  const metric = input.metric ?? fromStep?.metric;
  if (!metric) {
    throw new ApiError(400, 'bad_request', `skill '${skill.id}' has no measurement steps; pass metric and unit, or log sets with log_workout for strength skills`);
  }
  const known = measured.map((s) => s.criterion as MeasurementCriterionT).find((c) => c.metric === metric);
  if (measured.length > 0 && !known) {
    const metrics = [...new Set(measured.map((s) => (s.criterion as MeasurementCriterionT).metric))];
    throw new ApiError(400, 'bad_request', `skill '${skill.id}' measures ${metrics.map((m) => `'${m}'`).join(', ')}, not '${metric}'`);
  }
  const unit = input.unit ?? known?.unit;
  if (!unit) throw new ApiError(400, 'bad_request', 'pass unit (cm, deg or s)');
  if (known && unit !== known.unit) throw new ApiError(400, 'bad_request', `${metric} is measured in ${known.unit}, not ${unit}; convert the value first`);
  const range = UNIT_RANGE[unit];
  if (input.value < range.min || input.value > range.max) {
    throw new ApiError(400, 'bad_request', `value ${input.value} ${unit} is out of range (${range.min} to ${range.max} ${unit})`);
  }
  if (step === undefined) stepId = null;

  const at = input.at ? new Date(input.at).toISOString() : new Date(now).toISOString();
  const row = await writeSyncedRow(db, userId, 'skill_measurements', { id: uuidv7(), skill_id: skill.id, step_id: stepId, metric, value: input.value, unit, at });
  const progress = await getSkillProgress(db, userId, skill.id, now);
  return {
    measurement: { id: row.id, skill_id: skill.id, step_id: stepId, metric, value: input.value, unit, at },
    progress: { current_step_id: progress.current_step_id, progress_pct: progress.progress_pct, ready_to_advance: progress.ready_to_advance },
  };
}

export async function deleteSkillGoal(db: D1Database, userId: string, skillId: string) {
  const catalog = await loadSkillCatalog(db);
  const skill = requireSkill(catalog, skillId);
  const goals = await liveRowsWhere(db, userId, 'user_skill_goals', 'skill_id', [skill.id]);
  if (goals.length === 0) {
    throw new ApiError(404, 'not_found', `there is no goal for skill '${skill.id}'; get_skill_progress (without skill_id) lists the active goals`);
  }
  const at = new Date().toISOString();
  await writeSyncedRows(db, userId, goals.map((g) => ({ table: 'user_skill_goals', row: { ...g, deleted_at: at } })));
  return { deleted: goals.map((g) => g.id), skill_id: skill.id, note: 'Logged sets and measurements are kept. To pause instead, call set_skill_goals with active=false.' };
}
