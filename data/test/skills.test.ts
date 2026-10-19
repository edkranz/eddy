import { describe, expect, it } from 'vitest';
import {
  buildSkillRows,
  findCycles,
  parseSkillFile,
  skillRowsToSql,
  validateSkillRows,
  type ExerciseRef,
  type SkillFile,
} from '../src/skills';

const EXERCISES = new Map<string, ExerciseRef>([
  ['ex-hold', { id: 'ex-hold', tracking_type: 'hold' }],
  ['ex-reps', { id: 'ex-reps', tracking_type: 'bodyweight_reps' }],
  ['ex-side', { id: 'ex-side', tracking_type: 'reps_per_side' }],
  ['ex-stretch', { id: 'ex-stretch', tracking_type: 'hold' }],
]);

function file(over: Partial<SkillFile> = {}): SkillFile {
  return {
    id: 'alpha',
    name: 'Alpha',
    kind: 'strength',
    straight_arm: false,
    description: 'A test ladder with enough words.',
    steps: [
      { id: 'alpha-one', name: 'One', exercise_id: 'ex-reps', criterion: { type: 'reps', sets: 3, target: 8, max_rir: 2 } },
      { id: 'alpha-two', name: 'Two', exercise_id: 'ex-hold', criterion: { type: 'hold', sets: 3, target: 15 } },
    ],
    ...over,
  };
}

const errorsFor = (files: SkillFile[]) => validateSkillRows(buildSkillRows(files, 1), EXERCISES);

describe('parseSkillFile', () => {
  it('accepts a valid file', () => {
    expect(parseSkillFile(file(), 'alpha.json').id).toBe('alpha');
  });
  it('rejects a file whose name does not match its id', () => {
    expect(() => parseSkillFile(file(), 'beta.json')).toThrow('beta.json: file name must be alpha.json');
  });
  it('rejects unknown keys and bad slugs', () => {
    expect(() => parseSkillFile({ ...file(), colour: 'red' }, 'alpha.json')).toThrow('alpha.json');
    expect(() => parseSkillFile(file({ id: 'Alpha' }), 'Alpha.json')).toThrow('id');
  });
});

describe('buildSkillRows', () => {
  it('numbers steps from 1 and chains default prerequisites', () => {
    const rows = buildSkillRows([file()], 7);
    expect(rows.skills).toEqual([
      { id: 'alpha', name: 'Alpha', kind: 'strength', straight_arm: false, description: 'A test ladder with enough words.', ref_version: 7 },
    ]);
    expect(rows.skill_steps.map((s) => [s.id, s.skill_id, s.sort, s.ref_version])).toEqual([
      ['alpha-one', 'alpha', 1, 7],
      ['alpha-two', 'alpha', 2, 7],
    ]);
    expect(rows.skill_step_prereqs).toEqual([{ step_id: 'alpha-two', requires_step_id: 'alpha-one' }]);
  });

  it('uses explicit requires instead of the default chain', () => {
    const f = file();
    f.steps[1] = { ...f.steps[1]!, requires: [] };
    f.steps[0] = { ...f.steps[0]!, requires: ['other-root'] };
    expect(buildSkillRows([f], 1).skill_step_prereqs).toEqual([{ step_id: 'alpha-one', requires_step_id: 'other-root' }]);
  });
});

describe('validateSkillRows', () => {
  it('checks alt_exercise_ids like the step exercise: known, and fitting the criterion', () => {
    const withAlts = (alts: string[]) => {
      const f = file();
      f.steps[0] = { ...f.steps[0]!, criterion: { type: 'reps', sets: 3, target: 8, alt_exercise_ids: alts } };
      return errorsFor([f]);
    };
    expect(withAlts(['ex-reps'])).toEqual([]);
    expect(withAlts(['ex-missing'])).toEqual([expect.stringContaining("alternate exercise 'ex-missing' not found")]);
    expect(withAlts(['ex-hold'])).toEqual([expect.stringContaining("does not fit tracking_type 'hold' of 'ex-hold'")]);
  });

  it('passes a valid ladder', () => {
    expect(errorsFor([file()])).toEqual([]);
  });

  it('reports unknown exercises', () => {
    const f = file();
    f.steps[0] = { ...f.steps[0]!, exercise_id: 'nope' };
    expect(errorsFor([f])).toContain("step 'alpha-one': exercise 'nope' not found");
  });

  it('reports unknown prerequisite steps and self edges', () => {
    const f = file();
    f.steps[0] = { ...f.steps[0]!, requires: ['ghost-step'] };
    f.steps[1] = { ...f.steps[1]!, requires: ['alpha-two'] };
    const errors = errorsFor([f]);
    expect(errors).toContain("step 'alpha-one' requires unknown step 'ghost-step'");
    expect(errors).toContain("step 'alpha-two' requires itself");
  });

  it('reports cycles', () => {
    const f = file();
    f.steps[0] = { ...f.steps[0]!, requires: ['alpha-two'] };
    expect(errorsFor([f])).toContain('prerequisite cycle among steps: alpha-one, alpha-two');
  });

  it('reports duplicate skill and step ids', () => {
    const errors = errorsFor([file(), file()]);
    expect(errors).toContain("duplicate skill id 'alpha'");
    expect(errors).toContain("duplicate step id 'alpha-one'");
  });

  it('requires per_side on per-side exercises', () => {
    const f = file();
    f.steps[0] = { ...f.steps[0]!, exercise_id: 'ex-side' };
    expect(errorsFor([f])).toContain("step 'alpha-one': 'ex-side' is tracked per side, so the criterion needs per_side: true");
  });

  it('rejects a criterion that does not fit the tracking type', () => {
    const f = file();
    f.steps[1] = { ...f.steps[1]!, exercise_id: 'ex-reps' };
    expect(errorsFor([f])).toContain("step 'alpha-two': hold criterion does not fit tracking_type 'bodyweight_reps' of 'ex-reps'");
  });

  it('requires an exercise for set-based criteria', () => {
    const f = file();
    f.steps[1] = { ...f.steps[1]!, exercise_id: null };
    expect(errorsFor([f])).toContain("step 'alpha-two': hold criterion needs an exercise_id");
  });

  it('enforces criterion types by skill kind', () => {
    const flex = file({
      id: 'flex',
      kind: 'flexibility',
      steps: [{ id: 'flex-one', name: 'One', exercise_id: 'ex-stretch', criterion: { type: 'hold', sets: 3, target: 30 } }],
    });
    const strength = file({
      id: 'str',
      steps: [
        { id: 'str-one', name: 'One', exercise_id: null, criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 0 } },
      ],
    });
    const errors = errorsFor([flex, strength]);
    expect(errors).toContain("step 'flex-one': flexibility steps need a measurement or self_assessed criterion");
    expect(errors).toContain("step 'str-one': strength steps need a reps, hold or negatives criterion");
  });

  it('rejects invalid criteria', () => {
    const f = file();
    f.steps[1] = { ...f.steps[1]!, criterion: { type: 'hold', sets: 3 } };
    expect(errorsFor([f]).some((e) => e.startsWith("step 'alpha-two': invalid criterion"))).toBe(true);
  });

  it('rejects a metric that changes unit within a skill', () => {
    const f = file({
      id: 'flex',
      kind: 'flexibility',
      steps: [
        { id: 'flex-one', name: 'One', exercise_id: 'ex-stretch', criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 20 } },
        { id: 'flex-two', name: 'Two', exercise_id: 'ex-stretch', criterion: { type: 'measurement', metric: 'hip_to_floor', unit: 'deg', comparator: 'lte', target: 0 } },
      ],
    });
    expect(errorsFor([f])).toContain("step 'flex-two': metric 'hip_to_floor' uses unit 'deg' but an earlier step uses 'cm'");
  });
});

describe('findCycles', () => {
  it('returns nothing for a DAG with a diamond', () => {
    const ids = new Set(['a', 'b', 'c', 'd']);
    const edges = [
      { step_id: 'b', requires_step_id: 'a' },
      { step_id: 'c', requires_step_id: 'a' },
      { step_id: 'd', requires_step_id: 'b' },
      { step_id: 'd', requires_step_id: 'c' },
    ];
    expect(findCycles(edges, ids)).toEqual([]);
  });
});

describe('skillRowsToSql', () => {
  it('escapes quotes and writes booleans and criterion JSON', () => {
    const sql = skillRowsToSql(buildSkillRows([file({ name: "Alpha's ladder", straight_arm: true })], 3));
    expect(sql).toContain(
      "INSERT INTO skills (id, name, kind, straight_arm, description, ref_version) VALUES ('alpha', 'Alpha''s ladder', 'strength', 1, 'A test ladder with enough words.', 3) ON CONFLICT(id) DO UPDATE SET ",
    );
    expect(sql).toContain(
      `INSERT INTO skill_steps (id, skill_id, sort, exercise_id, name, criterion, ref_version) VALUES ('alpha-one', 'alpha', 1, 'ex-reps', 'One', '{"type":"reps","sets":3,"target":8,"max_rir":2}', 3) ON CONFLICT(id) DO UPDATE SET `,
    );
    expect(sql).toContain("DELETE FROM skill_step_prereqs WHERE (step_id, requires_step_id) NOT IN (VALUES ('alpha-two', 'alpha-one'));");
    expect(sql).toContain("INSERT OR IGNORE INTO skill_step_prereqs (step_id, requires_step_id) VALUES ('alpha-two', 'alpha-one');");
    expect(sql.indexOf('DELETE FROM skill_step_prereqs')).toBeLessThan(sql.indexOf('INSERT OR IGNORE INTO skill_step_prereqs'));
  });

  it('writes NULL for steps without an exercise', () => {
    const f = file({
      id: 'flex',
      kind: 'flexibility',
      steps: [{ id: 'flex-one', name: 'One', exercise_id: null, criterion: { type: 'self_assessed', description: 'Done.' } }],
    });
    expect(skillRowsToSql(buildSkillRows([f], 1))).toContain("VALUES ('flex-one', 'flex', 1, NULL, 'One',");
  });
});
