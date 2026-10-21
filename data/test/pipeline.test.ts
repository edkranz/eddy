import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { REF_TIMESTAMP, sqlLiteral, toJson, toSql } from '../src/emit';
import { applyOverrides } from '../src/overrides';
import { buildReference, type BuildInputs } from '../src/pipeline';
import type { ExerciseDef, FedbExercise, FedbMuscleMap, MuscleDef, Reference } from '../src/types';
import type { SkillFile } from '../src/skills';
import { validateReference } from '../src/validate';
import { assignRefVersions } from '../src/versioning';

const read = <T>(p: string): T => JSON.parse(readFileSync(new URL(p, import.meta.url), 'utf8')) as T;
const muscles = read<MuscleDef[]>('../curated/muscles.json');
const muscleMap = read<FedbMuscleMap>('../curated/fedb-muscle-map.json');

const FEDB: FedbExercise[] = [
  {
    id: 'Pullups', name: 'Pullups', force: 'pull', level: 'beginner', mechanic: 'compound', equipment: 'body only',
    primaryMuscles: ['lats'], secondaryMuscles: ['biceps', 'middle back'], instructions: ['Pull.'], category: 'strength',
    images: ['Pullups/0.jpg'],
  },
  {
    id: 'Barbell_Squat', name: 'Barbell Squat', force: 'push', level: 'beginner', mechanic: 'compound', equipment: 'barbell',
    primaryMuscles: ['quadriceps'], secondaryMuscles: ['glutes'], instructions: ["Squat, don't bounce."], category: 'strength',
    images: [],
  },
];

function inputs(over: Partial<BuildInputs> = {}): BuildInputs {
  return {
    fedb: FEDB,
    muscles,
    muscleMap,
    overrides: [{ id: 'pullups', equipment: ['pull_up_bar'], aliases: ['Pull Up'] }],
    extras: [],
    previous: null,
    ...over,
  };
}

describe('applyOverrides', () => {
  const base = buildReference(inputs({ overrides: [] })).exercises as unknown as ExerciseDef[];
  it('replaces fields and appends aliases', () => {
    const out = applyOverrides(base, [{ id: 'pullups', bw_factor: 0.9, aliases: ['Pull Up', 'Pull Up'] }]);
    const pu = out.find((e) => e.id === 'pullups')!;
    expect(pu.bw_factor).toBe(0.9);
    expect(pu.aliases).toEqual(['Pull Up']);
  });
  it('rejects unknown ids', () => {
    expect(() => applyOverrides(base, [{ id: 'nope' }])).toThrow(/unknown exercise "nope"/);
  });
});

describe('buildReference', () => {
  it('builds version 1 with every row at ref_version 1', () => {
    const ref = buildReference(inputs());
    expect(ref.version).toBe(1);
    expect(ref.muscles).toHaveLength(22);
    expect(ref.exercises.map((e) => e.id)).toEqual(['barbell-squat', 'pullups']);
    expect(ref.exercises.every((e) => e.ref_version === 1 && e.user_id === null && e.created_at === REF_TIMESTAMP)).toBe(true);
    expect(ref.exercises[1]).toMatchObject({ equipment: ['pull_up_bar'], aliases: ['Pull Up'], bw_factor: 1 });
    expect(ref).toMatchObject({ skills: [], skill_steps: [], skill_step_prereqs: [], foods: [] });
  });

  it('keeps the version when nothing changed, and bumps only changed rows', () => {
    const v1 = buildReference(inputs());
    expect(buildReference(inputs({ previous: v1 })).version).toBe(1);
    const v2 = buildReference(inputs({ previous: v1, overrides: [{ id: 'pullups', equipment: ['pull_up_bar'], aliases: ['Pull Up', 'Pullup'] }] }));
    expect(v2.version).toBe(2);
    expect(v2.exercises.find((e) => e.id === 'pullups')!.ref_version).toBe(2);
    expect(v2.exercises.find((e) => e.id === 'barbell-squat')!.ref_version).toBe(1);
    expect(v2.muscles.every((m) => m.ref_version === 1)).toBe(true);
  });

  it('appends ExerciseDB GIFs before versioning, so a new GIF bumps only that row', () => {
    const v1 = buildReference(inputs());
    const gif = 'https://static.exercisedb.dev/media/p1.gif';
    const v2 = buildReference(inputs({
      previous: v1,
      exerciseDbMatches: { pullups: { exercisedb_id: 'p1', name: 'pull-up', gif_url: gif, score: 1 } },
    }));
    expect(v2.version).toBe(2);
    const pullups = v2.exercises.find((e) => e.id === 'pullups')!;
    expect(pullups.ref_version).toBe(2);
    expect(pullups.media).toContainEqual({ kind: 'gif', source: 'edb_gif', url: gif, credit: 'ExerciseDB', license: 'non-commercial' });
    expect(v2.exercises.find((e) => e.id === 'barbell-squat')!.ref_version).toBe(1);
  });

  it('appends YouTube clips before versioning and validates them', () => {
    const v1 = buildReference(inputs());
    const v2 = buildReference(inputs({
      previous: v1,
      youtubeClips: [{ exercise_id: 'barbell-squat', video_id: 'dQw4w9WgXcQ', end_s: 30, title: 'Squat', channel: 'Coach' }],
    }));
    expect(v2.version).toBe(2);
    const squat = v2.exercises.find((e) => e.id === 'barbell-squat')!;
    expect(squat.ref_version).toBe(2);
    expect(squat.media).toEqual([{
      kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ', end_s: 30,
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', title: 'Squat', credit: 'Coach',
    }]);
    expect(() => buildReference(inputs({
      youtubeClips: [{ exercise_id: 'barbell-squat', video_id: 'nope', title: 'Squat', channel: 'Coach' }],
    }))).toThrow(/barbell-squat: media\[0\] video_id "nope" is not an 11-character YouTube id/);
  });

  it('bumps when an exercise disappears', () => {
    const v1 = buildReference(inputs());
    expect(buildReference(inputs({ previous: v1, fedb: FEDB.slice(0, 1) })).version).toBe(2);
  });

  it('fails with a readable list of problems', () => {
    const bad = [{ ...FEDB[0]!, id: 'Mystery', name: 'Mystery', primaryMuscles: ['wings'] }];
    expect(() => buildReference(inputs({ fedb: bad, overrides: [] }))).toThrow(/fedb muscle "wings" is not mapped/);
  });
});

describe('validateReference', () => {
  it('flags missing primaries, unknown equipment, alias clashes and bw_factor on loaded lifts', () => {
    const ref = buildReference(inputs());
    const broken: Reference = {
      ...ref,
      exercises: ref.exercises.map((e) =>
        e.id === 'barbell-squat'
          ? { ...e, muscles: [{ muscle_id: 'quads', role: 'secondary' }], equipment: ['hoverboard'], aliases: ['pull up'], bw_factor: 0.5 }
          : e,
      ),
    };
    expect(validateReference(broken)).toEqual([
      'barbell-squat: unknown equipment hoverboard',
      'barbell-squat: no primary muscle',
      'barbell-squat: bw_factor on a loaded exercise',
      'pullups: name/alias "Pull Up" already used by barbell-squat',
    ]);
  });

  it('checks every media item (kind, source, URL, credit)', () => {
    const ref = buildReference(inputs());
    expect(ref.exercises.find((e) => e.id === 'pullups')!.media).toEqual([{
      kind: 'image', source: 'fedb_img', url: 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/Pullups/0.jpg',
      credit: 'free-exercise-db', license: 'Unlicense',
    }]);
    const broken: Reference = {
      ...ref,
      exercises: ref.exercises.map((e) =>
        e.id === 'barbell-squat' ? { ...e, media: [{ kind: 'gif', url: 'https://example.com/a.gif' } as never] } : e,
      ),
    };
    expect(validateReference(broken)).toEqual(['barbell-squat: media[0] has unknown kind/source gif/undefined']);
  });
});

describe('assignRefVersions', () => {
  it('starts at 1 with no previous build', () => {
    expect(assignRefVersions(null, muscles, []).version).toBe(1);
  });
  it('bumps only rows whose equipment alternatives changed; a previous row without the column counts as []', () => {
    const ref = buildReference(inputs());
    const defs = ref.exercises as unknown as ExerciseDef[];
    const legacy: Reference = {
      ...ref,
      exercises: ref.exercises.map(({ equipment_alternatives: _drop, ...rest }) => rest as unknown as (typeof ref.exercises)[number]),
    };
    expect(assignRefVersions(legacy, muscles, defs).version).toBe(ref.version);
    const changed = defs.map((d) => (d.id === 'pullups' ? { ...d, equipment_alternatives: [['rings']] } : d));
    const next = assignRefVersions(ref, muscles, changed);
    expect(next.version).toBe(ref.version + 1);
    expect(next.exerciseVersions.get('pullups')).toBe(ref.version + 1);
    expect(next.exerciseVersions.get('barbell-squat')).toBe(ref.version);
  });
});

describe('emit', () => {
  it('escapes SQL literals', () => {
    expect(sqlLiteral("it's")).toBe("'it''s'");
    expect(sqlLiteral(null)).toBe('NULL');
    expect(sqlLiteral(true)).toBe('1');
    expect(sqlLiteral(['a'])).toBe(`'["a"]'`);
    expect(() => sqlLiteral('a\nb')).toThrow(/newline/);
  });
  it('writes one statement per line, ending with the version', () => {
    const ref = buildReference(inputs());
    const lines = toSql(ref).trimEnd().split('\n');
    expect(lines).toHaveLength(22 + 2 + 1);
    expect(lines.every((l) => l.startsWith('INSERT INTO ') && l.endsWith(';'))).toBe(true);
    expect(lines.at(-1)).toBe(
      "INSERT INTO reference_meta (key, value) VALUES ('version', '1') ON CONFLICT(key) DO UPDATE SET (value) = (excluded.value) WHERE (reference_meta.value) IS NOT (excluded.value);",
    );
    expect(lines.find((l) => l.includes("'barbell-squat'"))).toContain(`'["Squat, don''t bounce."]'`);
  });
  it('writes JSON that parses back to the reference', () => {
    const ref = buildReference(inputs());
    expect(JSON.parse(toJson(ref))).toEqual(ref);
  });
});

describe('buildReference with skills', () => {
  const ladder = (criterion: unknown = { type: 'reps', sets: 3, target: 5, max_rir: 2 }): SkillFile => ({
    id: 'pull',
    name: 'Pull ladder',
    kind: 'strength',
    straight_arm: false,
    description: 'A two-step test ladder for the pipeline.',
    steps: [
      { id: 'pull-one', name: 'One', exercise_id: 'pullups', criterion: { type: 'reps', sets: 3, target: 3, max_rir: 2 } },
      { id: 'pull-two', name: 'Two', exercise_id: 'pullups', criterion },
    ],
  });

  it('adds skill rows at the build version', () => {
    const ref = buildReference(inputs({ skills: [ladder()] }));
    expect(ref.skills).toEqual([
      { id: 'pull', name: 'Pull ladder', kind: 'strength', straight_arm: false, description: 'A two-step test ladder for the pipeline.', ref_version: 1 },
    ]);
    expect(ref.skill_steps.map((s) => [s.id, s.sort, s.ref_version])).toEqual([['pull-one', 1, 1], ['pull-two', 2, 1]]);
    expect(ref.skill_step_prereqs).toEqual([{ step_id: 'pull-two', requires_step_id: 'pull-one' }]);
  });

  it('keeps skill ref_versions when nothing changed and bumps only the changed step', () => {
    const v1 = buildReference(inputs({ skills: [ladder()] }));
    expect(buildReference(inputs({ previous: v1, skills: [ladder()] })).version).toBe(1);
    const v2 = buildReference(inputs({ previous: v1, skills: [ladder({ type: 'reps', sets: 3, target: 8, max_rir: 2 })] }));
    expect(v2.version).toBe(2);
    expect(v2.skill_steps.map((s) => [s.id, s.ref_version])).toEqual([['pull-one', 1], ['pull-two', 2]]);
    expect(v2.skills[0]!.ref_version).toBe(1);
    expect(v2.exercises.every((e) => e.ref_version === 1)).toBe(true);
  });

  it('bumps a step whose prerequisites changed', () => {
    const v1 = buildReference(inputs({ skills: [ladder()] }));
    const f = ladder();
    f.steps[1] = { ...f.steps[1]!, requires: [] };
    const v2 = buildReference(inputs({ previous: v1, skills: [f] }));
    expect(v2.version).toBe(2);
    expect(v2.skill_steps.find((s) => s.id === 'pull-two')!.ref_version).toBe(2);
    expect(v2.skill_step_prereqs).toEqual([]);
  });

  it('fails when a step names an unknown exercise', () => {
    const f = ladder();
    f.steps[0] = { ...f.steps[0]!, exercise_id: 'nope' };
    expect(() => buildReference(inputs({ skills: [f] }))).toThrow(/skill data invalid[\s\S]*exercise 'nope' not found/);
  });

  it('writes skill rows to SQL, one statement per line, before the version', () => {
    const lines = toSql(buildReference(inputs({ skills: [ladder()] }))).trimEnd().split('\n');
    expect(lines).toContain("DELETE FROM skill_step_prereqs WHERE (step_id, requires_step_id) NOT IN (VALUES ('pull-two', 'pull-one'));");
    expect(lines).toContain("INSERT OR IGNORE INTO skill_step_prereqs (step_id, requires_step_id) VALUES ('pull-two', 'pull-one');");
    expect(lines.filter((l) => l.startsWith('INSERT INTO skill_steps '))).toHaveLength(2);
    expect(lines.every((l) => l.endsWith(';') && !l.startsWith('--'))).toBe(true);
    expect(lines.at(-1)).toMatch(/^INSERT INTO reference_meta \(key, value\) VALUES \('version', '1'\) ON CONFLICT/);
  });

  it('writes skill JSON that parses back to the reference', () => {
    const ref = buildReference(inputs({ skills: [ladder()] }));
    expect(JSON.parse(toJson(ref))).toEqual(ref);
  });
});
