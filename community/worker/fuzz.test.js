// Property-based fuzz tests for everything the Worker reads from the internet.
// Run with: npm test (or node fuzz.test.js). FUZZ_RUNS sets the cases per property.

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as fc from 'fast-check';
import { LIMITS, RANGES, SORTS, validateName, checkNameFormat, nameKey, validateBoardQuery, validateReport } from './src/lib.mjs';
import { isOffensiveName } from './src/namefilter.mjs';
import { validateUsage } from './src/usage-schema.mjs';

const RUNS = Number(process.env.FUZZ_RUNS) || 2000;
const NOW = Date.UTC(2026, 11, 18, 12);
const cases = JSON.parse(readFileSync(new URL('./name-cases.json', import.meta.url), 'utf8'));

// Plain, full-Unicode and raw-code-unit strings.
const text = fc.oneof(
  fc.string({ maxLength: 40 }),
  fc.string({ unit: 'grapheme', maxLength: 40 }),
  fc.string({ unit: 'binary', maxLength: 40 }),
);
// Strings that already look like names, so the deeper rules get exercised too.
const nameish = fc.string({ unit: fc.constantFrom(...'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-'), minLength: 1, maxLength: 30 });

let passed = 0;
const failures = [];
async function property(name, prop) {
  try {
    await fc.assert(prop, { numRuns: RUNS }); // fast-check 5 resolves or rejects asynchronously
    passed++;
  } catch (e) {
    failures.push(name);
    console.error(`FAIL ${name}\n${e.message}\n`);
  }
}

await property('name checks never throw, and an accepted name follows every rule', fc.property(fc.oneof(text, nameish, fc.anything()), (raw) => {
  const v = validateName(raw);
  assert.equal(typeof v.ok, 'boolean');
  assert.equal(checkNameFormat(raw).ok || !v.ok, true);
  if (!v.ok) return;
  assert.match(v.name, /^[A-Za-z0-9-]+$/);
  assert.ok(v.name.length >= LIMITS.nameMin && v.name.length <= LIMITS.nameMax);
  assert.ok(!v.name.startsWith('-') && !v.name.endsWith('-') && !v.name.includes('--'));
  assert.match(v.name, /[A-Za-z]/);
  assert.equal(v.key, nameKey(v.name));
  assert.equal(isOffensiveName(v.name), false);
}));

await property('the offensive-name filter never throws on any text', fc.property(text, (raw) => {
  assert.equal(typeof isOffensiveName(raw), 'boolean');
}));

// Only A-Z flips case: a look-alike from another script can read as a different letter in the other case.
// Names blocked only through their capitals ("BigFag" splits into words, "bigfag" doesn't) are left out.
const caseFree = cases.blocked.filter((n) => isOffensiveName(n.toLowerCase()) && isOffensiveName(n.toUpperCase()));
await property('blocked names stay blocked in any mix of upper and lower case', fc.property(
  fc.constantFrom(...caseFree), fc.array(fc.boolean(), { minLength: 40, maxLength: 40 }),
  (name, upper) => {
    const mixed = [...name].map((c, i) => (/[A-Za-z]/.test(c) ? (upper[i] ? c.toUpperCase() : c.toLowerCase()) : c)).join('');
    assert.equal(isOffensiveName(mixed), true, mixed);
  },
));

await property('the uniqueness key ignores case and dashes', fc.property(nameish, (s) => {
  assert.equal(nameKey(nameKey(s)), nameKey(s));
  assert.equal(nameKey(s.toUpperCase()), nameKey(s));
  assert.equal(nameKey(s.replace(/-/g, '')), nameKey(s));
}));

await property('board queries never throw, and an accepted query is one the board ranks', fc.property(
  fc.option(fc.oneof(text, fc.constantFrom(...RANGES))), fc.option(fc.oneof(text, fc.constantFrom(...SORTS))),
  fc.option(fc.oneof(text, fc.constantFrom('M1', 'M3', 'M4', 'Apple'))), fc.option(fc.oneof(text, fc.constantFrom('base', 'Pro', 'Max', 'Ultra'))),
  (range, sort, chip, tier) => {
    const q = validateBoardQuery(range, sort, chip, tier);
    assert.equal(typeof q.ok, 'boolean');
    if (!q.ok) return;
    assert.ok(RANGES.includes(q.range));
    assert.ok(SORTS.includes(q.sort));
    assert.ok(!((q.range === 'today' || q.range === 'week') && (q.sort === 'wpm' || q.sort === 'streak')));
  },
));

await property('leaderboard reports never throw on any JSON', fc.property(fc.oneof(fc.anything(), fc.jsonValue()), (body) => {
  assert.equal(typeof validateReport(body, NOW).ok, 'boolean');
}));

await property('usage reports never throw on any JSON', fc.property(fc.oneof(fc.anything(), fc.jsonValue()), (body) => {
  assert.equal(typeof validateUsage(body, NOW).ok, 'boolean');
}));

await property('reports shaped almost right never throw either', fc.property(
  fc.record({ installId: fc.uuid({ version: 4 }), usageId: fc.uuid({ version: 4 }), days: fc.array(fc.dictionary(fc.string({ maxLength: 12 }), fc.jsonValue()), { maxLength: 5 }) }, { requiredKeys: [] }),
  (body) => {
    assert.equal(typeof validateReport(body, NOW).ok, 'boolean');
    assert.equal(typeof validateUsage(body, NOW).ok, 'boolean');
  },
));

console.log(`${passed} properties passed (${RUNS} cases each), ${failures.length} failed`);
if (failures.length) process.exit(1);
