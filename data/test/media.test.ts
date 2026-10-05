import { describe, expect, it } from 'vitest';
import { validateMedia, youtubeUrl } from '../src/media';

const IMG = 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/Pullups/0.jpg';
const GIF = 'https://static.exercisedb.dev/media/01qpYSe.gif';

describe('youtubeUrl', () => {
  it('builds the watch URL, starting at start_s when set', () => {
    expect(youtubeUrl('dQw4w9WgXcQ')).toBe('https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(youtubeUrl('dQw4w9WgXcQ', 42)).toBe('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s');
  });
});

describe('validateMedia', () => {
  it('accepts free-exercise-db stills, ExerciseDB GIFs and YouTube clips', () => {
    expect(validateMedia('x', [
      { kind: 'image', source: 'fedb_img', url: IMG, credit: 'free-exercise-db', license: 'Unlicense' },
      { kind: 'gif', source: 'edb_gif', url: GIF, credit: 'ExerciseDB', license: 'non-commercial' },
      {
        kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ', start_s: 10, end_s: 40,
        url: youtubeUrl('dQw4w9WgXcQ', 10), title: 'How to', credit: 'Some Channel',
      },
      { kind: 'video', source: 'youtube', video_id: 'a-b_c1234_Z', url: youtubeUrl('a-b_c1234_Z'), title: 'T', credit: 'C' },
    ])).toEqual([]);
  });

  it('rejects unknown kinds and sources, and kind/source mismatches', () => {
    expect(validateMedia('x', [
      { kind: 'audio', source: 'fedb_img', url: IMG },
      { kind: 'image', source: 'edb_gif', url: GIF, credit: 'ExerciseDB', license: 'non-commercial' },
      { kind: 'image', url: IMG, credit: 'free-exercise-db', license: 'Unlicense' },
    ])).toEqual([
      'x: media[0] has unknown kind/source audio/fedb_img',
      'x: media[1] has unknown kind/source image/edb_gif',
      'x: media[2] has unknown kind/source image/undefined',
    ]);
  });

  it('requires https URLs on the expected host, plus credit and licence for stills and GIFs', () => {
    expect(validateMedia('x', [
      { kind: 'image', source: 'fedb_img', url: 'http://example.com/a.jpg', credit: 'free-exercise-db', license: 'Unlicense' },
      { kind: 'gif', source: 'edb_gif', url: 'https://static.exercisedb.dev/media/abc.png', credit: '', license: 'non-commercial' },
      { kind: 'gif', source: 'edb_gif', url: GIF, credit: 'ExerciseDB' },
    ])).toEqual([
      'x: media[0] url must start with https://raw.githubusercontent.com/yuhonas/free-exercise-db/',
      'x: media[1] url must be an https://static.exercisedb.dev/media/<id>.gif URL',
      'x: media[1] needs a credit',
      'x: media[2] needs a license',
    ]);
  });

  it('checks YouTube ids, segment bounds, the derived URL, title and credit', () => {
    expect(validateMedia('x', [
      { kind: 'video', source: 'youtube', video_id: 'short', url: 'https://www.youtube.com/watch?v=short', title: 'T', credit: 'C' },
      { kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ', start_s: 30, end_s: 30, url: youtubeUrl('dQw4w9WgXcQ', 30), title: 'T', credit: 'C' },
      { kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ', start_s: -1, url: youtubeUrl('dQw4w9WgXcQ'), title: 'T', credit: 'C' },
      { kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ', start_s: 5, url: youtubeUrl('dQw4w9WgXcQ'), title: '', credit: '' },
    ])).toEqual([
      'x: media[0] video_id "short" is not an 11-character YouTube id',
      'x: media[1] end_s must be after start_s',
      'x: media[2] start_s must be a whole number of seconds >= 0',
      'x: media[3] url must be https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=5s',
      'x: media[3] needs a title',
      'x: media[3] needs a credit',
    ]);
  });

  it('rejects the same media twice', () => {
    const gif = { kind: 'gif', source: 'edb_gif', url: GIF, credit: 'ExerciseDB', license: 'non-commercial' };
    expect(validateMedia('x', [gif, gif])).toEqual(['x: media[1] repeats media[0]']);
  });
});
