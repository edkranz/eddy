import { describe, expect, it } from 'vitest';
import { addDays, daysBetween, formatLocal, isHhMm, isLocalDate, zonedDateTimeToEpoch } from '../src/lib/zoned';
import { LocalDate, Warning } from '../src/shared/plans';

describe('zonedDateTimeToEpoch', () => {
  it.each([
    ['2026-10-01', '07:00', 'Australia/Sydney', '2026-09-30T21:00:00.000Z'], // AEST +10
    ['2026-10-05', '07:00', 'Australia/Sydney', '2026-10-04T20:00:00.000Z'], // AEDT +11 after 4 Oct DST start
    ['2026-10-01', '07:00', 'UTC', '2026-10-01T07:00:00.000Z'],
    ['2026-03-08', '07:00', 'America/New_York', '2026-03-08T11:00:00.000Z'], // EDT on DST day
  ])('%s %s in %s is %s', (date, time, tz, iso) => {
    expect(new Date(zonedDateTimeToEpoch(date, time, tz)).toISOString()).toBe(iso);
  });
});

describe('local date helpers', () => {
  it('validates real calendar dates only', () => {
    expect(isLocalDate('2026-10-01')).toBe(true);
    expect(isLocalDate('2026-02-30')).toBe(false);
    expect(isLocalDate('2026-1-01')).toBe(false);
    expect(isLocalDate('tomorrow')).toBe(false);
  });
  it('validates HH:MM', () => {
    expect(isHhMm('07:00')).toBe(true);
    expect(isHhMm('23:59')).toBe(true);
    expect(isHhMm('24:00')).toBe(false);
    expect(isHhMm('7:00')).toBe(false);
  });
  it('adds days across month and year ends', () => {
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
    expect(addDays('2026-03-01', -1)).toBe('2026-02-28');
  });
  it('counts days between dates', () => {
    expect(daysBetween('2026-10-01', '2026-10-08')).toBe(7);
    expect(daysBetween('2026-10-08', '2026-10-01')).toBe(-7);
  });
  it('formats an instant in the user timezone', () => {
    expect(formatLocal(Date.parse('2026-09-30T21:00:00.000Z'), 'Australia/Sydney')).toBe('Thu, 1 Oct, 07:00');
  });
});

describe('shared plan schemas', () => {
  it('LocalDate rejects impossible dates', () => {
    expect(LocalDate.safeParse('2026-10-01').success).toBe(true);
    expect(LocalDate.safeParse('2026-13-01').success).toBe(false);
  });
  it('Warning accepts every contract code', () => {
    for (const code of ['under_recovered', 'over_weekly_max', 'equipment_missing', 'straight_arm_spacing', 'skill_step_jump', 'interference']) {
      expect(Warning.safeParse({ code, message: 'x' }).success).toBe(true);
    }
    expect(Warning.safeParse({ code: 'other', message: 'x' }).success).toBe(false);
  });
});
