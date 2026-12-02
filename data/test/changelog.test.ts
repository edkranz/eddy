import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  autoBump, bumpVersion, cutRelease, hasUnreleased, latestVersion, parseChangelog, releaseNotes, toBundleJson,
  toVersionXcconfig,
} from '../src/changelog';

const MD = `# Changelog

## [Unreleased]

### Fixed
- A thing
  that wraps.

## [1.1.0] - 2026-11-20

### Added
- Two
- Three

## [1.0.0] - 2026-11-04
- Bare bullet
`;

describe('changelog', () => {
  it('parses unreleased and released sections', () => {
    const log = parseChangelog(MD);
    expect(log.unreleased).toEqual([{ title: 'Fixed', items: ['A thing that wraps.'] }]);
    expect(log.releases.map((r) => r.version)).toEqual(['1.1.0', '1.0.0']);
    expect(log.releases[0]).toEqual({
      version: '1.1.0', date: '2026-11-20', sections: [{ title: 'Added', items: ['Two', 'Three'] }],
    });
    expect(log.releases[1]!.sections).toEqual([{ title: 'Changed', items: ['Bare bullet'] }]);
  });

  it('finds the latest version numerically', () => {
    expect(latestVersion(parseChangelog('## [1.9.0]\n- a\n## [1.10.0]\n- b\n'))).toBe('1.10.0');
    expect(latestVersion(parseChangelog('# nothing'))).toBeNull();
  });

  it('bumps', () => {
    expect(bumpVersion('1.2.3', 'patch')).toBe('1.2.4');
    expect(bumpVersion('1.2.3', 'minor')).toBe('1.3.0');
    expect(bumpVersion('1.2.3', 'major')).toBe('2.0.0');
  });

  it('cuts a release from Unreleased, leaving Unreleased empty', () => {
    const cut = cutRelease(MD, 'minor', '2026-12-01')!;
    expect(cut.version).toBe('1.2.0');
    const log = parseChangelog(cut.markdown);
    expect(hasUnreleased(log)).toBe(false);
    expect(log.releases[0]).toEqual({
      version: '1.2.0', date: '2026-12-01', sections: [{ title: 'Fixed', items: ['A thing that wraps.'] }],
    });
    expect(log.releases).toHaveLength(3);
  });

  it('does not cut an empty release', () => {
    expect(cutRelease('## [Unreleased]\n\n## [1.0.0] - 2026-11-04\n- x\n', 'minor', '2026-12-01')).toBeNull();
  });

  it('bundles releases newest first and leaves out Unreleased', () => {
    const json = JSON.parse(toBundleJson(parseChangelog(MD)));
    expect(json.releases.map((r: { version: string }) => r.version)).toEqual(['1.1.0', '1.0.0']);
    expect(json.unreleased).toBeUndefined();
  });

  it('bumps patch for fixes only and minor otherwise', () => {
    expect(autoBump(parseChangelog(MD))).toBe('patch');
    expect(autoBump(parseChangelog('## [Unreleased]\n### Fixed\n- a\n### Added\n- b\n'))).toBe('minor');
    expect(autoBump(parseChangelog('## [Unreleased]\n### Changed\n- a\n'))).toBe('minor');
    expect(autoBump(parseChangelog('## [Unreleased]\n- bare\n'))).toBe('minor');
    expect(autoBump(parseChangelog('## [Unreleased]\n### Added\n### Fixed\n- a\n'))).toBe('patch');
  });

  it('writes release notes for a version', () => {
    expect(releaseNotes(parseChangelog(MD), '1.1.0')).toBe('### Added\n- Two\n- Three');
    expect(releaseNotes(parseChangelog(MD), '9.9.9')).toBeNull();
  });

  it('keeps the committed app bundle in step with CHANGELOG.md', () => {
    const md = readFileSync(new URL('../../CHANGELOG.md', import.meta.url), 'utf8');
    const bundle = readFileSync(new URL('../../ios/Eddy/Resources/changelog.json', import.meta.url), 'utf8');
    expect(bundle).toBe(toBundleJson(parseChangelog(md)));
  });

  it('keeps the committed Version.xcconfig in step with CHANGELOG.md', () => {
    const md = readFileSync(new URL('../../CHANGELOG.md', import.meta.url), 'utf8');
    const xcconfig = readFileSync(new URL('../../ios/Config/Version.xcconfig', import.meta.url), 'utf8');
    expect(xcconfig).toBe(toVersionXcconfig(latestVersion(parseChangelog(md))!));
  });
});
