import { describe, expect, it } from 'vitest';
import { dueGtgDays, type GtgDayProgram } from '../src/strava/gtg-days';

// Australia/Sydney is AEDT (+11) on Mon 2026-10-19. Program a: 08:00–16:00 every day (16:00 local = 05:00Z).
const TZ = 'Australia/Sydney';
const at = (iso: string) => Date.parse(iso);
const a: GtgDayProgram = { id: 'a', windowStart: '08:00', windowEnd: '16:00', intervalMin: 60, weekdays: [1, 2, 3, 4, 5, 6, 7], active: true };
const base = { timeZone: TZ, connectedAt: at('2026-10-01T00:00:00Z'), programs: [a], existingDays: new Set<string>() };
const nineAm19 = { programId: 'a', at: at('2026-10-18T22:00:00Z') };

describe('dueGtgDays', () => {
  it('a day is due at the first run 60 min after the latest window end', () => {
    expect(dueGtgDays({ ...base, now: at('2026-10-19T05:59:59Z'), doneSetsAt: [nineAm19] })).toEqual([]);
    expect(dueGtgDays({ ...base, now: at('2026-10-19T06:00:00Z'), doneSetsAt: [nineAm19] })).toEqual(['2026-10-19']);
  });

  it('waits for the program that ends last, even one with no sets that day; an inactive one does not count', () => {
    const b: GtgDayProgram = { ...a, id: 'b', windowStart: '10:00', windowEnd: '20:00' };
    expect(dueGtgDays({ ...base, programs: [a, b], now: at('2026-10-19T09:59:00Z'), doneSetsAt: [nineAm19] })).toEqual([]);
    expect(dueGtgDays({ ...base, programs: [a, b], now: at('2026-10-19T10:00:00Z'), doneSetsAt: [nineAm19] })).toEqual(['2026-10-19']);
    expect(dueGtgDays({ ...base, programs: [a, { ...b, active: false }], now: at('2026-10-19T06:00:00Z'), doneSetsAt: [nineAm19] }))
      .toEqual(['2026-10-19']);
  });

  it('a window that ends late is uploaded after local midnight, under the day it ran', () => {
    const late: GtgDayProgram = { ...a, windowStart: '21:00', windowEnd: '23:30' };
    const set = { programId: 'a', at: at('2026-10-19T11:00:00Z') };   // 22:00 local on the 19th
    expect(dueGtgDays({ ...base, programs: [late], now: at('2026-10-19T13:15:00Z'), doneSetsAt: [set] })).toEqual([]);
    expect(dueGtgDays({ ...base, programs: [late], now: at('2026-10-19T13:30:00Z'), doneSetsAt: [set] })).toEqual(['2026-10-19']);
  });

  it('a set logged after the window end pushes the day back', () => {
    const sets = [nineAm19, { programId: 'a', at: at('2026-10-19T07:30:00Z') }];   // 18:30 local
    expect(dueGtgDays({ ...base, now: at('2026-10-19T06:00:00Z'), doneSetsAt: sets })).toEqual([]);
    expect(dueGtgDays({ ...base, now: at('2026-10-19T08:30:00Z'), doneSetsAt: sets })).toEqual(['2026-10-19']);
  });

  it('a set on a day the program does not run still makes the day', () => {
    const notMonday: GtgDayProgram = { ...a, weekdays: [2, 3, 4, 5, 6, 7] };
    expect(dueGtgDays({ ...base, programs: [notMonday], now: at('2026-10-19T06:00:00Z'), doneSetsAt: [nineAm19] })).toEqual(['2026-10-19']);
  });

  it('nothing for a day without done sets, one already queued, or one that ended before the user connected', () => {
    const now = at('2026-10-19T06:00:00Z');
    expect(dueGtgDays({ ...base, now, doneSetsAt: [] })).toEqual([]);
    expect(dueGtgDays({ ...base, now, doneSetsAt: [nineAm19], existingDays: new Set(['2026-10-19']) })).toEqual([]);
    expect(dueGtgDays({ ...base, now, doneSetsAt: [nineAm19], connectedAt: at('2026-10-19T05:30:00Z') })).toEqual([]);
  });

  it('looks back two days', () => {
    const sets = ['2026-10-15T22:00:00Z', '2026-10-16T22:00:00Z', '2026-10-17T22:00:00Z'].map((t) => ({ programId: 'a', at: at(t) }));
    expect(dueGtgDays({ ...base, now: at('2026-10-19T06:00:00Z'), doneSetsAt: sets })).toEqual(['2026-10-17', '2026-10-18']);
  });
});
