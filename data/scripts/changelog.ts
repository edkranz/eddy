// Usage (from the repo root):
//   pnpm -C data changelog build               writes the app's changelog.json and Version.xcconfig, prints the version
//   pnpm -C data changelog release [auto]      rolls [Unreleased] into a new version (auto|major|minor|patch), then builds
//   pnpm -C data changelog version             prints the latest released version
//   pnpm -C data changelog notes [version]     prints a release's notes as Markdown (default: the latest)
//
// `auto` picks patch when every unreleased change is under Fixed, minor otherwise.
import { readFileSync, writeFileSync } from 'node:fs';
import {
  type Bump, autoBump, cutRelease, latestVersion, parseChangelog, releaseNotes, toBundleJson, toVersionXcconfig,
} from '../src/changelog';

const CHANGELOG = new URL('../../CHANGELOG.md', import.meta.url);
const BUNDLE = new URL('../../ios/Eddy/Resources/changelog.json', import.meta.url);
const XCCONFIG = new URL('../../ios/Config/Version.xcconfig', import.meta.url);

const [command = 'build', arg] = process.argv.slice(2);

if (command === 'release') {
  const requested = arg ?? 'auto';
  if (!['auto', 'major', 'minor', 'patch'].includes(requested)) {
    throw new Error(`Unknown bump "${requested}": use auto, major, minor or patch`);
  }
  const markdown = readFileSync(CHANGELOG, 'utf8');
  const bump: Bump = requested === 'auto' ? autoBump(parseChangelog(markdown)) : (requested as Bump);
  const cut = cutRelease(markdown, bump, new Date().toISOString().slice(0, 10));
  if (cut) writeFileSync(CHANGELOG, cut.markdown);
  else console.error('Nothing under [Unreleased]: keeping the current version.');
}

const log = parseChangelog(readFileSync(CHANGELOG, 'utf8'));
const version = latestVersion(log);
if (!version) throw new Error('CHANGELOG.md has no released version');

if (command === 'notes') {
  const notes = releaseNotes(log, arg ?? version);
  if (notes === null) throw new Error(`CHANGELOG.md has no release ${arg}`);
  console.log(notes);
} else {
  if (command !== 'version') {
    writeFileSync(BUNDLE, toBundleJson(log));
    writeFileSync(XCCONFIG, toVersionXcconfig(version));
  }
  console.log(version);
}
