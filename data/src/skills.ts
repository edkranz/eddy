import { readdir, readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { z } from 'zod';
import { Criterion } from '../../backend/src/shared/skills';
import { upsertSql } from './sql';

const Slug = z.string().regex(/^[a-z0-9]+(?:-[a-z0-9]+)*$/, 'must be a kebab-case slug');

export const SkillStepFile = z
  .object({
    id: Slug,
    name: z.string().min(2),
    exercise_id: Slug.nullable(),
    // Validated with the backend zod schema in validateSkillRows, so the two packages never mix zod instances.
    criterion: z.unknown(),
    requires: z.array(Slug).optional(),
  })
  .strict();

export const SkillFile = z
  .object({
    id: Slug,
    name: z.string().min(2),
    kind: z.enum(['strength', 'flexibility']),
    straight_arm: z.boolean(),
    description: z.string().min(20),
    steps: z.array(SkillStepFile).min(1),
  })
  .strict();
export type SkillFile = z.infer<typeof SkillFile>;

export interface ExerciseRef {
  id: string;
  tracking_type: string;
}
export interface SkillRow {
  id: string;
  name: string;
  kind: 'strength' | 'flexibility';
  straight_arm: boolean;
  description: string;
  ref_version: number;
}
export interface SkillStepRow {
  id: string;
  skill_id: string;
  sort: number;
  exercise_id: string | null;
  name: string;
  criterion: Criterion;
  ref_version: number;
}
export interface PrereqRow {
  step_id: string;
  requires_step_id: string;
}
export interface SkillRows {
  skills: SkillRow[];
  skill_steps: SkillStepRow[];
  skill_step_prereqs: PrereqRow[];
}

const REPS_TRACKING = new Set(['bodyweight_reps', 'weight_reps', 'reps_per_side']);
const HOLD_TRACKING = new Set(['hold', 'hold_per_side', 'duration']);

export function parseSkillFile(raw: unknown, fileName: string): SkillFile {
  const r = SkillFile.safeParse(raw);
  if (!r.success) {
    throw new Error(`${fileName}: ${r.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('; ')}`);
  }
  if (fileName !== `${r.data.id}.json`) throw new Error(`${fileName}: file name must be ${r.data.id}.json`);
  return r.data;
}

export function buildSkillRows(files: SkillFile[], version: number): SkillRows {
  const rows: SkillRows = { skills: [], skill_steps: [], skill_step_prereqs: [] };
  for (const f of [...files].sort((a, b) => a.id.localeCompare(b.id))) {
    rows.skills.push({ id: f.id, name: f.name, kind: f.kind, straight_arm: f.straight_arm, description: f.description, ref_version: version });
    f.steps.forEach((s, i) => {
      rows.skill_steps.push({
        id: s.id,
        skill_id: f.id,
        sort: i + 1,
        exercise_id: s.exercise_id,
        name: s.name,
        // Checked by validateSkillRows before any output is written.
        criterion: s.criterion as Criterion,
        ref_version: version,
      });
      const requires = s.requires ?? (i === 0 ? [] : [f.steps[i - 1]!.id]);
      for (const r of requires) rows.skill_step_prereqs.push({ step_id: s.id, requires_step_id: r });
    });
  }
  return rows;
}

export function findCycles(prereqs: PrereqRow[], stepIds: Set<string>): string[] {
  const indegree = new Map<string, number>([...stepIds].map((id) => [id, 0]));
  const dependents = new Map<string, string[]>();
  for (const p of prereqs) {
    if (!stepIds.has(p.step_id) || !stepIds.has(p.requires_step_id)) continue;
    indegree.set(p.step_id, (indegree.get(p.step_id) ?? 0) + 1);
    dependents.set(p.requires_step_id, [...(dependents.get(p.requires_step_id) ?? []), p.step_id]);
  }
  const queue = [...indegree].filter(([, d]) => d === 0).map(([id]) => id);
  let visited = 0;
  while (queue.length > 0) {
    const id = queue.shift() as string;
    visited++;
    for (const next of dependents.get(id) ?? []) {
      const d = (indegree.get(next) ?? 0) - 1;
      indegree.set(next, d);
      if (d === 0) queue.push(next);
    }
  }
  if (visited === stepIds.size) return [];
  const stuck = [...indegree].filter(([, d]) => d > 0).map(([id]) => id).sort();
  return [`prerequisite cycle among steps: ${stuck.join(', ')}`];
}

export function validateSkillRows(rows: SkillRows, exercises: Map<string, ExerciseRef>): string[] {
  const errors: string[] = [];
  const kindOf = new Map<string, SkillRow['kind']>();
  for (const s of rows.skills) {
    if (kindOf.has(s.id)) errors.push(`duplicate skill id '${s.id}'`);
    kindOf.set(s.id, s.kind);
  }
  const stepIds = new Set<string>();
  const metricUnits = new Map<string, string>();
  for (const st of rows.skill_steps) {
    if (stepIds.has(st.id)) errors.push(`duplicate step id '${st.id}'`);
    stepIds.add(st.id);
    const parsed = Criterion.safeParse(st.criterion);
    if (!parsed.success) {
      errors.push(`step '${st.id}': invalid criterion: ${parsed.error.issues.map((i) => `${i.path.join('.')} ${i.message}`).join('; ')}`);
      continue;
    }
    const c = parsed.data;
    const setBased = c.type === 'reps' || c.type === 'hold' || c.type === 'negatives';
    const kind = kindOf.get(st.skill_id);
    if (kind === 'strength' && !setBased) errors.push(`step '${st.id}': strength steps need a reps, hold or negatives criterion`);
    if (kind === 'flexibility' && setBased) errors.push(`step '${st.id}': flexibility steps need a measurement or self_assessed criterion`);
    if (st.exercise_id === null) {
      if (setBased) errors.push(`step '${st.id}': ${c.type} criterion needs an exercise_id`);
    } else {
      const ex = exercises.get(st.exercise_id);
      if (!ex) {
        errors.push(`step '${st.id}': exercise '${st.exercise_id}' not found`);
      } else if (setBased) {
        const allowed = c.type === 'hold' ? HOLD_TRACKING : REPS_TRACKING;
        if (!allowed.has(ex.tracking_type)) {
          errors.push(`step '${st.id}': ${c.type} criterion does not fit tracking_type '${ex.tracking_type}' of '${ex.id}'`);
        }
        if (ex.tracking_type.endsWith('_per_side') && !c.per_side) {
          errors.push(`step '${st.id}': '${ex.id}' is tracked per side, so the criterion needs per_side: true`);
        }
      }
    }
    if (setBased) {
      for (const altId of c.alt_exercise_ids ?? []) {
        const alt = exercises.get(altId);
        if (!alt) {
          errors.push(`step '${st.id}': alternate exercise '${altId}' not found`);
          continue;
        }
        const allowed = c.type === 'hold' ? HOLD_TRACKING : REPS_TRACKING;
        if (!allowed.has(alt.tracking_type)) {
          errors.push(`step '${st.id}': ${c.type} criterion does not fit tracking_type '${alt.tracking_type}' of '${alt.id}'`);
        }
      }
    }
    if (c.type === 'measurement') {
      const key = `${st.skill_id}/${c.metric}`;
      const unit = metricUnits.get(key);
      if (unit !== undefined && unit !== c.unit) {
        errors.push(`step '${st.id}': metric '${c.metric}' uses unit '${c.unit}' but an earlier step uses '${unit}'`);
      }
      metricUnits.set(key, c.unit);
    }
  }
  for (const p of rows.skill_step_prereqs) {
    if (p.step_id === p.requires_step_id) errors.push(`step '${p.step_id}' requires itself`);
    else if (!stepIds.has(p.requires_step_id)) errors.push(`step '${p.step_id}' requires unknown step '${p.requires_step_id}'`);
  }
  errors.push(...findCycles(rows.skill_step_prereqs.filter((p) => p.step_id !== p.requires_step_id), stepIds));
  return errors;
}

const q = (v: string | number | null): string =>
  v === null ? 'NULL' : typeof v === 'number' ? String(v) : `'${v.replace(/'/g, "''")}'`;

export function skillRowsToSql(rows: SkillRows): string {
  // One statement per line and no comment lines: backend/vitest.config.ts runs each line as a statement.
  // Unchanged rows are left alone (see upsertSql), so re-running the seed writes nothing.
  const lines: string[] = [];
  for (const s of rows.skills) {
    lines.push(upsertSql('skills', ['id'], ['id', 'name', 'kind', 'straight_arm', 'description', 'ref_version'], [
      q(s.id), q(s.name), q(s.kind), s.straight_arm ? '1' : '0', q(s.description), q(s.ref_version),
    ]));
  }
  for (const st of rows.skill_steps) {
    lines.push(upsertSql('skill_steps', ['id'], ['id', 'skill_id', 'sort', 'exercise_id', 'name', 'criterion', 'ref_version'], [
      q(st.id), q(st.skill_id), q(st.sort), q(st.exercise_id), q(st.name), q(JSON.stringify(st.criterion)), q(st.ref_version),
    ]));
  }
  // Drop only the edges that are gone, then add the new ones.
  const edges = rows.skill_step_prereqs.map((p) => `(${q(p.step_id)}, ${q(p.requires_step_id)})`);
  lines.push(
    edges.length === 0
      ? 'DELETE FROM skill_step_prereqs;'
      : `DELETE FROM skill_step_prereqs WHERE (step_id, requires_step_id) NOT IN (VALUES ${edges.join(', ')});`,
  );
  for (const edge of edges) lines.push(`INSERT OR IGNORE INTO skill_step_prereqs (step_id, requires_step_id) VALUES ${edge};`);
  return `${lines.join('\n')}\n`;
}

export async function loadSkillFiles(dir: string): Promise<SkillFile[]> {
  const names = (await readdir(dir)).filter((n) => n.endsWith('.json')).sort();
  return Promise.all(names.map(async (n) => parseSkillFile(JSON.parse(await readFile(join(dir, n), 'utf8')), n)));
}

export async function buildSkillsArtifacts(opts: {
  skillsDir: string;
  exercises: ExerciseRef[];
  version: number;
}): Promise<{ sql: string; json: SkillRows }> {
  const rows = buildSkillRows(await loadSkillFiles(opts.skillsDir), opts.version);
  const errors = validateSkillRows(rows, new Map(opts.exercises.map((e) => [e.id, e])));
  if (errors.length > 0) throw new Error(`skill data invalid:\n  - ${errors.join('\n  - ')}`);
  return { sql: skillRowsToSql(rows), json: rows };
}
