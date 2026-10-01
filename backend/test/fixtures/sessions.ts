import { resolveFlexGoalMuscles } from '../../src/engine/stretch';
import { uuidv7 } from '../../src/lib/ids';
import { type Change, goalChange, iso, sync } from '../skills-helpers';

export interface SessionSetSpec {
  type?: 'warmup' | 'normal' | 'drop' | 'failure' | 'negative';
  side?: 'left' | 'right' | null;
  weight_kg?: number;
  reps?: number;
  hold_s?: number;
  duration_s?: number;
  rir?: number;
}

/** One finished app workout at `at`, pushed through /v1/sync like the app does. Returns the workout id. */
export async function insertSession(
  token: string,
  opts: { at: number; name?: string; exercises: { exerciseId: string; sets: SessionSetSpec[] }[] },
): Promise<string> {
  const workoutId = uuidv7();
  const t = iso(opts.at);
  const base = { created_at: t, updated_at: t, deleted_at: null };
  const changes: Change[] = [
    { table: 'workouts', row: { id: workoutId, name: opts.name ?? 'Test session', started_at: t, ended_at: iso(opts.at + 3_600_000), source: 'app', ...base } },
  ];
  opts.exercises.forEach((e, i) => {
    const wexId = uuidv7();
    changes.push({ table: 'workout_exercises', row: { id: wexId, workout_id: workoutId, exercise_id: e.exerciseId, sort: i, ...base } });
    e.sets.forEach((s, j) => changes.push({
      table: 'sets',
      row: {
        id: uuidv7(), workout_exercise_id: wexId, sort: j, type: s.type ?? 'normal', side: s.side ?? null,
        weight_kg: s.weight_kg ?? null, reps: s.reps ?? null, hold_s: s.hold_s ?? null, duration_s: s.duration_s ?? null,
        rir: s.rir ?? null, rir_estimated: s.rir === undefined, is_max_test: false,
        completed_at: iso(opts.at + (j + 1) * 60_000), ...base,
      },
    }));
  });
  const res = await sync(token, changes);
  if (res.rejected.length > 0) throw new Error(`session rejected: ${JSON.stringify(res.rejected)}`);
  return workoutId;
}

/** Starts an active goal on `skillId` at its first step, through /v1/sync. */
export async function activateFlexGoal(db: D1Database, token: string, skillId: string): Promise<void> {
  const step = await db.prepare('SELECT id FROM skill_steps WHERE skill_id = ?1 ORDER BY sort LIMIT 1').bind(skillId).first<{ id: string }>();
  if (!step) throw new Error(`skill ${skillId} has no steps`);
  const now = Date.now();
  const res = await sync(token, [goalChange({ skill_id: skillId, current_step_id: step.id, started_at: now, history: [[step.id, now]] })]);
  if (res.rejected.length > 0) throw new Error(`goal rejected: ${JSON.stringify(res.rejected)}`);
}

/** Resolves a skill's muscles the same way the engine does, reading exercises straight from D1. */
export async function flexSkillMuscles(db: D1Database, skillId: string): Promise<string[]> {
  const steps = await db.prepare('SELECT skill_id, exercise_id FROM skill_steps WHERE skill_id = ?1 AND exercise_id IS NOT NULL')
    .bind(skillId).all<{ skill_id: string; exercise_id: string }>();
  const exercises = new Map<string, { muscles: { muscleId: string; role: string }[] }>();
  for (const s of steps.results) {
    const row = await db.prepare('SELECT muscles FROM exercises WHERE id = ?1').bind(s.exercise_id).first<{ muscles: string }>();
    if (row) {
      const ms = JSON.parse(row.muscles) as { muscle_id: string; role: string }[];
      exercises.set(s.exercise_id, { muscles: ms.map((m) => ({ muscleId: m.muscle_id, role: m.role })) });
    }
  }
  return resolveFlexGoalMuscles([skillId], steps.results.map((r) => ({ skillId: r.skill_id, exerciseId: r.exercise_id })), exercises);
}

/** The first seeded flexibility skill (by id) that targets `muscleId`. */
export async function flexSkillCovering(db: D1Database, muscleId: string): Promise<string> {
  const skills = await db.prepare("SELECT id FROM skills WHERE kind = 'flexibility' ORDER BY id").all<{ id: string }>();
  for (const s of skills.results) if ((await flexSkillMuscles(db, s.id)).includes(muscleId)) return s.id;
  throw new Error(`no seeded flexibility skill targets ${muscleId}`);
}
