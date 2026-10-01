import type { Warning } from '../shared/plans';
import type { TemplateDoc } from '../shared/template-doc';
import { advancesBetween, stepDistance } from './skill-graph';
import { SKILL_JUMP_WINDOW_DAYS, activeGoalsBySkill } from './skills';
import type { EngineSkillGoal, SkillSet } from './types';
import type { PlanRule } from './validate-plan';

/** Spec §7.3 / research: straight-arm sessions should be at least 48 h apart. */
export const STRAIGHT_ARM_MIN_GAP_H = 48;
const HOUR_MS = 3_600_000;
const DAY_MS = 86_400_000;

export interface PlannedDoc {
  plannedAt: number;
  doc: TemplateDoc;
}

export function docExerciseIds(doc: TemplateDoc): string[] {
  const ids: string[] = [];
  for (const block of doc.blocks) {
    for (const item of block.items) if (!ids.includes(item.exercise_id)) ids.push(item.exercise_id);
  }
  return ids;
}

export function straightArmSpacing(a: {
  plannedAt: number;
  doc: TemplateDoc;
  exercises: ReadonlyMap<string, { straightArm: boolean }>;
  sets: SkillSet[];
  otherPlanned: PlannedDoc[];
}): Warning[] {
  const isStraightArm = (id: string) => a.exercises.get(id)?.straightArm === true;
  const planned = docExerciseIds(a.doc).filter(isStraightArm);
  if (planned.length === 0) return [];

  const sessionStart = new Map<string, number>();
  for (const s of a.sets) {
    if (s.type === 'warmup' || !isStraightArm(s.exerciseId)) continue;
    const t = sessionStart.get(s.workoutId);
    if (t === undefined || s.at < t) sessionStart.set(s.workoutId, s.at);
  }
  const times = [...sessionStart.values()];
  for (const p of a.otherPlanned) {
    // Same slot = an alternative variant of this plan, not a second session.
    if (p.plannedAt !== a.plannedAt && docExerciseIds(p.doc).some(isStraightArm)) times.push(p.plannedAt);
  }

  let nearest: number | null = null;
  for (const t of times) {
    const gap = Math.abs(t - a.plannedAt);
    if (gap < STRAIGHT_ARM_MIN_GAP_H * HOUR_MS && (nearest === null || gap < Math.abs(nearest - a.plannedAt))) nearest = t;
  }
  if (nearest === null) return [];
  const hours = Math.round(Math.abs(nearest - a.plannedAt) / HOUR_MS);
  const relation = nearest <= a.plannedAt ? 'after' : 'before';
  return [
    {
      code: 'straight_arm_spacing',
      exercise_id: planned[0]!,
      message: `Straight-arm work (${planned.join(', ')}) is planned ${hours}h ${relation} another straight-arm session. Keep straight-arm sessions at least ${STRAIGHT_ARM_MIN_GAP_H}h apart; tendons adapt more slowly than muscle.`,
    },
  ];
}

export function skillStepJump(a: { plannedAt: number; doc: TemplateDoc; goals: EngineSkillGoal[] }): Warning[] {
  const planned = new Set(docExerciseIds(a.doc));
  const out: Warning[] = [];
  for (const g of activeGoalsBySkill(a.goals)) {
    const steps = g.skill.steps;
    const current = steps.find((s) => s.id === g.currentStepId);
    if (!current) continue;

    const distanceByExercise = new Map<string, number>();
    for (const s of steps) {
      if (s.exerciseId === null || !planned.has(s.exerciseId)) continue;
      const d = stepDistance(steps, current.id, s.id);
      if (d === null) continue;
      const prev = distanceByExercise.get(s.exerciseId);
      if (prev === undefined || d < prev) distanceByExercise.set(s.exerciseId, d);
    }
    let jump = 0;
    let exerciseId: string | undefined;
    for (const [ex, d] of distanceByExercise) {
      if (d > jump) {
        jump = d;
        exerciseId = ex;
      }
    }
    if (jump === 0) continue;

    if (jump >= 2) {
      out.push({
        code: 'skill_step_jump',
        exercise_id: exerciseId,
        message: `${g.skill.name}: the plan uses a step ${jump} steps beyond the current step (${current.name}). Advance one step at a time.`,
      });
      continue;
    }
    const recent = advancesBetween(g.stepHistory, steps, a.plannedAt - SKILL_JUMP_WINDOW_DAYS * DAY_MS, a.plannedAt);
    if (recent >= 1) {
      out.push({
        code: 'skill_step_jump',
        exercise_id: exerciseId,
        message: `${g.skill.name}: this would be the second step advance within 14 days (current step: ${current.name}). Hold each step for about 2 weeks${g.skill.straightArm ? '; straight-arm tendons adapt slowly' : ''}.`,
      });
    }
  }
  return out;
}

/** M4 context: logged sets come from the engine input; planned sessions before and after the candidate both count. */
export const straightArmSpacingRule: PlanRule = (ctx) =>
  straightArmSpacing({
    plannedAt: ctx.plan.at,
    doc: ctx.plan.doc,
    exercises: ctx.exercises,
    sets: ctx.engine.sets,
    otherPlanned: [...ctx.earlierPlans, ...(ctx.laterPlans ?? [])].map((p) => ({ plannedAt: p.at, doc: p.doc })),
  });

export const skillStepJumpRule: PlanRule = (ctx) =>
  skillStepJump({ plannedAt: ctx.plan.at, doc: ctx.plan.doc, goals: ctx.engine.skillGoals });
