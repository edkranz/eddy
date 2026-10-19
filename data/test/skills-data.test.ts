import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { beforeAll, describe, expect, it } from 'vitest';
import { buildSkillsArtifacts, type ExerciseRef, type SkillRows } from '../src/skills';

/**
 * free-exercise-db exercises used as skill steps (slugged ids), with their tracking types as the M1 build infers them
 * (ring-dips and weighted-pull-ups are weight_reps there). Task 8 checks them against data/sources.
 */
const FEDB_STEP_EXERCISES: ExerciseRef[] = [
  { id: 'pullups', tracking_type: 'bodyweight_reps' },
  { id: 'pushups', tracking_type: 'bodyweight_reps' },
  { id: 'incline-push-up', tracking_type: 'bodyweight_reps' },
  { id: 'bodyweight-squat', tracking_type: 'bodyweight_reps' },
  { id: 'romanian-deadlift', tracking_type: 'weight_reps' },
  { id: 'handstand-push-ups', tracking_type: 'bodyweight_reps' },
  { id: 'ring-dips', tracking_type: 'weight_reps' },
  { id: 'weighted-pull-ups', tracking_type: 'weight_reps' },
  { id: 'dips-triceps-version', tracking_type: 'bodyweight_reps' },
  { id: 'band-assisted-pull-up', tracking_type: 'bodyweight_reps' },
  { id: 'side-bridge', tracking_type: 'hold_per_side' },
  // Alternate exercises (spec §13 K2): variants whose sets also count for a step.
  { id: 'dips-chest-version', tracking_type: 'bodyweight_reps' },
  { id: 'split-squats', tracking_type: 'bodyweight_reps' },
  { id: 'split-squat-with-dumbbells', tracking_type: 'weight_reps' },
  { id: 'kettlebell-pistol-squat', tracking_type: 'weight_reps' },
  { id: 'incline-push-up-medium', tracking_type: 'bodyweight_reps' },
  { id: 'incline-push-up-close-grip', tracking_type: 'bodyweight_reps' },
  { id: 'incline-push-up-wide', tracking_type: 'bodyweight_reps' },
  { id: 'decline-push-up', tracking_type: 'bodyweight_reps' },
];

const extra = JSON.parse(readFileSync(new URL('../curated/exercises-extra.json', import.meta.url), 'utf8')) as ExerciseRef[];
let rows: SkillRows;

beforeAll(async () => {
  const artifacts = await buildSkillsArtifacts({
    skillsDir: fileURLToPath(new URL('../skills', import.meta.url)),
    exercises: [...extra, ...FEDB_STEP_EXERCISES],
    version: 1,
  });
  rows = artifacts.json;
});

const ladder = (skillId: string) =>
  rows.skill_steps.filter((s) => s.skill_id === skillId).sort((a, b) => a.sort - b.sort).map((s) => s.id);
const requiresOf = (stepId: string) =>
  rows.skill_step_prereqs.filter((p) => p.step_id === stepId).map((p) => p.requires_step_id).sort();
const criterionOf = (stepId: string) => rows.skill_steps.find((s) => s.id === stepId)?.criterion;

describe('seed skills: pulling, pushing, dips and inversions', () => {
  it('orders the pull-up ladder', () => {
    expect(ladder('pull-up')).toEqual([
      'pull-up-scapular-pull', 'pull-up-arch-hang', 'pull-up-negative', 'pull-up-pull-up', 'pull-up-l-pull-up',
      'pull-up-archer', 'pull-up-weighted', 'pull-up-assisted-oap', 'pull-up-oap-negative', 'pull-up-oap',
      'pull-up-band-assisted',
    ]);
  });

  it('gates the weighted pull-up at +40% body weight and keeps band-assisted as an alternative', () => {
    expect(criterionOf('pull-up-weighted')).toEqual({ type: 'reps', sets: 3, target: 5, max_rir: 2, added_load_bw_pct: 40 });
    expect(requiresOf('pull-up-band-assisted')).toEqual(['pull-up-arch-hang']);
    expect(criterionOf('pull-up-negative')).toEqual({ type: 'negatives', sets: 3, target: 5, eccentric_s: 5 });
  });

  it('needs 3 × 10 per side on archer and uneven push-ups, and branches pseudo planche push-ups', () => {
    expect(criterionOf('push-up-archer')).toEqual({ type: 'reps', sets: 3, target: 10, max_rir: 2, per_side: true });
    expect(criterionOf('push-up-uneven')).toEqual({ type: 'reps', sets: 3, target: 10, max_rir: 2, per_side: true });
    expect(requiresOf('push-up-pseudo-planche')).toEqual(['push-up-push-up']);
    expect(requiresOf('push-up-elevated-oapu')).toEqual(['push-up-uneven']);
  });

  it('links muscle-up prerequisites across skills', () => {
    expect(requiresOf('muscle-up-bar-chest-to-bar')).toEqual(['dips-bar-dip', 'pull-up-pull-up']);
    expect(criterionOf('muscle-up-bar-chest-to-bar')).toEqual({ type: 'reps', sets: 3, target: 5, max_rir: 2 });
    expect(requiresOf('muscle-up-rings-false-grip-pull-up')).toEqual([
      'dips-ring-dip', 'dips-rto-support', 'muscle-up-rings-false-grip-hang',
    ]);
  });

  it('gates inverted pressing on the handstand ladder', () => {
    expect(criterionOf('handstand-chest-to-wall')).toEqual({ type: 'hold', sets: 1, target: 60 });
    expect(requiresOf('hspu-headstand')).toEqual(['handstand-chest-to-wall', 'hspu-elevated-pike']);
    expect(requiresOf('hspu-freestanding')).toEqual(['handstand-freestanding-30', 'hspu-deficit']);
    expect(requiresOf('handstand-one-arm')).toEqual(['handstand-freestanding-60']);
  });

  it('branches the rings dips from the support hold', () => {
    expect(ladder('dips')).toEqual([
      'dips-support-hold', 'dips-negative', 'dips-bar-dip', 'dips-l-dip', 'dips-weighted', 'dips-ring-support',
      'dips-rto-support', 'dips-ring-negative', 'dips-ring-dip', 'dips-rto-dip', 'dips-weighted-ring-dip',
    ]);
    expect(requiresOf('dips-ring-support')).toEqual(['dips-support-hold']);
  });
});

describe('seed skills: levers, planche, core and legs', () => {
  it('orders the planche ladder behind bar dips', () => {
    expect(ladder('planche')).toEqual([
      'planche-lean', 'planche-frog-stand', 'planche-straight-arm-frog', 'planche-tuck', 'planche-advanced-tuck',
      'planche-straddle', 'planche-half-lay', 'planche-full',
    ]);
    expect(requiresOf('planche-lean')).toEqual(['dips-bar-dip']);
    expect(criterionOf('planche-frog-stand')).toEqual({ type: 'hold', sets: 3, target: 30 });
    expect(criterionOf('planche-tuck')).toEqual({ type: 'hold', sets: 3, target: 15 });
  });

  it('puts the front lever behind pull-ups', () => {
    expect(requiresOf('front-lever-tuck')).toEqual(['pull-up-pull-up']);
    expect(ladder('front-lever')).toHaveLength(6);
  });

  it('flags exactly the straight-arm skills', () => {
    expect(rows.skills.filter((s) => s.straight_arm).map((s) => s.id).sort()).toEqual([
      'back-lever', 'front-lever', 'human-flag', 'planche',
    ]);
  });

  it('holds a 60 s L-sit before V-sit work', () => {
    expect(criterionOf('l-sit-l-sit')).toEqual({ type: 'hold', sets: 1, target: 60 });
    expect(ladder('l-sit')).toHaveLength(13);
    expect(ladder('l-sit').at(-1)).toBe('l-sit-manna');
  });

  it('branches pistol and shrimp squats from the Bulgarian split squat', () => {
    expect(requiresOf('pistol-shrimp-box-pistol')).toEqual(['pistol-shrimp-bulgarian']);
    expect(requiresOf('pistol-shrimp-beginner-shrimp')).toEqual(['pistol-shrimp-bulgarian']);
    expect(requiresOf('pistol-shrimp-intermediate-shrimp')).toEqual(['pistol-shrimp-beginner-shrimp']);
    // free-exercise-db's split-squats is a jumping split tracked as a hold; the step uses a curated split squat.
    expect(rows.skill_steps.find((s) => s.id === 'pistol-shrimp-split-squat')?.exercise_id).toBe('bodyweight-split-squat');
  });

  it('uses the research thresholds for dragon flag, nordic and human flag', () => {
    expect(criterionOf('dragon-flag-tuck')).toEqual({ type: 'hold', sets: 3, target: 10 });
    expect(criterionOf('dragon-flag-negative')).toEqual({ type: 'negatives', sets: 3, target: 5, eccentric_s: 5 });
    expect(criterionOf('nordic-curl-isometric')).toEqual({ type: 'hold', sets: 3, target: 20 });
    expect(criterionOf('human-flag-side-plank')).toEqual({ type: 'hold', sets: 1, target: 60, per_side: true });
    expect(requiresOf('human-flag-side-plank')).toEqual(['dips-bar-dip', 'pull-up-pull-up']);
    // Same movement as free-exercise-db's side-bridge (aliased "Side Plank"), so that exercise is reused.
    expect(rows.skill_steps.find((s) => s.id === 'human-flag-side-plank')?.exercise_id).toBe('side-bridge');
  });
});

describe('seed skills: flexibility', () => {
  const FLEX = [
    'ankle-dorsiflexion', 'bridge', 'deep-squat', 'front-splits-left', 'front-splits-right', 'middle-splits',
    'overhead-shoulder', 'pancake', 'straight-leg-raise', 'toe-touch',
  ];

  it('seeds the ten flexibility skills with measurement or self-assessed steps only', () => {
    expect(rows.skills.filter((s) => s.kind === 'flexibility').map((s) => s.id).sort()).toEqual(FLEX);
    for (const st of rows.skill_steps.filter((s) => FLEX.includes(s.skill_id))) {
      expect(['measurement', 'self_assessed'], st.id).toContain(st.criterion.type);
    }
  });

  it('measures the toe touch as fingertip-to-floor, shrinking to zero, then self-assessed milestones', () => {
    expect(ladder('toe-touch')).toEqual([
      'toe-touch-20cm', 'toe-touch-10cm', 'toe-touch-toe-touch', 'toe-touch-palms-flat', 'toe-touch-seated-pike',
    ]);
    expect(criterionOf('toe-touch-toe-touch')).toEqual({ type: 'measurement', metric: 'fingertip_to_floor', unit: 'cm', comparator: 'lte', target: 0 });
    expect(criterionOf('toe-touch-palms-flat')?.type).toBe('self_assessed');
  });

  it('uses the research metrics and thresholds', () => {
    expect(criterionOf('front-splits-left-full')).toEqual({ type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 0 });
    expect(criterionOf('front-splits-right-full')).toEqual({ type: 'measurement', metric: 'hip_to_floor', unit: 'cm', comparator: 'lte', target: 0 });
    expect(criterionOf('middle-splits-120deg')).toEqual({ type: 'measurement', metric: 'straddle_angle', unit: 'deg', comparator: 'gte', target: 120 });
    expect(criterionOf('ankle-dorsiflexion-10cm')).toEqual({ type: 'measurement', metric: 'knee_to_wall', unit: 'cm', comparator: 'gte', target: 10 });
    expect(criterionOf('straight-leg-raise-110deg')).toEqual({ type: 'measurement', metric: 'straight_leg_raise', unit: 'deg', comparator: 'gte', target: 110 });
    expect(criterionOf('deep-squat-60s')).toEqual({ type: 'measurement', metric: 'flat_heel_hold', unit: 's', comparator: 'gte', target: 60 });
  });

  it('has 25 skills, 166 steps and 152 prerequisite edges in total', () => {
    expect(rows.skills).toHaveLength(25);
    expect(rows.skill_steps).toHaveLength(166);
    expect(rows.skill_step_prereqs).toHaveLength(152);
  });
});
