/**
 * `exercises.media` items (v1.1 spec §5). Every item names its `source`:
 * - `fedb_img`: free-exercise-db start/end stills (public domain);
 * - `edb_gif`: hotlinked ExerciseDB GIFs, matched in the data build (data/curated/exercisedb-matches.json);
 * - `youtube`: hand-picked clips for curated stretches with no other media (data/curated/youtube-media.json).
 * Every item keeps an absolute `url` so clients that predate `source` still decode the array.
 */

export const FEDB_IMAGE_PREFIX = 'https://raw.githubusercontent.com/yuhonas/free-exercise-db/';
const EDB_GIF_URL = /^https:\/\/static\.exercisedb\.dev\/media\/[A-Za-z0-9]+\.gif$/;
const YOUTUBE_ID = /^[A-Za-z0-9_-]{11}$/;

export interface ImageMedia { kind: 'image'; source: 'fedb_img'; url: string; credit: string; license: string }
export interface GifMedia { kind: 'gif'; source: 'edb_gif'; url: string; credit: string; license: string }
export interface VideoMedia {
  kind: 'video';
  source: 'youtube';
  video_id: string;
  /** Segment start, whole seconds. Omitted means the start of the video. */
  start_s?: number;
  /** Segment end, whole seconds. Omitted means the end of the video. */
  end_s?: number;
  /** youtubeUrl(video_id, start_s): a fallback link for clients without the embedded player. */
  url: string;
  title: string;
  /** The channel name. */
  credit: string;
}
export type Media = ImageMedia | GifMedia | VideoMedia;

export function youtubeUrl(videoId: string, startS?: number): string {
  return `https://www.youtube.com/watch?v=${videoId}${startS ? `&t=${startS}s` : ''}`;
}

const nonEmpty = (v: unknown): boolean => typeof v === 'string' && v.trim().length > 0;
const wholeSeconds = (v: unknown): boolean => typeof v === 'number' && Number.isInteger(v) && v >= 0;

/** Schema checks for one exercise's media array. Returns problems; empty means valid. */
export function validateMedia(exerciseId: string, media: readonly unknown[]): string[] {
  const errors: string[] = [];
  const seen = new Map<string, number>();
  media.forEach((raw, i) => {
    const at = `${exerciseId}: media[${i}]`;
    const m = (raw ?? {}) as Record<string, unknown>;
    const kindSource = `${String(m.kind)}/${String(m.source)}`;
    if (kindSource === 'image/fedb_img') {
      if (typeof m.url !== 'string' || !m.url.startsWith(FEDB_IMAGE_PREFIX)) errors.push(`${at} url must start with ${FEDB_IMAGE_PREFIX}`);
    } else if (kindSource === 'gif/edb_gif') {
      if (typeof m.url !== 'string' || !EDB_GIF_URL.test(m.url)) {
        errors.push(`${at} url must be an https://static.exercisedb.dev/media/<id>.gif URL`);
      }
    } else if (kindSource === 'video/youtube') {
      const id = String(m.video_id);
      if (!YOUTUBE_ID.test(id)) errors.push(`${at} video_id "${id}" is not an 11-character YouTube id`);
      for (const k of ['start_s', 'end_s'] as const) {
        if (m[k] !== undefined && !wholeSeconds(m[k])) errors.push(`${at} ${k} must be a whole number of seconds >= 0`);
      }
      if (wholeSeconds(m.start_s) && wholeSeconds(m.end_s) && (m.end_s as number) <= (m.start_s as number)) {
        errors.push(`${at} end_s must be after start_s`);
      }
      if (YOUTUBE_ID.test(id)) {
        const want = youtubeUrl(id, wholeSeconds(m.start_s) ? (m.start_s as number) : undefined);
        if (m.url !== want) errors.push(`${at} url must be ${want}`);
      }
      if (!nonEmpty(m.title)) errors.push(`${at} needs a title`);
    } else {
      errors.push(`${at} has unknown kind/source ${kindSource}`);
      return;
    }
    if (!nonEmpty(m.credit)) errors.push(`${at} needs a credit`);
    if (m.kind !== 'video' && !nonEmpty(m.license)) errors.push(`${at} needs a license`);
    const key = m.kind === 'video' ? `yt:${String(m.video_id)}:${String(m.start_s ?? 0)}` : String(m.url);
    const first = seen.get(key);
    if (first !== undefined) errors.push(`${at} repeats media[${first}]`);
    else seen.set(key, i);
  });
  return errors;
}
