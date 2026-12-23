#!/usr/bin/env node
// One-command release: bumps the version in pubspec.yaml, commits and pushes
// to main. CI (release.yml) sees the new version, builds the signed APK and
// publishes vX.Y.Z. Usage: npm run release [patch|minor|major|X.Y.Z] [--dry-run]
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';

const args = process.argv.slice(2);
const dry = args.includes('--dry-run');
const bump = args.find((a) => !a.startsWith('--')) ?? 'patch';

const git = (...a) => execFileSync('git', a, { encoding: 'utf8' })?.trim() ?? '';

if (!dry && git('status', '--porcelain', '--untracked-files=no')) {
  console.error('Commit or discard your changes first.');
  process.exit(1);
}

const file = 'pubspec.yaml';
const src = readFileSync(file, 'utf8');
const m = src.match(/^version:[ \t]*(\d+)\.(\d+)\.(\d+)\+(\d+)/m);
if (!m) throw new Error('pubspec.yaml has no version: X.Y.Z+N line');
let [maj, min, pat, build] = m.slice(1).map(Number);
if (/^\d+\.\d+\.\d+$/.test(bump)) [maj, min, pat] = bump.split('.').map(Number);
else if (bump === 'major') [maj, min, pat] = [maj + 1, 0, 0];
else if (bump === 'minor') [min, pat] = [min + 1, 0];
else if (bump === 'patch') pat += 1;
else throw new Error(`Unknown bump "${bump}"`);
const next = `${maj}.${min}.${pat}`;
const out = src.replace(m[0], `version: ${next}+${build + 1}`);

// The About row shows the version too.
const settings = 'lib/features/settings/settings_screen.dart';
const s = readFileSync(settings, 'utf8');
const s2 = s.replace(/l\.version\('\d+\.\d+\.\d+'\)/, `l.version('${next}')`);
if (s2 === s && !s.includes(`l.version('${next}')`)) throw new Error('version string not found in settings_screen.dart');

console.log(`Version ${m[1]}.${m[2]}.${m[3]}+${m[4]} -> ${next}+${build + 1}`);
// Nothing is written before this line: a dry run used to change both files.
if (dry) process.exit(0);
writeFileSync(file, out);
writeFileSync(settings, s2);
git('commit', '-q', '-am', `Release v${next}`);
git('push', '-q', 'origin', 'HEAD:main');
console.log(`Pushed. CI builds and publishes v${next}.`);
