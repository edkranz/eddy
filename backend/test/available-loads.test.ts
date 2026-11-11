import { env } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { nextTarget } from '../src/engine/progression';
import { exerciseSessions } from '../src/engine/sessions';
import type { EngineInput } from '../src/engine/types';
import { loadUnavailableRule, type PlanExercise, type PlanRuleContext } from '../src/engine/validate-plan';
import {
  AvailableLoads, loadsForExercise, nearestLoads, parseAvailableLoads, roundUpToLoads, stackLoads,
} from '../src/shared/available-loads';
import type { TemplateDoc } from '../src/shared/template-doc';
import { type FixtureExercise, type FixtureSet, buildInput } from './engine/fixture-input';
import { createTestUser } from './helpers';
import { callError, callJson, connectDirect } from './mcp-harness';

const PULLDOWN = [11, 18, 25, 32, 39, 45, 52, 59];
const loads: AvailableLoads = {
  stacks: [{ name: 'Pulldown stack', exercise_ids: ['lat-pulldown'], kg: PULLDOWN }],
  dumbbells_kg: [15, 16, 17.5, 20],
};

describe('available loads helpers', () => {
  it('expands a regular stack and sorts a listed one', () => {
    expect(stackLoads({ name: 'Cable', exercise_ids: [], step_kg: 5, min_kg: 5, max_kg: 25 })).toEqual([5, 10, 15, 20, 25]);
    expect(stackLoads({ name: 'x', exercise_ids: [], kg: [18, 11, 18] })).toEqual([11, 18]);
  });

  it('maps an exercise to its stack, or to dumbbell pairs', () => {
    expect(loadsForExercise(loads, 'lat-pulldown', ['cable'])).toEqual(PULLDOWN);
    expect(loadsForExercise(loads, 'db-curl', ['dumbbell'])).toEqual([30, 32, 35, 40]);
    expect(loadsForExercise(loads, 'row', ['cable'])).toBeNull();
    expect(loadsForExercise(undefined, 'lat-pulldown', [])).toBeNull();
  });

  it('finds the nearest loads and the next one up', () => {
    expect(nearestLoads(PULLDOWN, 50)).toEqual({ exact: false, below: 45, above: 52 });
    expect(nearestLoads(PULLDOWN, 45)).toMatchObject({ exact: true });
    expect(nearestLoads(PULLDOWN, 70)).toEqual({ exact: false, below: 59, above: null });
    expect(roundUpToLoads(PULLDOWN, 45, 46.1)).toBe(52);
    expect(roundUpToLoads(PULLDOWN, 59, 62)).toBeNull();
  });

  it('validates stack shapes and tolerates malformed stored JSON', () => {
    expect(AvailableLoads.safeParse({ stacks: [{ name: 'x' }] }).success).toBe(false);
    expect(AvailableLoads.safeParse({ stacks: [{ name: 'x', kg: [5], step_kg: 5, min_kg: 5, max_kg: 10 }] }).success).toBe(false);
    expect(AvailableLoads.safeParse({ stacks: [{ name: 'x', step_kg: 5, min_kg: 20, max_kg: 10 }] }).success).toBe(false);
    expect(parseAvailableLoads('not json')).toEqual({ stacks: [], dumbbells_kg: [] });
    expect(parseAvailableLoads(JSON.stringify(loads))).toEqual(loads);
  });
});

describe('next_target on available loads', () => {
  const pulldown: FixtureExercise = {
    id: 'lat-pulldown', equipment: ['cable'], muscles: [{ muscleId: 'lats', role: 'primary' }],
  };
  const run = (weightKg: number, available: number[] | null) => {
    const sets: FixtureSet[] = [0, 1, 2].map((i) => ({
      id: `s${i}`, workoutId: 'w1', workoutStartedAt: '2026-09-29T07:00:00.000Z', exerciseId: pulldown.id, sort: i,
      weightKg, reps: 12, rir: 2,
    }));
    const input = buildInput({ now: '2026-10-01T00:00:00.000Z', exercises: [pulldown], sets });
    const sessions = exerciseSessions(input.sets, pulldown.id, input.now);
    return nextTarget(input.exercises.get(pulldown.id)!, sessions, undefined, input.plateInventory, undefined, available);
  };

  it('steps up to the next load that exists (45 → 52, not the 2.5 kg grid)', () => {
    expect(run(45, PULLDOWN)).toMatchObject({ action: 'increase_load', weight_kg: 52 });
  });

  it('keeps the grid when the profile says nothing', () => {
    expect(run(45, null)).toMatchObject({ action: 'increase_load', weight_kg: 47.5 });
  });

  it('repeats at the top of the stack', () => {
    expect(run(59, PULLDOWN)).toMatchObject({ action: 'repeat', weight_kg: 59 });
  });
});

describe('load_unavailable plan rule', () => {
  const exercises = new Map<string, PlanExercise>([
    ['lat-pulldown', { id: 'lat-pulldown', name: 'Wide-grip Lat Pulldown', equipment: ['cable'], muscles: [], straightArm: false }],
    ['db-curl', { id: 'db-curl', name: 'Dumbbell Curl', equipment: ['dumbbell'], muscles: [], straightArm: false }],
  ]);
  const doc = (pull: number, curl: number): TemplateDoc => ({
    v: 1,
    blocks: [{ kind: 'main', items: [
      { exercise_id: 'lat-pulldown', sets: [{ type: 'warmup', weight_kg: 20 }, { type: 'normal', weight_kg: pull }, { type: 'normal', weight_kg: pull }] },
      { exercise_id: 'db-curl', sets: [{ type: 'normal', weight_kg: curl }] },
    ] }],
  });
  const ctx = (d: TemplateDoc, available: AvailableLoads | undefined): PlanRuleContext => ({
    engine: {} as EngineInput, exercises,
    profile: { id: 'g', name: 'Gym', equipment: ['cable', 'dumbbell'], available_loads: available },
    plan: { id: 'p', doc: d, at: 0 }, earlierPlans: [], timezone: 'UTC',
    eventsBefore: [], eventsWithPlan: [], trainedMuscles: new Set(), muscleParams: new Map(),
  });

  it('warns once per exercise with the nearest loads, ignoring warm-ups', () => {
    const w = loadUnavailableRule(ctx(doc(50, 36), loads));
    expect(w).toHaveLength(2);
    expect(w[0]).toMatchObject({ code: 'load_unavailable', exercise_id: 'lat-pulldown' });
    expect(w[0]!.message).toContain('50 kg (nearest: 45 kg below and 52 kg above)');
    expect(w[1]).toMatchObject({ exercise_id: 'db-curl' });
    expect(w[1]!.message).toContain('36 kg (nearest: 35 kg below and 40 kg above)');
  });

  it('is quiet for loads that exist, exercises the profile does not cover, and profiles without loads', () => {
    expect(loadUnavailableRule(ctx(doc(45, 32), loads))).toEqual([]);
    expect(loadUnavailableRule(ctx(doc(50, 36), { stacks: [], dumbbells_kg: [] }))).toEqual([]);
    expect(loadUnavailableRule(ctx(doc(50, 36), undefined))).toEqual([]);
  });
});

describe('equipment profile tools with available_loads', () => {
  it('stores, returns and keeps the loads, and plans warn on an impossible weight', async () => {
    const u = await createTestUser(env);
    const client = await connectDirect(u.userId);
    type Profile = { id: string; available_loads: AvailableLoads };

    const created = await callJson<{ equipment_profile: Profile }>(client, 'create_equipment_profile', {
      name: 'Gym', equipment: ['cable', 'dumbbell'], available_loads: loads,
    });
    expect(created.equipment_profile.available_loads).toEqual(loads);

    // A rename leaves the loads alone.
    await callJson(client, 'update_equipment_profile', { profile: 'Gym', name: 'Big gym' });
    let list = await callJson<{ equipment_profiles: Profile[] }>(client, 'list_equipment_profiles');
    expect(list.equipment_profiles[0]!.available_loads).toEqual(loads);

    // Replacing them works, and a bad shape is refused.
    await callJson(client, 'update_equipment_profile', { profile: 'Big gym', available_loads: { dumbbells_kg: [10] } });
    list = await callJson<{ equipment_profiles: Profile[] }>(client, 'list_equipment_profiles');
    expect(list.equipment_profiles[0]!.available_loads).toEqual({ stacks: [], dumbbells_kg: [10] });
    expect(await callError(client, 'update_equipment_profile', { profile: 'Big gym', available_loads: { stacks: [{ name: 'x' }] } }))
      .toMatch(/Input validation error/);

    // A profile created without loads has none.
    const plain = await callJson<{ equipment_profile: Profile }>(client, 'create_equipment_profile', { name: 'Home', equipment: [] });
    expect(plain.equipment_profile.available_loads).toEqual({ stacks: [], dumbbells_kg: [] });
  });
});
