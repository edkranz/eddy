// Usage (from the repo root):
//   pnpm -C data changelog build               writes ios/Eddy/Resources/changelog.json, prints the latest version
//   pnpm -C data changelog release [minor]     rolls [Unreleased] into a new version (major|minor|patch), then builds
//   pnpm -C data changelog version             prints the latest released version
import { readFileSync, writeFileSync } from 'node:fs';
import {
  type Bump, cutRelease, latestVersion, parseChangelog, toBundleJson,
} from '../src/changelog';

const CHANGELOG = new URL('../../CHANGELOG.md', import.meta.url);
const BUNDLE = new URL('../../ios/Eddy/Resources/changelog.json', import.meta.url);

const [command = 'build', arg] = process.argv.slice(2);

if (command === 'release') {
  const bump = (arg ?? 'minor') as Bump;
  if (!['major', 'minor', 'patch'].includes(bump)) throw new Error(`Unknown bump "${arg}": use major, minor or patch`);
  const cut = cutRelease(readFileSync(CHANGELOG, 'utf8'), bump, new Date().toISOString().slice(0, 10));
  if (cut) writeFileSync(CHANGELOG, cut.markdown);
  else console.error('Nothing under [Unreleased]: keeping the current version.');
}

const log = parseChangelog(readFileSync(CHANGELOG, 'utf8'));
const version = latestVersion(log);
if (!version) throw new Error('CHANGELOG.md has no released version');
if (command !== 'version') writeFileSync(BUNDLE, toBundleJson(log));
console.log(version);
