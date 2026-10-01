import { describe, expect, it } from 'vitest';
import { weeklyHardSets } from '../../src/engine/volume';
import fixture from '../../src/engine/__fixtures__/volume.json';
import { ms, toEvent } from './fixture-input';

describe('weeklyHardSets', () => {
  it(fixture.why, () => {
    const events = fixture.events.map(({ id: _id, ...e }) => toEvent(e));
    const actual = Object.fromEntries(weeklyHardSets(events, ms(fixture.now)));
    expect(actual).toEqual(fixture.expected);
  });
});
