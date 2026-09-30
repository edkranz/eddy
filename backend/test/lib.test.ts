import { describe, expect, it } from 'vitest';
import { randomToken, sha256Hex } from '../src/lib/crypto';
import { isUuid, uuidv7 } from '../src/lib/ids';
import { parseJsonColumn, toJsonColumn } from '../src/lib/json';
import { localDate, localToUtcIso, nowIso, toIso } from '../src/lib/time';

describe('ids', () => {
  it('generates lowercase version-7 UUIDs with the timestamp prefix', () => {
    const id = uuidv7(Date.UTC(2026, 8, 30, 21, 4, 5, 123));
    expect(isUuid(id)).toBe(true);
    expect(id[14]).toBe('7');
    expect(['8', '9', 'a', 'b']).toContain(id[19]);
    const ms = parseInt(id.replace(/-/g, '').slice(0, 12), 16);
    expect(ms).toBe(Date.UTC(2026, 8, 30, 21, 4, 5, 123));
  });
  it('generates unique ids that sort by time', () => {
    const a = uuidv7(1_000);
    const b = uuidv7(2_000);
    expect(a < b).toBe(true);
    expect(new Set(Array.from({ length: 1000 }, () => uuidv7())).size).toBe(1000);
  });
  it('rejects non-uuids and uppercase', () => {
    expect(isUuid('barbell-bench-press')).toBe(false);
    expect(isUuid(uuidv7().toUpperCase())).toBe(false);
    expect(isUuid(42)).toBe(false);
  });
});

describe('time', () => {
  it('nowIso has millisecond precision and Z', () => {
    expect(nowIso()).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
  });
  it('toIso normalises and rejects garbage', () => {
    expect(toIso('2026-09-30T21:04:05Z')).toBe('2026-09-30T21:04:05.000Z');
    expect(toIso('2026-10-01T07:04:05.123+10:00')).toBe('2026-09-30T21:04:05.123Z');
    expect(toIso('not a date')).toBeNull();
    expect(toIso('')).toBeNull();
    expect(toIso(null)).toBeNull();
  });
  it('localDate uses the zone', () => {
    expect(localDate('2026-09-30T21:04:05.123Z', 'Australia/Sydney')).toBe('2026-10-01');
    expect(localDate('2026-09-30T21:04:05.123Z', 'UTC')).toBe('2026-09-30');
  });
  it('localToUtcIso handles standard and daylight time', () => {
    // Sydney is UTC+10 in winter (AEST) and UTC+11 in summer (AEDT).
    expect(localToUtcIso('2025-07-15T09:52', 'Australia/Sydney')).toBe('2025-07-14T23:52:00.000Z');
    expect(localToUtcIso('2025-01-15T09:52', 'Australia/Sydney')).toBe('2025-01-14T22:52:00.000Z');
    expect(localToUtcIso('2025-03-28T17:29:30', 'UTC')).toBe('2025-03-28T17:29:30.000Z');
    expect(localToUtcIso('28 Mar 2025', 'UTC')).toBeNull();
  });
});

describe('json columns', () => {
  it('round-trips', () => {
    const v = [{ muscle_id: 'chest', role: 'primary' }];
    expect(parseJsonColumn(toJsonColumn(v))).toEqual(v);
    expect(parseJsonColumn(null)).toBeNull();
    expect(toJsonColumn(undefined)).toBe('null');
  });
});

describe('crypto', () => {
  it('hashes with sha-256', async () => {
    expect(await sha256Hex('abc')).toBe('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });
  it('makes url-safe tokens', () => {
    const t = randomToken();
    expect(t).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(randomToken()).not.toBe(t);
  });
});
