import { loadEngineInput } from '../engine/load';
import { ancestorIds, nextStepId, successors } from '../engine/skill-graph';
import { type SessionScore, activeGoalsBySkill, evaluateGoal, pctOf } from '../engine/skills';
import type { EngineInput, EngineSkill, EngineSkillGoal } from '../engine/types';
import { ApiError } from '../lib/errors';
import { type SkillProgress, criterionLabel } from '../shared/skills';
import { loadSkillCatalog } from './repo';
import { suggestIds } from './suggest';

const iso = (ms: number) => new Date(ms).toISOString();
const scoreDto = (s: SessionScore) => ({ at: iso(s.at), pct: pctOf(s), met: s.met, summary: s.summary });

export function buildSkillProgress(skill: EngineSkill, goal: EngineSkillGoal | null, input: EngineInput): SkillProgress {
  const ev = goal
    ? evaluateGoal(goal, input.sets, input.skillMeasurements, { now: input.now, timezone: input.timezone, bodyweightKg: input.bodyweightKg })
    : null;
  const currentId = ev?.currentStepId ?? null;
  const inSkill = new Set(skill.steps.map((s) => s.id));
  const done = currentId ? ancestorIds(skill.steps, currentId) : new Set<string>();
  const next = new Set(
    currentId
      ? successors(skill.steps, currentId).map((s) => s.id)
      : skill.steps.filter((s) => !s.requires.some((r) => inSkill.has(r))).map((s) => s.id),
  );
  const statusOf = (id: string): 'done' | 'current' | 'next' | 'locked' =>
    id === currentId ? 'current' : done.has(id) ? 'done' : next.has(id) ? 'next' : 'locked';
  return {
    as_of: iso(input.now),
    skill: { id: skill.id, name: skill.name, kind: skill.kind, straight_arm: skill.straightArm, description: skill.description },
    goal: goal
      ? {
          id: goal.id,
          skill_id: skill.id,
          current_step_id: goal.currentStepId,
          active: goal.active,
          started_at: iso(goal.startedAt),
          step_history: goal.stepHistory.map((h) => ({ step_id: h.stepId, at: iso(h.at) })),
        }
      : null,
    current_step_id: currentId,
    next_step_id: ev ? ev.nextStepId : nextStepId(skill.steps, null),
    progress_pct: ev?.progressPct ?? 0,
    ready_to_advance: ev?.readyToAdvance ?? false,
    stalled: ev?.stalled ?? false,
    trend: ev?.trend ?? null,
    best_recent: ev?.bestRecent ? scoreDto(ev.bestRecent) : null,
    history: (ev?.history ?? []).map(scoreDto),
    measurements: input.skillMeasurements
      .filter((m) => m.skillId === skill.id)
      .sort((a, b) => a.at - b.at)
      .map((m) => ({ id: m.id, at: iso(m.at), metric: m.metric, value: m.value, unit: m.unit, step_id: m.stepId })),
    advances_14d: ev?.advances14d ?? 0,
    steps: [...skill.steps]
      .sort((a, b) => a.sort - b.sort)
      .map((s) => ({
        id: s.id,
        name: s.name,
        sort: s.sort,
        exercise_id: s.exerciseId,
        criterion: s.criterion,
        criterion_label: criterionLabel(s.criterion),
        requires: s.requires,
        status: statusOf(s.id),
      })),
  };
}

export function latestGoalFor(goals: EngineSkillGoal[], skillId: string): EngineSkillGoal | null {
  const latest = (list: EngineSkillGoal[]) =>
    list.reduce<EngineSkillGoal | null>((best, g) => (best === null || g.updatedAt > best.updatedAt ? g : best), null);
  const mine = goals.filter((g) => g.skill.id === skillId);
  return latest(mine.filter((g) => g.active)) ?? latest(mine);
}

export async function getSkillProgress(db: D1Database, userId: string, skillId: string, now: number): Promise<SkillProgress> {
  const catalog = await loadSkillCatalog(db);
  const skill = catalog.get(skillId);
  if (!skill) {
    throw new ApiError(404, 'not_found', `skill '${skillId}' not found`, { suggestions: suggestIds(skillId, [...catalog.values()]) });
  }
  const input = await loadEngineInput(db, userId, now);
  return buildSkillProgress(skill, latestGoalFor(input.skillGoals, skillId), input);
}

export async function listGoalProgress(db: D1Database, userId: string, now: number): Promise<SkillProgress[]> {
  const input = await loadEngineInput(db, userId, now);
  return activeGoalsBySkill(input.skillGoals).map((g) => buildSkillProgress(g.skill, g, input));
}

export interface AvailableSkill {
  id: string;
  name: string;
  kind: 'strength' | 'flexibility';
  straight_arm: boolean;
  steps: number;
}

export async function listAvailableSkills(db: D1Database): Promise<AvailableSkill[]> {
  return [...(await loadSkillCatalog(db)).values()].map((s) => ({
    id: s.id,
    name: s.name,
    kind: s.kind,
    straight_arm: s.straightArm,
    steps: s.steps.length,
  }));
}
