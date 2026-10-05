import { youtubeUrl, type Media, type VideoMedia } from './media';

/**
 * One hand-picked demo clip (data/curated/youtube-media.json), for curated stretches, mobility drills and skill-ladder
 * steps that have no other media (v1.1 spec §5). Each clip was checked public and embeddable through YouTube oEmbed when it was added.
 */
export interface YoutubeClip {
  exercise_id: string;
  video_id: string;
  /** Segment bounds in whole seconds, when the demo is part of a longer video. */
  start_s?: number;
  end_s?: number;
  /** The video title and channel name, shown as the credit. */
  title: string;
  channel: string;
}

export function toVideoMedia(c: YoutubeClip): VideoMedia {
  return {
    kind: 'video',
    source: 'youtube',
    video_id: c.video_id,
    ...(c.start_s !== undefined ? { start_s: c.start_s } : {}),
    ...(c.end_s !== undefined ? { end_s: c.end_s } : {}),
    url: youtubeUrl(c.video_id, c.start_s),
    title: c.title,
    credit: c.channel,
  };
}

/** Appends each clip to its exercise's media. Throws on a clip for an unknown exercise. */
export function applyYoutubeMedia<T extends { id: string; media: Media[] }>(exercises: readonly T[], clips: readonly YoutubeClip[]): T[] {
  const ids = new Set(exercises.map((e) => e.id));
  const unknown = clips.filter((c) => !ids.has(c.exercise_id)).map((c) => `youtube-media.json: unknown exercise "${c.exercise_id}"`);
  if (unknown.length > 0) throw new Error(unknown.join('\n'));
  const byExercise = new Map<string, VideoMedia[]>();
  for (const c of clips) byExercise.set(c.exercise_id, [...(byExercise.get(c.exercise_id) ?? []), toVideoMedia(c)]);
  return exercises.map((e) => {
    const add = byExercise.get(e.id);
    return add ? { ...e, media: [...e.media, ...add] } : e;
  });
}
