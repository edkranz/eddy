import { describe, expect, it } from 'vitest';
import { mapSetType, parseCsv, parseHevyCsv, parseHevyDate } from '../src/import/hevy/parse';
import kgCsv from './fixtures/hevy-kg.csv?raw';
import lbsCsv from './fixtures/hevy-lbs.csv?raw';

const TZ = 'Australia/Sydney';

describe('parseCsv', () => {
  it('handles quotes, escaped quotes, embedded commas and newlines, CRLF and a BOM', () => {
    const text = '﻿"a","b"\r\n"x, y","say ""hi"""\r\n"multi\nline",\r\n\r\n';
    expect(parseCsv(text)).toEqual([
      ['a', 'b'],
      ['x, y', 'say "hi"'],
      ['multi\nline', ''],
    ]);
  });
  it('rejects an unterminated quote', () => {
    expect(() => parseCsv('"a,b\n')).toThrow(/unterminated/);
  });
});

describe('parseHevyDate', () => {
  it('reads Hevy local times in the user zone, across daylight saving', () => {
    expect(parseHevyDate('10 Mar 2025, 07:02', TZ)).toBe('2025-03-09T20:02:00.000Z'); // AEDT, UTC+11
    expect(parseHevyDate('15 Jul 2025, 09:52', TZ)).toBe('2025-07-14T23:52:00.000Z'); // AEST, UTC+10
    expect(parseHevyDate('2025-07-15 09:52', TZ)).toBe('2025-07-14T23:52:00.000Z');
    expect(parseHevyDate('2025-07-15T09:52:00Z', TZ)).toBe('2025-07-15T09:52:00.000Z');
    expect(parseHevyDate('yesterday', TZ)).toBeNull();
    expect(parseHevyDate('', TZ)).toBeNull();
  });
});

describe('mapSetType', () => {
  it.each([
    ['warmup', 'warmup'], ['normal', 'normal'], ['dropset', 'drop'], ['failure', 'failure'], ['3', 'drop'], ['cooldown', 'normal'],
  ])('%s -> %s', (raw, expected) => expect(mapSetType(raw)).toBe(expected));
});

describe('parseHevyCsv (kg export)', () => {
  const workouts = parseHevyCsv(kgCsv, TZ);

  it('groups rows into workouts and exercises', () => {
    expect(workouts.map((w) => w.title)).toEqual(['Push Day', 'Pull Day', 'Leg Day', 'Morning Run']);
    expect(workouts[0]!.exercises.map((e) => [e.hevy_name, e.sets.length])).toEqual([
      ['Bench Press (Barbell)', 4],
      ['Incline Bench Press (Dumbbell)', 2],
      ['Lateral Raise (Dumbbell)', 2],
      ['Triceps Dip (Weighted)', 1],
      ['Plank', 1],
    ]);
    expect(workouts.reduce((n, w) => n + w.exercises.reduce((m, e) => m + e.sets.length, 0), 0)).toBe(29);
  });

  it('keeps times, notes, descriptions and supersets', () => {
    const push = workouts[0]!;
    expect(push.start_time).toBe('2025-03-09T20:02:00.000Z');
    expect(push.end_time).toBe('2025-03-09T21:10:00.000Z');
    expect(push.description).toBe('Felt strong, slept 8h');
    expect(push.exercises[0]!.notes).toBe('Paused first rep, elbows "tucked"');
    expect(push.exercises[1]!.superset_id).toBe('0');
    expect(push.exercises[2]!.superset_id).toBe('0');
    expect(push.exercises[0]!.superset_id).toBeNull();
    expect(workouts[2]!.description).toBe('Knee felt ok.\nNext time +2.5kg');
  });

  it('parses set values', () => {
    const bench = workouts[0]!.exercises[0]!.sets;
    expect(bench.map((s) => s.type)).toEqual(['warmup', 'normal', 'normal', 'failure']);
    expect(bench[2]).toEqual({ index: 2, type: 'normal', weight_kg: 100, reps: 6, distance_m: null, duration_s: null, rpe: 8.5 });
    expect(bench[0]!.rpe).toBeNull();
    expect(workouts[0]!.exercises[2]!.sets[1]!.type).toBe('drop');
    expect(workouts[0]!.exercises[4]!.sets[0]).toMatchObject({ weight_kg: null, reps: null, duration_s: 60 });
    expect(workouts[3]!.exercises[0]!.sets[0]).toMatchObject({ distance_m: 5200, duration_s: 1860 });
  });
});

describe('parseHevyCsv (repeated exercise)', () => {
  it('starts a new exercise block when the same exercise comes back later in the workout', () => {
    const head = kgCsv.split('\n')[0]!;
    const row = (name: string, i: number) => `"W","1 Jun 2025, 07:00","1 Jun 2025, 08:00","","${name}",,"",${i},"normal",20,10,,,8`;
    const text = [head, row('Face Pull', 0), row('Face Pull', 1), row('Plank', 0), row('Face Pull', 0)].join('\n');
    const [w] = parseHevyCsv(text, TZ);
    expect(w!.exercises.map((e) => [e.hevy_name, e.sets.length])).toEqual([
      ['Face Pull', 2],
      ['Plank', 1],
      ['Face Pull', 1],
    ]);
  });
});

describe('parseHevyCsv (lbs export)', () => {
  it('converts pounds and miles to metric', () => {
    const [w] = parseHevyCsv(lbsCsv, TZ);
    expect(w!.start_time).toBe('2025-04-02T06:29:00.000Z');
    expect(w!.exercises[0]!.sets[0]).toMatchObject({ weight_kg: 102.06, reps: 5, duration_s: null, rpe: 8 });
    expect(w!.exercises[1]!.sets[0]).toMatchObject({ distance_m: 4989, duration_s: 1800 });
  });
});

describe('parseHevyCsv errors', () => {
  it('reports missing columns', () => {
    expect(() => parseHevyCsv('"title","reps"\n"A",5\n', TZ)).toThrowError(expect.objectContaining({ status: 400, details: { missing_columns: ['start_time', 'end_time', 'exercise_title', 'set_index', 'set_type'] } }));
  });
  it('reports the line of a bad value', () => {
    const bad = kgCsv.replace('"warmup",60,10', '"warmup",sixty,10');
    expect(() => parseHevyCsv(bad, TZ)).toThrow(/Row 2: weight_kg "sixty"/);
  });
  it('treats an empty file as a bad request', () => {
    expect(() => parseHevyCsv('', TZ)).toThrow(/empty/);
  });
});
