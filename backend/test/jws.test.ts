import { describe, expect, it } from 'vitest';
import { isCompactJws } from '../src/lib/jws';

describe('isCompactJws', () => {
  it('accepts a well-formed token with the expected alg only', () => {
    const header = btoa(JSON.stringify({ alg: 'RS256', kid: 'k' })).replace(/=+$/, '');
    expect(isCompactJws(`${header}.e30.c2ln`, 'RS256')).toBe(true);
    expect(isCompactJws(`${header}.e30.c2ln`, 'HS256')).toBe(false);
    expect(isCompactJws('not.a.jwt', 'RS256')).toBe(false);
    expect(isCompactJws('a.b', 'RS256')).toBe(false);
    expect(isCompactJws('', 'RS256')).toBe(false);
  });
});
