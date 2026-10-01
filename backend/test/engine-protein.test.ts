import { describe, it, expect } from 'vitest';
import { previousLocalDates, proteinSummary, shiftLocalDate } from '../src/engine/protein';
import { computeTrainingState } from '../src/engine';
import { TrainingState } from '../src/shared/training-state';
import { engineInput } from './engine-input';

const at = (iso: string) => Date.parse(iso);
const base = { timezone: 'Australia/Sydney', bodyweightKg: 80 as number | null, proteinGPerKg: 1.6 };

describe('date helpers', () => {
  it('shifts local dates across month ends', () => {
    expect(shiftLocalDate('2026-10-01', -1)).toBe('2026-09-30');
    expect(previousLocalDates('2026-10-02', 3)).toEqual(['2026-10-01', '2026-09-30', '2026-09-29']);
  });
});

describe('proteinSummary', () => {
  it('target = g/kg x body weight, rounded to 0.1', () => {
    expect(proteinSummary({ ...base, now: at('2026-09-30T02:00:00Z'), foodLogs: [] }).target_g).toBe(128);
    expect(proteinSummary({ ...base, bodyweightKg: 81.3, proteinGPerKg: 1.8, now: 0, foodLogs: [] }).target_g).toBe(146.3);
  });

  it('target is null without a body weight (Review Focus #2)', () => {
    expect(proteinSummary({ ...base, bodyweightKg: null, now: 0, foodLogs: [] }).target_g).toBeNull();
    expect(proteinSummary({ ...base, bodyweightKg: 0, now: 0, foodLogs: [] }).target_g).toBeNull();
  });

  it('counts late-night logs toward the local day, not the UTC day (Review Focus #1)', () => {
    // Sydney is UTC+10 on 2026-09-30 (AEST). now = 23:45 local on the 30th.
    const s = proteinSummary({
      ...base,
      now: at('2026-09-30T13:45:00Z'),
      foodLogs: [
        { at: at('2026-09-30T13:30:00Z'), proteinG: 30 }, // 23:30 on the 30th → today
        { at: at('2026-09-29T14:30:00Z'), proteinG: 20 }, // 00:30 on the 30th → today
        { at: at('2026-09-29T13:30:00Z'), proteinG: 50 }, // 23:30 on the 29th → yesterday
      ],
    });
    expect(s.today_g).toBe(50);
    expect(s.avg_7d_g).toBe(50);
  });

  it('handles the AEST→AEDT switch on 2026-10-04 (Review Focus #1)', () => {
    // After the switch Sydney is UTC+11. 13:30Z on the 4th = 00:30 on the 5th.
    const s = proteinSummary({ ...base, now: at('2026-10-05T01:00:00Z'), foodLogs: [{ at: at('2026-10-04T13:30:00Z'), proteinG: 25 }] });
    expect(s.today_g).toBe(25);
  });

  it('averages only logged days in the 7 complete days before today', () => {
    const now = at('2026-09-30T02:00:00Z'); // 12:00 on the 30th
    const s = proteinSummary({
      ...base, now,
      foodLogs: [
        { at: at('2026-09-29T02:00:00Z'), proteinG: 30 },
        { at: at('2026-09-29T08:00:00Z'), proteinG: 10 }, // 29th total 40
        { at: at('2026-09-27T02:00:00Z'), proteinG: 60 },
        { at: at('2026-09-23T02:00:00Z'), proteinG: 20 }, // 7 days before → included
        { at: at('2026-09-22T02:00:00Z'), proteinG: 999 }, // 8 days before → excluded
        { at: at('2026-09-30T01:00:00Z'), proteinG: 33.33 }, // today → not in avg
      ],
    });
    expect(s).toEqual({ today_g: 33.3, target_g: 128, avg_7d_g: 40 });
  });

  it('avg is 0 when nothing was logged', () => {
    expect(proteinSummary({ ...base, now: 0, foodLogs: [] }).avg_7d_g).toBe(0);
  });
});

describe('computeTrainingState', () => {
  it('fills protein and validates against the TrainingState schema', () => {
    const input = engineInput({
      now: at('2026-09-30T02:00:00Z'), bodyweightKg: 80, proteinGPerKg: 1.6,
      foodLogs: [{ at: at('2026-09-30T01:00:00Z'), proteinG: 42 }],
    });
    const state = computeTrainingState(input);
    expect(state.protein).toEqual({ today_g: 42, target_g: 128, avg_7d_g: 0 });
    expect(TrainingState.safeParse(state).success).toBe(true);
  });
});
