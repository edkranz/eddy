import { writeSyncedRow } from '../db/server-write';
import { advancesBetween, firstStepId, stepDistance } from '../engine/skill-graph';
import { loadEngineInput } from '../engine/load';
import { inferStartStepId, SKILL_JUMP_WINDOW_DAYS } from '../engine/skills';
import type { Warning } from '../shared/plans';
import { ApiError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import type { GoalDto } from '../shared/skills';
import { loadSkillCatalog, loadSkillGoalRows } from './repo';
import { suggestIds } from './suggest';

export interface SetSkillGoalInput {
  skill_id: string;
  current_step_id?: string;
  active?: boolean;
}

const DAY_MS = 86_400_000;

export async function setSkillGoals(
  db: D1Database,
  userId: string,
  inputs: SetSkillGoalInput[],
  now: number,
): Promise<{ goals: GoalDto[]; warnings: Warning[] }> {
  const catalog = await loadSkillCatalog(db);
  const seen = new Set<string>();
  for (const i of inputs) {
    const skill = catalog.get(i.skill_id);
    if (!skill) {
      throw new ApiError(404, 'not_found', `skill '${i.skill_id}' not found`, { suggestions: suggestIds(i.skill_id, [...catalog.values()]) });
    }
    if (seen.has(i.skill_id)) throw new ApiError(400, 'bad_request', `skill '${i.skill_id}' appears more than once`);
    seen.add(i.skill_id);
    if (i.current_step_id !== undefined && !skill.steps.some((s) => s.id === i.current_step_id)) {
      throw new ApiError(400, 'bad_request', `step '${i.current_step_id}' is not part of skill '${skill.id}'`, {
        suggestions: suggestIds(i.current_step_id, skill.steps),
      });
    }
  }

  const existing = await loadSkillGoalRows(db, userId);
  // Spec §13 K3: a new goal without a step starts where the history already is (the engine's 56-day window). Loaded
  // once, only when needed.
  let engineHistory: { sets: Parameters<typeof inferStartStepId>[1]; bodyweightKg: number | null } | null = null;
  const historyFor = async () => (engineHistory ??= await loadEngineInput(db, userId, now));
  const nowIso = new Date(now).toISOString();
  const warnings: Warning[] = [];
  const goals: GoalDto[] = [];
  for (const i of inputs) {
    const skill = catalog.get(i.skill_id);
    if (!skill) continue;
    // Latest non-deleted goal for the skill (Review Focus 1: update it rather than create a second one).
    const prev = existing
      .filter((g) => g.skill_id === skill.id)
      .sort((a, b) => b.updated_at.localeCompare(a.updated_at))[0];
    const stepHistory = prev ? [...prev.step_history] : [];
    const oldStep = prev?.current_step_id ?? null;
    let newStep = i.current_step_id ?? oldStep;
    if (newStep === null) {
      const h = prev ? null : await historyFor();
      newStep = h ? inferStartStepId(skill.steps, h.sets, h.bodyweightKg) : firstStepId(skill.steps);
    }

    if (newStep !== null && newStep !== oldStep) {
      if (oldStep !== null) {
        const d = stepDistance(skill.steps, oldStep, newStep);
        const recent = advancesBetween(
          stepHistory.map((h) => ({ stepId: h.step_id, at: Date.parse(h.at) })),
          skill.steps,
          now - SKILL_JUMP_WINDOW_DAYS * DAY_MS,
          now,
        );
        if (d !== null && d >= 2) {
          warnings.push({
            code: 'skill_step_jump',
            message: `${skill.name}: moved ${d} steps ahead in one go (${oldStep} → ${newStep}). Advance one step at a time.`,
          });
        } else if (d === 1 && recent >= 1) {
          const tendon = skill.straightArm ? 'Straight-arm tendons adapt slowly; ' : '';
          warnings.push({
            code: 'skill_step_jump',
            message: `${skill.name}: second step advance within 14 days (${oldStep} → ${newStep}). ${tendon}hold each step for about 2 weeks.`,
          });
        }
      }
      stepHistory.push({ step_id: newStep, at: nowIso });
    }

    goals.push({
      id: prev?.id ?? uuidv7(),
      skill_id: skill.id,
      current_step_id: newStep,
      active: i.active ?? prev?.active ?? true,
      started_at: prev?.started_at ?? nowIso,
      step_history: stepHistory,
    });
  }

  // Contracts §13: server-side writes go through writeSyncedRow, which reserves the server_seq inside the write
  // (so the app pulls the change) and never touches another user's row. Validation above already passed for all.
  for (const g of goals) {
    await writeSyncedRow(db, userId, 'user_skill_goals', { ...g, deleted_at: null });
  }
  return { goals, warnings };
}
