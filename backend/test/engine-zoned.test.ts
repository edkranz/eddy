import { describe, expect, it } from 'vitest';
import { addDays, isoWeekday, localDateOf, parseHhmm, wallTimeToEpoch } from '../src/lib/zoned';
import { gtgPromptTimes } from '../src/engine/gtg';
import type { EngineGtgProgram } from '../src/engine/types';

const SYD = 'Australia/Sydney';
const iso = (ms: number | null) => (ms === null ? null : new Date(ms).toISOString());
const program = (o: Partial<EngineGtgProgram> = {}): EngineGtgProgram => ({
  id: 'p1', exerciseId: 'pullups', repsPerSet: 5, windowStart: '09:00', windowEnd: '17:00',
  intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], active: true, ...o,
});

describe('wallTimeToEpoch (Australia/Sydney)', () => {
  it('converts an ordinary AEST time', () => {
    expect(iso(wallTimeToEpoch('2026-10-02', 9 * 60, SYD))).toBe('2026-10-01T23:00:00.000Z');
  });
  it('returns null inside the spring-forward gap and maps 03:00 to AEDT', () => {
    expect(wallTimeToEpoch('2026-10-04', 2 * 60 + 30, SYD)).toBeNull();
    expect(wallTimeToEpoch('2026-10-04', 2 * 60, SYD)).toBeNull();
    expect(iso(wallTimeToEpoch('2026-10-04', 60 + 30, SYD))).toBe('2026-10-03T15:30:00.000Z');
    expect(iso(wallTimeToEpoch('2026-10-04', 3 * 60, SYD))).toBe('2026-10-03T16:00:00.000Z');
  });
  it('returns the first occurrence of a repeated fall-back time', () => {
    expect(iso(wallTimeToEpoch('2027-04-04', 2 * 60, SYD))).toBe('2027-04-03T15:00:00.000Z');
    expect(iso(wallTimeToEpoch('2027-04-04', 3 * 60, SYD))).toBe('2027-04-03T17:00:00.000Z');
  });
});

describe('date helpers', () => {
  it('computes the local date across local midnight', () => {
    expect(localDateOf(Date.parse('2026-10-01T13:59:59.999Z'), SYD)).toBe('2026-10-01');
    expect(localDateOf(Date.parse('2026-10-01T14:00:00.000Z'), SYD)).toBe('2026-10-02');
  });
  it('computes ISO weekdays and adds days across month ends', () => {
    expect(isoWeekday('2026-10-04')).toBe(7);
    expect(isoWeekday('2026-10-05')).toBe(1);
    expect(addDays('2026-10-31', 1)).toBe('2026-11-01');
    expect(addDays('2026-10-01', -1)).toBe('2026-09-30');
  });
  it('parses HH:MM strictly', () => {
    expect(parseHhmm('09:05')).toBe(545);
    expect(parseHhmm('23:59')).toBe(1439);
    expect(parseHhmm('24:00')).toBeNull();
    expect(parseHhmm('9:00')).toBeNull();
  });
});

describe('gtgPromptTimes', () => {
  it('lists inclusive window prompts after `from` and before `to`', () => {
    const from = Date.parse('2026-10-01T23:30:00.000Z'); // 09:30 Fri local
    const to = Date.parse('2026-10-02T03:30:00.000Z');   // 13:30 Fri local
    expect(gtgPromptTimes(program(), from, to, SYD).map(iso)).toEqual([
      '2026-10-02T00:00:00.000Z', '2026-10-02T01:00:00.000Z', '2026-10-02T02:00:00.000Z', '2026-10-02T03:00:00.000Z',
    ]);
  });
  it('skips nonexistent wall times on the spring-forward day', () => {
    const p = program({ windowStart: '01:00', windowEnd: '04:00', intervalMin: 30, weekdays: [7] });
    const from = Date.parse('2026-10-03T13:00:00.000Z');
    const to = Date.parse('2026-10-04T13:00:00.000Z');
    expect(gtgPromptTimes(p, from, to, SYD).map(iso)).toEqual([
      '2026-10-03T15:00:00.000Z', '2026-10-03T15:30:00.000Z',
      '2026-10-03T16:00:00.000Z', '2026-10-03T16:30:00.000Z', '2026-10-03T17:00:00.000Z',
    ]);
  });
  it('fires a repeated fall-back wall time once', () => {
    const p = program({ windowStart: '01:00', windowEnd: '04:00', intervalMin: 60, weekdays: [7] });
    const from = Date.parse('2027-04-03T12:00:00.000Z');
    const to = Date.parse('2027-04-04T12:00:00.000Z');
    expect(gtgPromptTimes(p, from, to, SYD).map(iso)).toEqual([
      '2027-04-03T14:00:00.000Z', '2027-04-03T15:00:00.000Z', '2027-04-03T17:00:00.000Z', '2027-04-03T18:00:00.000Z',
    ]);
  });
  it('produces nothing for windows that cross midnight, equal bounds, inactive programs or no weekdays', () => {
    const from = Date.parse('2026-10-01T00:00:00.000Z');
    const to = from + 3 * 86_400_000;
    expect(gtgPromptTimes(program({ windowStart: '22:00', windowEnd: '01:00' }), from, to, SYD)).toEqual([]);
    expect(gtgPromptTimes(program({ windowStart: '09:00', windowEnd: '09:00' }), from, to, SYD)).toEqual([]);
    expect(gtgPromptTimes(program({ active: false }), from, to, SYD)).toEqual([]);
    expect(gtgPromptTimes(program({ weekdays: [] }), from, to, SYD)).toEqual([]);
  });
  it('respects weekdays', () => {
    const from = Date.parse('2026-10-01T22:00:00.000Z'); // Fri 08:00 local
    const to = from + 72 * 3_600_000;                     // Mon 08:00 local
    const times = gtgPromptTimes(program({ weekdays: [1, 2, 3, 4, 5], windowEnd: '12:00' }), from, to, SYD);
    expect(times).toHaveLength(4); // Friday only
  });
});
