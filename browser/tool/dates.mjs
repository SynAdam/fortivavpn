// Writes browser/src/dates.js: how the app writes a date in each of the
// extension's languages, for a browser that has no date data for the
// popup's language (formatDate in src/i18n.js). Chrome has none for
// Uzbek, for example.
//
//   node browser/tool/dates.mjs [<intl package folder>]
//
// The app writes a date with DateFormat.yMMMd of the intl package
// (appDate in lib/utils/app_date.dart). This reads the same data: the
// yMMMd pattern and the short month names of each language, from the
// intl version in pubspec.lock (CLDR data, in its lib/src/data/dates).
// The folder is the package in the pub cache unless one is named. Persian
// is written on the Iranian calendar, as in the app, with the app's own
// month names (_monthNames in lib/utils/app_date.dart).
//
// The file is kept in the repository, so a build needs no pub cache. Run
// this again after the intl version in pubspec.lock changes.

import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { LANGUAGES } from './strings.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const browser = join(here, '..');
const root = join(browser, '..');

// intlVersion is the intl version in pubspec.lock.
export function intlVersion() {
  const lock = readFileSync(join(root, 'pubspec.lock'), 'utf8');
  const m = /^  intl:\n(?:    .*\n)*?    version: "([^"]+)"$/m.exec(lock);
  if (!m) throw new Error('dates: no intl version in pubspec.lock');
  return m[1];
}

// persianMonths reads the app's names of the Iranian months.
export function persianMonths() {
  const dart = readFileSync(join(root, 'lib', 'utils', 'app_date.dart'), 'utf8');
  const list = /^const _monthNames = \[\n([\s\S]*?)^\];$/m.exec(dart);
  const names = list ? [...list[1].matchAll(/^  '([^'\\]+)',$/gm)].map((m) => m[1]) : [];
  if (names.length !== 12) throw new Error(`dates: read ${names.length} Iranian months in app_date.dart`);
  return names;
}

// The pattern letters formatDate in src/i18n.js writes. Anything else in
// a pattern, outside quotes, is refused.
const LETTERS = /^(d|M|MMM|y)$/;

export function patternProblems(pattern) {
  const problems = [];
  const plain = pattern.replace(/'[^']*'/g, '');
  for (const run of plain.match(/[A-Za-z]+/g) || []) {
    if (!LETTERS.test(run)) problems.push(`"${run}" in ${pattern}`);
  }
  for (const need of ['d', 'y']) if (!new RegExp(need).test(plain)) problems.push(`no ${need} in ${pattern}`);
  if (!/M/.test(plain)) problems.push(`no month in ${pattern}`);
  return problems;
}

export function dates(intl) {
  const out = {};
  const problems = [];
  for (const lang of LANGUAGES) {
    if (lang === 'fa') {
      out.fa = { calendar: 'persian', pattern: 'd MMM y', months: persianMonths() };
      continue;
    }
    const patterns = JSON.parse(readFileSync(join(intl, 'lib', 'src', 'data', 'dates', 'patterns', `${lang}.json`), 'utf8'));
    const symbols = JSON.parse(readFileSync(join(intl, 'lib', 'src', 'data', 'dates', 'symbols', `${lang}.json`), 'utf8'));
    const pattern = patterns.yMMMd;
    const months = symbols.SHORTMONTHS;
    if (typeof pattern !== 'string') problems.push(`${lang}: no yMMMd`);
    else problems.push(...patternProblems(pattern).map((p) => `${lang}: ${p}`));
    if (!Array.isArray(months) || months.length !== 12 || months.some((m) => typeof m !== 'string' || !m.trim())) {
      problems.push(`${lang}: no 12 short months`);
    }
    out[lang] = { pattern, months };
  }
  if (problems.length) throw new Error('dates:\n  ' + problems.join('\n  '));
  return out;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const version = intlVersion();
  const cache = process.env.PUB_CACHE || join(homedir(), '.pub-cache');
  const intl = process.argv[2] || join(cache, 'hosted', 'pub.dev', `intl-${version}`);
  if (!existsSync(join(intl, 'lib', 'src', 'data', 'dates'))) {
    throw new Error(`dates: no intl ${version} at ${intl}; run flutter pub get, or name the folder`);
  }
  const table = dates(intl);
  writeFileSync(
    join(browser, 'src', 'dates.js'),
    '// Written by browser/tool/dates.mjs. Do not edit; run the tool.\n' +
      '//\n' +
      `// How the app writes a date in each language: the yMMMd pattern and the\n` +
      `// short month names of the intl package ${version} (pubspec.lock), which\n` +
      '// are CLDR data used under the Unicode License V3 (its notice is in\n' +
      "// THIRD-PARTY-NOTICES.md), and for Persian the app's Iranian months\n" +
      '// (lib/utils/app_date.dart).\n' +
      `export const INTL_VERSION = ${JSON.stringify(version)};\n` +
      // One language a line.
      `export const DATES = {\n${Object.entries(table).map(([k, v]) => ` ${k}: ${JSON.stringify(v)},`).join('\n')}\n};\n`,
  );
  console.log(`dates: ${Object.keys(table).length} languages from intl ${version}`);
}
