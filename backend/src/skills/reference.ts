export interface SkillReference {
  skills: { id: string; name: string; kind: string; straight_arm: boolean; description: string; ref_version: number }[];
  skill_steps: {
    id: string;
    skill_id: string;
    sort: number;
    exercise_id: string | null;
    name: string;
    criterion: unknown;
    ref_version: number;
  }[];
  skill_step_prereqs: { step_id: string; requires_step_id: string }[];
}

interface SkillDbRow { id: string; name: string; kind: string; straight_arm: number; description: string; ref_version: number }
interface StepDbRow { id: string; skill_id: string; sort: number; exercise_id: string | null; name: string; criterion: string; ref_version: number }
interface PrereqDbRow { step_id: string; requires_step_id: string }

/** Skill reference rows newer than `since`, for GET /v1/reference. */
export async function loadSkillReference(db: D1Database, since: number): Promise<SkillReference> {
  const results = await db.batch([
    db.prepare('SELECT id, name, kind, straight_arm, description, ref_version FROM skills WHERE ref_version > ? ORDER BY id').bind(since),
    db
      .prepare('SELECT id, skill_id, sort, exercise_id, name, criterion, ref_version FROM skill_steps WHERE ref_version > ? ORDER BY skill_id, sort')
      .bind(since),
    db
      .prepare(
        'SELECT p.step_id, p.requires_step_id FROM skill_step_prereqs p JOIN skill_steps s ON s.id = p.step_id WHERE s.ref_version > ? ORDER BY p.step_id, p.requires_step_id',
      )
      .bind(since),
  ]);
  const [skills, steps, prereqs] = [results[0]!, results[1]!, results[2]!];
  return {
    skills: (skills.results as unknown as SkillDbRow[]).map((s) => ({ ...s, straight_arm: s.straight_arm === 1 })),
    skill_steps: (steps.results as unknown as StepDbRow[]).map((s) => ({ ...s, criterion: JSON.parse(s.criterion) as unknown })),
    skill_step_prereqs: prereqs.results as unknown as PrereqDbRow[],
  };
}
