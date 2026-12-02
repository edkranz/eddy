// CHANGELOG.md (Keep a Changelog layout) is the one source of what changed. The app bundles its released sections as
// ios/Eddy/Resources/changelog.json and shows them once after an update; the release script bumps the version.
//
//   ## [Unreleased]          <- what is merged but not shipped; the factory and the owner add bullets here
//   ### Added
//   - A line.
//   ## [1.1.0] - 2026-12-01  <- written by `pnpm -C data changelog release`

export interface ChangelogSection { title: string; items: string[] }
export interface ChangelogRelease { version: string; date: string; sections: ChangelogSection[] }
export interface Changelog { unreleased: ChangelogSection[]; releases: ChangelogRelease[] }

export type Bump = 'major' | 'minor' | 'patch';

const RELEASE_HEADING = /^##\s+\[(\d+\.\d+\.\d+)\](?:\s+-\s+(\d{4}-\d{2}-\d{2}))?\s*$/;
const UNRELEASED_HEADING = /^##\s+\[Unreleased\]\s*$/i;

export function parseChangelog(markdown: string): Changelog {
  const out: Changelog = { unreleased: [], releases: [] };
  let sections: ChangelogSection[] | null = null;
  let section: ChangelogSection | null = null;
  for (const line of markdown.split(/\r?\n/)) {
    const release = RELEASE_HEADING.exec(line);
    if (release) {
      sections = [];
      out.releases.push({ version: release[1]!, date: release[2] ?? '', sections });
      section = null;
    } else if (UNRELEASED_HEADING.test(line)) {
      sections = out.unreleased;
      section = null;
    } else if (/^##\s/.test(line)) {
      sections = null;
      section = null;
    } else if (sections && /^###\s+/.test(line)) {
      section = { title: line.replace(/^###\s+/, '').trim(), items: [] };
      sections.push(section);
    } else if (sections && /^[-*]\s+/.test(line)) {
      if (!section) {
        section = { title: 'Changed', items: [] };
        sections.push(section);
      }
      section.items.push(line.replace(/^[-*]\s+/, '').trim());
    } else if (section && /^\s+\S/.test(line) && section.items.length > 0) {
      // A wrapped bullet continues the previous item.
      section.items[section.items.length - 1] += ` ${line.trim()}`;
    }
  }
  return out;
}

export function compareVersions(a: string, b: string): number {
  const pa = a.split('.').map(Number);
  const pb = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) {
    const d = (pa[i] ?? 0) - (pb[i] ?? 0);
    if (d !== 0) return d;
  }
  return 0;
}

/** The highest released version, which becomes the app's MARKETING_VERSION. */
export function latestVersion(log: Changelog): string | null {
  const versions = log.releases.map((r) => r.version).sort(compareVersions);
  return versions.at(-1) ?? null;
}

export function bumpVersion(version: string, bump: Bump): string {
  const [major = 0, minor = 0, patch = 0] = version.split('.').map(Number);
  if (bump === 'major') return `${major + 1}.0.0`;
  if (bump === 'minor') return `${major}.${minor + 1}.0`;
  return `${major}.${minor}.${patch + 1}`;
}

export function hasUnreleased(log: Changelog): boolean {
  return log.unreleased.some((s) => s.items.length > 0);
}

/** The JSON the app bundles: released versions, newest first. Unreleased changes are not shown to anyone. */
export function toBundleJson(log: Changelog): string {
  const releases = [...log.releases].sort((a, b) => compareVersions(b.version, a.version));
  return `${JSON.stringify({ releases }, null, 2)}\n`;
}

/**
 * The bump a release needs: patch when every unreleased change is a fix, minor otherwise. Major is never automatic.
 */
export function autoBump(log: Changelog): Bump {
  const sections = log.unreleased.filter((s) => s.items.length > 0);
  return sections.length > 0 && sections.every((s) => /^fixed$/i.test(s.title)) ? 'patch' : 'minor';
}

/** The release's notes as Markdown (its sections and bullets), for a GitHub Release. */
export function releaseNotes(log: Changelog, version: string): string | null {
  const release = log.releases.find((r) => r.version === version);
  if (!release) return null;
  return release.sections
    .filter((s) => s.items.length > 0)
    .map((s) => `### ${s.title}\n${s.items.map((i) => `- ${i}`).join('\n')}`)
    .join('\n\n');
}

/** ios/Config/Version.xcconfig: the app's MARKETING_VERSION, committed so Xcode Cloud builds the released version. */
export function toVersionXcconfig(version: string): string {
  return `// Generated from CHANGELOG.md by \`pnpm -C data changelog build\` (or release). Do not edit.\nMARKETING_VERSION = ${version}\n`;
}

/**
 * Rolls `[Unreleased]` into a new dated version. Returns null when there is nothing unreleased, so a release with no
 * changes does not mint an empty version.
 */
export function cutRelease(markdown: string, bump: Bump, date: string): { markdown: string; version: string } | null {
  const log = parseChangelog(markdown);
  if (!hasUnreleased(log)) return null;
  const version = bumpVersion(latestVersion(log) ?? '1.0.0', bump);
  const lines = markdown.split(/\r?\n/);
  const at = lines.findIndex((l) => UNRELEASED_HEADING.test(l));
  lines.splice(at + 1, 0, '', `## [${version}] - ${date}`);
  return { markdown: lines.join('\n'), version };
}
