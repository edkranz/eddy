import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import type { Reference } from '../src/types';
import { validateReference } from '../src/validate';

const ref = JSON.parse(readFileSync(new URL('../../ios/Eddy/Resources/reference.json', import.meta.url), 'utf8')) as Reference;

/** The committed catalogue with one exercise replaced, so only that exercise can add errors. */
function withExercise(id: string, patch: Record<string, unknown>): Reference {
  return { ...ref, exercises: ref.exercises.map((e) => (e.id === id ? ({ ...e, ...patch } as typeof e) : e)) };
}

describe('validateReference equipment', () => {
  it('rejects other in a catalogue exercise', () => {
    expect(validateReference(withExercise('pullups', { equipment: ['pull_up_bar', 'other'] })))
      .toEqual(['pullups: equipment "other" is not allowed in the catalogue; use real kit, an alternative set, or []']);
  });

  it('rejects other inside equipment_alternatives', () => {
    expect(validateReference(withExercise('pullups', { equipment_alternatives: [['other']] })))
      .toEqual(['pullups: equipment_alternatives "other" is not allowed in the catalogue; use real kit, an alternative set, or []']);
  });

  it('rejects an unknown item inside equipment_alternatives', () => {
    expect(validateReference(withExercise('pullups', { equipment_alternatives: [['rings'], ['hoverboard']] })))
      .toEqual(['pullups: unknown equipment hoverboard in equipment_alternatives']);
  });

  it('rejects equipment_alternatives that is not an array of string arrays', () => {
    expect(validateReference(withExercise('pullups', { equipment_alternatives: ['rings'] })))
      .toEqual(['pullups: equipment_alternatives must be an array of string arrays']);
  });

  it('accepts bodyweight ([]) as an alternative set', () => {
    expect(validateReference(withExercise('pullups', { equipment_alternatives: [[]] }))).toEqual([]);
  });
});
