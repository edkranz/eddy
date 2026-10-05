import { describe, expect, it } from 'vitest';
import type { Media } from '../src/media';
import { applyYoutubeMedia, type YoutubeClip } from '../src/youtube';

const clip = (over: Partial<YoutubeClip> = {}): YoutubeClip => ({
  exercise_id: 'couch-stretch', video_id: 'dQw4w9WgXcQ', title: 'Couch stretch', channel: 'Some Physio', ...over,
});

describe('applyYoutubeMedia', () => {
  it('appends a credited video item, with the segment and a watch URL that starts at start_s', () => {
    const [couch, other] = applyYoutubeMedia(
      [{ id: 'couch-stretch', media: [] as Media[] }, { id: 'other', media: [] as Media[] }],
      [clip({ start_s: 15, end_s: 45 })],
    );
    expect(couch!.media).toEqual([{
      kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ', start_s: 15, end_s: 45,
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=15s', title: 'Couch stretch', credit: 'Some Physio',
    }]);
    expect(other!.media).toEqual([]);
  });

  it('omits start_s and end_s when the whole video is the demo', () => {
    const [couch] = applyYoutubeMedia([{ id: 'couch-stretch', media: [] as Media[] }], [clip()]);
    expect(couch!.media[0]).toEqual({
      kind: 'video', source: 'youtube', video_id: 'dQw4w9WgXcQ',
      url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', title: 'Couch stretch', credit: 'Some Physio',
    });
  });

  it('rejects a clip for an unknown exercise', () => {
    expect(() => applyYoutubeMedia([{ id: 'other', media: [] as Media[] }], [clip()])).toThrow(
      /youtube-media\.json: unknown exercise "couch-stretch"/,
    );
  });
});
