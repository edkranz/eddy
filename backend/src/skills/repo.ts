import type { EngineInput, EngineSkill, EngineSkillGoal, EngineSkillMeasurement } from '../engine/types';
import { Criterion, StepHistory } from '../shared/skills';

interface SkillDbRow { id: string; name: string; kind: 'strength' | 'flexibility'; straight_arm: number; description: string }
interface StepDbRow { id: string; skill_id: string; sort: number; exercise_id: string | null; name: string; criterion: string }
interface PrereqDbRow { step_id: string; requires_step_id: string }
interface GoalDbRow { id: string; skill_id: string; current_step_id: string | null; active: number; started_at: string; step_history: string; updated_at: string }
interface MeasurementDbRow { id: string; skill_id: string; step_id: string | null; metric: string; value: number; unit: string; at: string }

export interface SkillGoalRow {
  id: string;
  skill_id: string;
  current_step_id: string | null;
  active: boolean;
  started_at: string;
  step_history: StepHistory;
  updated_at: string;
}

function parseCriterion(raw: string): Criterion | null {
  try {
    const r = Criterion.safeParse(JSON.parse(raw));
    return r.success ? r.data : null;
  } catch {
    return null;
  }
}

function parseHistory(raw: string): StepHistory {
  try {
    const r = StepHistory.safeParse(JSON.parse(raw));
    return r.success ? r.data : [];
  } catch {
    return [];
  }
}

export async function loadSkillCatalog(db: D1Database): Promise<Map<string, EngineSkill>> {
  const results = await db.batch([
    db.prepare('SELECT id, name, kind, straight_arm, description FROM skills ORDER BY id'),
    db.prepare('SELECT id, skill_id, sort, exercise_id, name, criterion FROM skill_steps ORDER BY skill_id, sort'),
    db.prepare('SELECT step_id, requires_step_id FROM skill_step_prereqs ORDER BY step_id, requires_step_id'),
  ]);
  const [skills, steps, prereqs] = [results[0]!, results[1]!, results[2]!];
  const requires = new Map<string, string[]>();
  for (const p of prereqs.results as unknown as PrereqDbRow[]) {
    requires.set(p.step_id, [...(requires.get(p.step_id) ?? []), p.requires_step_id]);
  }
  const catalog = new Map<string, EngineSkill>();
  for (const s of skills.results as unknown as SkillDbRow[]) {
    catalog.set(s.id, { id: s.id, name: s.name, kind: s.kind, straightArm: s.straight_arm === 1, description: s.description, steps: [] });
  }
  for (const st of steps.results as unknown as StepDbRow[]) {
    const skill = catalog.get(st.skill_id);
    const criterion = parseCriterion(st.criterion);
    if (!skill || !criterion) continue;
    skill.steps.push({
      id: st.id,
      skillId: st.skill_id,
      sort: st.sort,
      exerciseId: st.exercise_id,
      name: st.name,
      criterion,
      requires: requires.get(st.id) ?? [],
    });
  }
  return catalog;
}

export async function loadSkillGoalRows(db: D1Database, userId: string): Promise<SkillGoalRow[]> {
  const r = await db
    .prepare(
      'SELECT id, skill_id, current_step_id, active, started_at, step_history, updated_at FROM user_skill_goals WHERE user_id = ? AND deleted_at IS NULL ORDER BY id',
    )
    .bind(userId)
    .all<GoalDbRow>();
  return r.results.map((g) => ({ ...g, active: g.active === 1, step_history: parseHistory(g.step_history) }));
}

export function toEngineGoal(row: SkillGoalRow, catalog: Map<string, EngineSkill>): EngineSkillGoal | null {
  const skill = catalog.get(row.skill_id);
  if (!skill) return null;
  const updatedAt = Date.parse(row.updated_at);
  const startedAt = Date.parse(row.started_at);
  return {
    id: row.id,
    skill,
    currentStepId: row.current_step_id,
    active: row.active,
    startedAt: Number.isNaN(startedAt) ? updatedAt : startedAt,
    updatedAt,
    stepHistory: row.step_history
      .map((h) => ({ stepId: h.step_id, at: Date.parse(h.at) }))
      .filter((h) => !Number.isNaN(h.at)),
  };
}

export async function loadSkillMeasurements(db: D1Database, userId: string): Promise<EngineSkillMeasurement[]> {
  const r = await db
    .prepare('SELECT id, skill_id, step_id, metric, value, unit, at FROM skill_measurements WHERE user_id = ? AND deleted_at IS NULL ORDER BY at')
    .bind(userId)
    .all<MeasurementDbRow>();
  return r.results
    .map((m) => ({ id: m.id, skillId: m.skill_id, stepId: m.step_id, metric: m.metric, value: m.value, unit: m.unit, at: Date.parse(m.at) }))
    .filter((m) => !Number.isNaN(m.at));
}

export async function loadEngineSkillData(
  db: D1Database,
  userId: string,
): Promise<Pick<EngineInput, 'skillGoals' | 'skillMeasurements'>> {
  const [catalog, goals, skillMeasurements] = await Promise.all([
    loadSkillCatalog(db),
    loadSkillGoalRows(db, userId),
    loadSkillMeasurements(db, userId),
  ]);
  return {
    skillGoals: goals.map((g) => toEngineGoal(g, catalog)).filter((g): g is EngineSkillGoal => g !== null),
    skillMeasurements,
  };
}
