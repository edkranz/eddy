import { describe, expect, it } from 'vitest';
import { localWeekStart, weekStartOf } from '../src/engine/week';

describe('weekStartOf', () => {
  it('returns the Monday of the ISO week', () => {
    expect(weekStartOf('2026-09-02')).toBe('2026-08-31'); // Wednesday
    expect(weekStartOf('2026-08-31')).toBe('2026-08-31'); // Monday
    expect(weekStartOf('2026-09-06')).toBe('2026-08-31'); // Sunday
  });
  it('rejects malformed dates', () => {
    expect(() => weekStartOf('2026-9-2')).toThrow();
  });
});

describe('localWeekStart', () => {
  it('uses the local date, not the UTC date', () => {
    // 15:00Z Sunday = 01:00 Monday in Sydney (UTC+10)
    expect(localWeekStart('2026-09-06T15:00:00.000Z', 'Australia/Sydney')).toBe('2026-09-07');
    expect(localWeekStart('2026-09-06T13:00:00.000Z', 'Australia/Sydney')).toBe('2026-08-31');
  });
  it('handles the DST change (Sydney, 4 Oct 2026)', () => {
    expect(localWeekStart('2026-10-04T12:30:00.000Z', 'Australia/Sydney')).toBe('2026-09-28'); // Sun 23:30 AEDT
    expect(localWeekStart('2026-10-04T13:30:00.000Z', 'Australia/Sydney')).toBe('2026-10-05'); // Mon 00:30 AEDT
  });
});
