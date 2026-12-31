// Run with: node community/worker/test.mjs
// No dependencies. Tests the helpers and the name filter directly, checks the generated
// files are current, and, where node:sqlite exists, runs the Worker end to end against
// schema.sql in memory.

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import {
  LIMITS, validateReport, validateBoardQuery, validateName, checkNameFormat, nameKey,
  isUUID, parseDay, dayString, topPercent, withRanks, nameCandidates, paidMonths, weekStart,
  scorecardBadge, rangeStart, streakFromDays, normalizeLinkCode, formatLinkCode,
} from './src/lib.mjs';
import { validateUsage } from './src/usage-schema.mjs';
import { summarize } from './src/admin-summary.mjs';
import { isOffensiveName, splitWords } from './src/namefilter.mjs';
import { generate } from '../gen-namefilter.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const cases = JSON.parse(readFileSync(join(here, 'name-cases.json'), 'utf8'));
const subscription = JSON.parse(readFileSync(join(here, 'subscription-cases.json'), 'utf8'));
let passed = 0;
const failures = [];

async function test(name, fn) {
  try {
    await fn();
    passed++;
  } catch (e) {
    failures.push(name);
    // Only the first line: assertion messages here never include list contents.
    console.error(`FAIL ${name}: ${String(e && e.message).split('\n')[0]}`);
  }
}

const NOW = Date.UTC(2026, 11, 18, 15, 0, 0); // 2026-12-18
const ID = '3f2b8c1e-9a4d-4e7f-8b6a-1c2d3e4f5a6b';
const ID2 = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
const UID = '0b1c2d3e-4f5a-4b6c-9d8e-7f6a5b4c3d2e';

function report(over = {}) {
  return {
    installId: ID,
    displayName: 'Night-Owl',
    appVersion: '0.9.0',
    days: [{ day: '2026-12-17', words: 900 }, { day: '2026-12-18', words: 300 }],
    wpm: 142,
    streak: 5,
    ...over,
  };
}

// A full usage day, every section filled in.
function usageDay(day = '2026-12-17', over = {}) {
  return {
    day,
    env: {
      appVersion: '0.9.0', macOS: '15.2', chip: { family: 'M4', tier: 'Pro' }, memoryGB: '24', language: 'en',
      cleanupLevel: 'standard', modelTier: 'standard', sttBackend: 'parakeet',
      settings: { overlay: true, sounds: false, sendIt: false, launchAtLogin: true, customHotkey: false, avoidBluetooth: true },
      sizes: { customModes: '0', dictionaryTerms: '1-9', snippets: '10-49', corrections: '0' },
      daysSinceInstall: '7-29',
    },
    usage: {
      dictations: 40, words: 1200, audioSeconds: 480, minutesSaved: 22, tokens: 1700, cloudCostUSD: 0.051, wpm: 150,
      modes: { default: 30, email: 8, custom: 2 }, languages: { en: 40 },
    },
    features: { commandMode: 1, snippetExpanded: 3, correctionApplied: 2, selfCorrectionPass: 1, styleMatchPass: 0,
      emailFormat: 8, translate: 0, undoAIEdit: 1, pasteLast: 0, sendIt: 0, importedFrom: { file: 12 } },
    outcomes: { inserted: 38, copiedNoField: 1, remoteClipboard: 0, cancelled: 2, empty: 1, silentMic: 0, tooShort: 1,
      llmRejectedGuard: 0, llmFallback: 1, errors: { stt: 0, llm: 1, insert: 0, modelDownload: 0 } },
    insertMethod: { accessibility: 30, keystrokes: 5, clipboard: 3 },
    mic: { builtIn: 35, usb: 0, wired: 0, bluetooth: 5, other: 0 },
    latencyMs: { sttP50: 180, sttP90: 320, llmP50: 600, llmP90: 1100, totalP50: 820, totalP90: 1500 },
    downloads: { started: 1, completed: 1, failed: 0, cancelled: 0 },
    crashedLastSession: false,
    ...over,
  };
}

function usage(days = [usageDay()], usageId = UID) {
  return { usageId, days };
}

// Generated files

await test('generated filter data and Swift mirror are current', () => {
  for (const [path, content] of Object.entries(generate())) {
    assert.equal(readFileSync(path, 'utf8'), content, `stale: ${path} (run node community/gen-namefilter.mjs)`);
  }
});

// Helpers

await test('ids must be v4 UUIDs', () => {
  assert.ok(isUUID(ID));
  assert.ok(!isUUID('3f2b8c1e-9a4d-1e7f-8b6a-1c2d3e4f5a6b'));
  assert.ok(!isUUID('nope'));
});

await test('parseDay accepts real dates only', () => {
  assert.equal(dayString(parseDay('2026-12-18')), '2026-12-18');
  assert.equal(parseDay('2026-02-30'), null);
  assert.equal(parseDay('2026-12-18T00:00:00Z'), null);
});

await test('a normal leaderboard report passes', () => {
  const v = validateReport(report(), NOW);
  assert.ok(v.ok, v.error);
  assert.equal(v.value.localToday, '2026-12-18');
  assert.equal(v.value.days.length, 2);
});

await test('report rejects unknown fields, bad numbers, bad days', () => {
  assert.ok(!validateReport(report({ text: 'hi' }), NOW).ok);
  assert.ok(!validateReport(report({ days: [{ day: '2026-12-17', words: 1, app: 'x' }] }), NOW).ok);
  assert.ok(!validateReport(report({ wpm: -1 }), NOW).ok);
  assert.ok(!validateReport(report({ streak: 1.5 }), NOW).ok);
  assert.ok(!validateReport(report({ days: [] }), NOW).ok);
  assert.ok(!validateReport(report({ days: [{ day: '2026-12-20', words: 1 }] }), NOW).ok);
  assert.ok(validateReport(report({ days: [{ day: '2016-03-01', words: 1 }] }), NOW).ok, 'old days are allowed');
  assert.ok(!validateReport(report({ days: [{ day: '2014-12-31', words: 1 }] }), NOW).ok);
  assert.ok(!validateReport(report({ backfill: 'yes' }), NOW).ok);
  assert.ok(!validateReport(report({ days: [{ day: '2026-12-17', words: 1, minutesSaved: -1 }] }), NOW).ok);
  assert.ok(!validateReport(report({ days: [{ day: '2026-12-17', words: 1 }, { day: '2026-12-17', words: 2 }] }), NOW).ok);
  const many = Array.from({ length: LIMITS.maxDaysPerReport + 1 }, (_, i) => ({ day: dayString(parseDay('2025-01-01') + i), words: 1 }));
  assert.ok(!validateReport(report({ days: many }), NOW).ok);
  assert.ok(validateReport(report({ days: many.slice(1) }), NOW).ok);
});

await test('report chip is optional and checked against the same lists', () => {
  assert.equal(validateReport(report(), NOW).value.chip, null);
  assert.deepEqual(validateReport(report({ chip: { family: 'M3', tier: 'Pro' } }), NOW).value.chip, { family: 'M3', tier: 'Pro' });
  assert.ok(validateReport(report({ chip: { family: 'Apple', tier: '' } }), NOW).ok);
  assert.ok(!validateReport(report({ chip: 'M3 Pro' }), NOW).ok);
  assert.ok(!validateReport(report({ chip: { family: 'Intel', tier: '' } }), NOW).ok);
  assert.ok(!validateReport(report({ chip: { family: 'M3', tier: 'Pro', serial: 'x' } }), NOW).ok);
});

await test('report clamps implausible values', () => {
  const v = validateReport(report({ days: [{ day: '2026-12-18', words: 9e6, minutesSaved: 1e6 }], wpm: 9000, streak: 99999 }), NOW).value;
  assert.equal(v.days[0].words, LIMITS.maxWordsPerDay);
  assert.equal(v.days[0].minutes, LIMITS.maxMinutesPerDay);
  assert.equal(validateReport(report({ days: [{ day: '2026-12-18', words: 100, minutesSaved: 50 }] }), NOW).value.days[0].minutes, 5);
  assert.equal(validateReport(report({ days: [{ day: '2026-12-18', words: 100 }] }), NOW).value.days[0].minutes, null, 'older apps leave minutes alone');
  assert.equal(v.wpm, LIMITS.maxWPM);
  assert.equal(v.streak, LIMITS.maxStreak);
});

await test('usage payload: full tree passes, unknown keys rejected at every level', () => {
  assert.ok(validateUsage(usage(), NOW).ok, validateUsage(usage(), NOW).error);
  assert.ok(!validateUsage({ ...usage(), installId: ID }, NOW).ok);
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { displayName: 'x' })]), NOW).ok);
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { env: { ...usageDay().env, hostname: 'x' } })]), NOW).ok);
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { usage: { ...usageDay().usage, text: 'hi' } })]), NOW).ok);
  const errors = { stt: 0, llm: 0, insert: 0, modelDownload: 0, network: 1 };
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { outcomes: { ...usageDay().outcomes, errors } })]), NOW).ok);
});

await test('usage payload: strings only from fixed lists', () => {
  const withEnv = (e) => usage([usageDay('2026-12-17', { env: { ...usageDay().env, ...e } })]);
  assert.ok(!validateUsage(withEnv({ chip: 'M4 Pro' }), NOW).ok, 'chip is an object');
  assert.ok(!validateUsage(withEnv({ chip: { family: 'Sam\'s MacBook', tier: '' } }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ chip: { family: 'M4', tier: 'Turbo' } }), NOW).ok);
  assert.ok(validateUsage(withEnv({ chip: { family: 'Apple', tier: '' } }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ memoryGB: 24 }), NOW).ok, 'memory is a class string');
  assert.ok(!validateUsage(withEnv({ memoryGB: '12' }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ macOS: 15 }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ appVersion: '1.2.0-beta' }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ daysSinceInstall: '365+' }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ language: 'english please' }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ language: 'eng' }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ cleanupLevel: 'extreme' }), NOW).ok);
  assert.ok(!validateUsage(withEnv({ sizes: { snippets: '12' } }), NOW).ok);
  const withModes = (modes) => usage([usageDay('2026-12-17', { usage: { ...usageDay().usage, modes } })]);
  assert.ok(!validateUsage(withModes({ 'client acme': 3 }), NOW).ok, 'custom mode names must arrive as "custom"');
  assert.ok(validateUsage(withModes({ custom: 3 }), NOW).ok);
  const withImports = (importedFrom) => usage([usageDay('2026-12-17', { features: { importedFrom } })]);
  assert.ok(!validateUsage(withImports({ 'my-notes-app': 1 }), NOW).ok);
});

await test('usage payload: numbers capped, bad types and days rejected', () => {
  const v = validateUsage(usage([usageDay('2026-12-17', { usage: { dictations: 5, words: 9e6, minutesSaved: 1e6, tokens: 9e9, cloudCostUSD: 1e6, wpm: 999 } })]), NOW);
  assert.ok(v.ok, v.error);
  const u = v.value.days[0].data.usage;
  assert.equal(u.words, LIMITS.maxWordsPerDay);
  assert.ok(u.minutesSaved <= u.words / LIMITS.slowestTypingWPM);
  assert.ok(u.tokens <= u.words * LIMITS.maxTokensPerWord + u.dictations);
  assert.ok(u.cloudCostUSD <= (u.tokens / 1e6) * LIMITS.cloudPricePerMTokens + 1e-9);
  assert.equal(u.wpm, LIMITS.maxWPM);
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { usage: { words: -1 } })]), NOW).ok);
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { usage: { words: '10' } })]), NOW).ok);
  assert.ok(!validateUsage(usage([usageDay('2026-12-17', { usage: { audioSeconds: 1.5 } })]), NOW).ok, 'audioSeconds is whole');
  assert.ok(validateUsage(usage([usageDay('2026-12-17', { usage: { dictations: 1, languages: {} } })]), NOW).ok);
  assert.ok(!validateUsage(usage([usageDay('2026-11-01')]), NOW).ok);
  assert.ok(!validateUsage(usage([usageDay(), usageDay()]), NOW).ok);
  assert.ok(validateUsage(usage([{ day: '2026-12-18', usage: { dictations: 0 } }]), NOW).ok, 'sections may be missing');
});

await test('subscription months: shared fixture', () => {
  const got = paidMonths(subscription.days.map(([day, words]) => ({ day, words })));
  assert.deepEqual(got, subscription.months);
  assert.equal(dayString(weekStart(parseDay('2026-12-20'))), '2026-12-14');
  assert.equal(dayString(weekStart(parseDay('2026-12-14'))), '2026-12-14');
});

await test('range and sort rules', () => {
  for (const r of ['today', 'week', 'month', 'all']) assert.ok(validateBoardQuery(r, 'words').ok, r);
  for (const r of ['month', 'all']) for (const s of ['wpm', 'streak']) assert.ok(validateBoardQuery(r, s).ok, `${r}/${s}`);
  for (const r of ['today', 'week', 'month', 'all']) assert.ok(validateBoardQuery(r, 'time').ok, `${r}/time`);
  for (const r of ['today', 'week']) for (const s of ['wpm', 'streak']) assert.ok(!validateBoardQuery(r, s).ok, `${r}/${s}`);
  for (const s of ['words', 'time', 'wpm', 'streak']) assert.ok(validateBoardQuery('year', s).ok, `year/${s}`);
  assert.ok(!validateBoardQuery('decade', 'words').ok);
  assert.ok(!validateBoardQuery('all', 'speed').ok);
  assert.deepEqual(validateBoardQuery(null, null), { ok: true, range: 'week', sort: 'words', chip: null, tier: null });
  assert.deepEqual(validateBoardQuery('all', 'wpm', 'M3', 'Pro'), { ok: true, range: 'all', sort: 'wpm', chip: 'M3', tier: 'Pro' });
  assert.equal(validateBoardQuery('all', 'words', 'M3', 'base').tier, '');
  assert.ok(!validateBoardQuery('all', 'words', 'M10').ok);
  assert.ok(!validateBoardQuery('all', 'words', 'Intel').ok);
  assert.ok(!validateBoardQuery('all', 'words', null, 'Pro').ok, 'tier needs a chip');
  assert.ok(!validateBoardQuery('all', 'words', 'M3', 'Turbo').ok);
});

await test('range starts, multi-Mac streaks and link code format', () => {
  assert.deepEqual(['today', 'week', 'month', 'year', 'all'].map((r) => rangeStart(r, '2026-03-05')),
    ['2026-03-05', '2026-02-27', '2026-02-04', '2026-01-01', null]);
  const n = parseDay('2026-12-28');
  assert.equal(streakFromDays(new Set([n, n - 1, n - 2, n - 4]), n), 3);
  assert.equal(streakFromDays(new Set([n - 1, n - 2]), n), 2, 'today not dictated yet');
  assert.equal(streakFromDays(new Set([n - 2]), n), 0);
  assert.equal(normalizeLinkCode(' k7p2-xq9m '), 'K7P2XQ9M');
  for (const bad of ['K7P2-XQ9', 'K7P2-XQ9M1', 'O7P2-XQ9M', 'I7P2-XQ9M', 'L7P2-XQ9M', '07P2-XQ9M', 17, null]) {
    assert.equal(normalizeLinkCode(bad), null, String(bad));
  }
  assert.equal(formatLinkCode('K7P2XQ9M'), 'K7P2-XQ9M');
});

await test('competition ranks and top percent', () => {
  const r = withRanks([{ v: 9 }, { v: 7 }, { v: 7 }, { v: 3 }], 'v').map((x) => x.rank);
  assert.deepEqual(r, [1, 2, 2, 4]);
  assert.equal(topPercent(1, 1000), 1);
  assert.equal(topPercent(95, 1000), 10);
  assert.equal(topPercent(null, 10), null);
});

// Names

await test('name format rules', () => {
  for (const [name, code] of cases.format) {
    const f = checkNameFormat(name);
    assert.equal(f.ok ? 'ok' : f.code, code, `format case ${JSON.stringify(name)}`);
  }
});

await test('uniqueness ignores case and dashes only', () => {
  for (const [a, b] of cases.sameName) assert.equal(nameKey(a), nameKey(b));
  for (const [a, b] of cases.differentName) assert.notEqual(nameKey(a), nameKey(b));
});

await test('filter blocks every disguised case', () => {
  const missed = cases.blocked.filter((n) => !isOffensiveName(n));
  assert.equal(missed.length, 0, `${missed.length} blocked case(s) passed`);
});

await test('filter lets ordinary names through', () => {
  const wrong = cases.allowed.filter((n) => !validateName(n).ok);
  assert.equal(wrong.length, 0, `${wrong.length} allowed case(s) rejected: ${wrong.join(', ')}`);
});

await test('rejections never say which word matched', () => {
  const v = validateName('Big-Fuck-Guy');
  assert.equal(v.code, 'blocked');
  assert.equal(v.error, "That name isn't allowed. Please choose another.");
});

await test('camelCase and separators split into words', () => {
  assert.deepEqual(splitWords('xXBigOwl-1'), ['x', 'X', 'Big', 'Owl', '1']);
  assert.deepEqual(splitWords('NightOwl'), ['Night', 'Owl']);
  assert.deepEqual(splitWords('HTTPServer'), ['HTTP', 'Server']);
});

await test('name candidates are valid and fit', () => {
  const c = nameCandidates('Night-Owl', 3).map((x) => x.name);
  assert.deepEqual(c, ['Night-Owl-2', 'Night-Owl-3', 'Night-Owl-4']);
  const long = nameCandidates('A'.repeat(24), 1)[0].name;
  assert.equal(long.length, 24);
  assert.ok(long.endsWith('-2'));
});

await test('scorecard badge text and color', () => {
  assert.deepEqual(scorecardBadge(7.1), { schemaVersion: 1, label: 'openssf scorecard', message: '7.1', color: 'green', cacheSeconds: 900 });
  assert.equal(scorecardBadge(10).message, '10.0');
  assert.equal(scorecardBadge(5).color, 'yellowgreen');
  assert.equal(scorecardBadge(3.8).color, 'orange');
  assert.equal(scorecardBadge(1).color, 'red');
  for (const bad of [null, undefined, NaN, -1, 11, '7']) assert.equal(scorecardBadge(bad).message, 'see report');
});

// End to end against an in-memory database

let sqlite = null;
try {
  sqlite = await import('node:sqlite');
} catch {
  console.log('node:sqlite not available; skipping end-to-end tests');
}

if (sqlite) {
  const worker = (await import('./src/worker.mjs')).default;

  // Just enough of the D1 API for the Worker.
  function fakeD1() {
    const db = new sqlite.DatabaseSync(':memory:');
    db.exec(readFileSync(join(here, 'schema.sql'), 'utf8'));
    const stmt = (sql, args = []) => ({
      sql, args,
      bind: (...a) => stmt(sql, a),
      first: async () => db.prepare(sql).get(...args) ?? null,
      all: async () => ({ results: db.prepare(sql).all(...args) }),
      run: async () => ({ meta: { changes: db.prepare(sql).run(...args).changes } }),
    });
    return {
      raw: db,
      prepare: (sql) => stmt(sql),
      batch: async (list) => {
        db.exec('BEGIN');
        try {
          const out = list.map((s) => ({ meta: { changes: db.prepare(s.sql).run(...s.args).changes } }));
          db.exec('COMMIT');
          return out;
        } catch (e) {
          db.exec('ROLLBACK');
          throw e;
        }
      },
    };
  }

  const TOKEN = 'test-token-0123456789abcdef0123456789abcdef';
  const realNow = Date.now;
  const env = { DB: fakeD1(), ADMIN_TOKEN: TOKEN };
  let clock = NOW;
  Date.now = () => clock;
  const hour = 3600 * 1000;
  const q = (sql, ...a) => env.DB.raw.prepare(sql).get(...a);

  const call = (method, path, payload, headers = {}) => worker.fetch(new Request(`https://example.test${path}`, {
    method,
    headers: payload === undefined ? headers : { 'content-type': 'application/json', ...headers },
    body: payload === undefined ? undefined : JSON.stringify(payload),
  }), env, { waitUntil() {} });
  const fresh = (path) => call('GET', `${path}${path.includes('?') ? '&' : '?'}`); // public GETs are cached per isolate

  await test('join takes a name; report before joining is refused', async () => {
    assert.equal((await call('POST', '/v1/report', report({ installId: ID2, displayName: undefined }))).status, 404);
    const res = await call('POST', '/v1/name', { installId: ID, displayName: 'Night-Owl' });
    assert.equal(res.status, 200);
  });

  await test('taken names come back with a free suggestion', async () => {
    const res = await call('POST', '/v1/name', { installId: ID2, displayName: 'night-owl' });
    assert.equal(res.status, 409);
    const body = await res.json();
    assert.equal(body.code, 'taken');
    assert.equal(body.suggestion, 'night-owl-2');
    assert.equal((await call('POST', '/v1/name', { installId: ID2, displayName: 'N1ght-Owl' })).status, 200);
  });

  await test('name check: available, taken with suggestion, blocked', async () => {
    const free = await (await call('GET', '/v1/name/check?name=Early-Bird')).json();
    assert.equal(free.available, true);
    const taken = await (await call('GET', '/v1/name/check?name=NIGHTOWL')).json();
    assert.deepEqual([taken.available, taken.code, taken.suggestion], [false, 'taken', 'NIGHTOWL-2']);
    const blocked = await (await call('GET', '/v1/name/check?name=B1tch')).json();
    assert.deepEqual([blocked.available, blocked.code], [false, 'blocked']);
    const res = await call('GET', '/v1/name/check?name=x');
    assert.equal((await res.json()).code, 'length');
    assert.equal(res.headers.get('access-control-allow-origin'), null);
  });

  await test('offensive and malformed names are refused with a generic message', async () => {
    const id = 'cccccccc-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    const res = await call('POST', '/v1/name', { installId: id, displayName: 'Sh1t-Head' });
    assert.equal(res.status, 422);
    assert.equal((await res.json()).error, "That name isn't allowed. Please choose another.");
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'Night Owl' })).status, 422);
  });

  await test('report stores days and the all-time total', async () => {
    const res = await call('POST', '/v1/report', report());
    assert.equal(res.status, 200);
    const row = q('SELECT * FROM installs WHERE install_id = ?', ID);
    assert.equal(row.total_words, 1200);
    assert.equal(row.wpm, 142);
    assert.equal(row.local_today, '2026-12-18');
  });

  await test('one report a minute, with the wait in the reply', async () => {
    clock += 30 * 1000;
    const res = await call('POST', '/v1/report', report());
    assert.equal(res.status, 429);
    assert.equal((await res.json()).retryAfter, 30);
    assert.equal(res.headers.get('retry-after'), '30');
  });

  await test('re-sending absolute day values replaces them and keeps the total right', async () => {
    clock += hour;
    // Same days again, today grew from 300 to 450.
    const res = await call('POST', '/v1/report', report({ days: [{ day: '2026-12-17', words: 900 }, { day: '2026-12-18', words: 450 }] }));
    assert.equal(res.status, 200);
    assert.equal(q('SELECT total_words FROM installs WHERE install_id = ?', ID).total_words, 1350);
    assert.equal(q("SELECT words FROM daily WHERE install_id = ? AND day = '2026-12-18'", ID).words, 450);
    clock += hour;
    await call('POST', '/v1/report', report({ days: [{ day: '2026-12-18', words: 450 }] }));
    assert.equal(q('SELECT total_words FROM installs WHERE install_id = ?', ID).total_words, 1350, 'double send inflated the total');
  });

  await test('second install reports', async () => {
    clock += hour;
    const res = await call('POST', '/v1/report', report({ installId: ID2, displayName: 'N1ght-Owl', days: [{ day: '2026-11-20', words: 5000 }, { day: '2026-12-18', words: 100 }], wpm: 180, streak: 40 }));
    assert.equal(res.status, 200);
  });

  await test('boards: ranges, sorts, totals, ranks', async () => {
    const today = await (await fresh('/v1/leaderboard?range=today&sort=words&a=1')).json();
    assert.deepEqual(today.entries.map((e) => [e.rank, e.name, e.words]), [[1, 'Night-Owl', 450], [2, 'N1ght-Owl', 100]]);
    assert.equal(today.total, 2);

    const all = await (await fresh('/v1/leaderboard?range=all&sort=words')).json();
    assert.equal(all.entries[0].name, 'N1ght-Owl');

    const speed = await (await fresh('/v1/leaderboard?range=all&sort=wpm')).json();
    assert.deepEqual(speed.entries.map((e) => e.wpm), [180, 142]);

    const res = await call('GET', '/v1/leaderboard?range=week&sort=wpm');
    assert.equal(res.status, 400);
    assert.equal((await call('GET', '/v1/leaderboard?range=today&sort=streak')).status, 400);
    assert.equal(all.entries.some((e) => 'install_id' in e), false);
    assert.equal(JSON.stringify(all).includes(ID), false);
  });

  await test('chip badges, chip filter and ranks within the filter', async () => {
    const a = 'f0000000-bbbb-4ccc-8ddd-000000000001';
    const b = 'f0000000-bbbb-4ccc-8ddd-000000000002';
    const c = 'f0000000-bbbb-4ccc-8ddd-000000000003';
    for (const [id, name, chip, words] of [[a, 'Chip-A', { family: 'M3', tier: 'Pro' }, 900], [b, 'Chip-B', { family: 'M3', tier: '' }, 800], [c, 'Chip-C', null, 990]]) {
      assert.equal((await call('POST', '/v1/name', { installId: id, displayName: name })).status, 200);
      const body = report({ installId: id, displayName: name, days: [{ day: '2026-12-18', words }] });
      if (chip) body.chip = chip;
      assert.equal((await call('POST', '/v1/report', body)).status, 200);
    }
    // A fresh module instance, since this board is already in the per-isolate cache.
    const uncached = (await import(`./src/worker.mjs?chips=${Date.now()}`)).default;
    const all = await (await uncached.fetch(new Request('https://example.test/v1/leaderboard?range=today&sort=words'), env, {})).json();
    const byName = Object.fromEntries(all.entries.map((e) => [e.name, e]));
    assert.deepEqual(byName['Chip-A'].chip, { family: 'M3', tier: 'Pro' });
    assert.equal(byName['Chip-C'].chip, null, 'hidden chip shows no badge');
    assert.deepEqual(all.chips, [{ family: 'M3', tiers: ['', 'Pro'] }]);

    const m3 = await (await call('GET', '/v1/leaderboard?range=today&sort=words&chip=M3')).json();
    assert.deepEqual(m3.entries.map((e) => [e.rank, e.name]), [[1, 'Chip-A'], [2, 'Chip-B']]);
    assert.equal(m3.total, 2);
    const pro = await (await call('GET', '/v1/leaderboard?range=today&sort=words&chip=M3&tier=Pro')).json();
    assert.deepEqual(pro.entries.map((e) => e.name), ['Chip-A']);
    const base = await (await call('GET', '/v1/leaderboard?range=today&sort=words&chip=M3&tier=base')).json();
    assert.deepEqual(base.entries.map((e) => [e.rank, e.name]), [[1, 'Chip-B']]);
    const mine = await (await call('GET', `/v1/me?installId=${b}&range=today&sort=words&chip=M3`)).json();
    assert.deepEqual([mine.rank, mine.total, mine.chip.family], [2, 2, 'M3']);
    assert.equal((await call('GET', '/v1/leaderboard?range=today&chip=Intel')).status, 400);

    // Turning the chip off: the next report carries none, and the badge goes.
    clock += hour;
    await call('POST', '/v1/report', report({ installId: a, displayName: 'Chip-A', days: [{ day: '2026-12-18', words: 900 }] }));
    assert.equal(q('SELECT chip_family FROM installs WHERE install_id = ?', a).chip_family, null);
    for (const id of [a, b, c]) await call('DELETE', '/v1/me', { installId: id });
  });

  await test('public board is cached and open to any origin; /v1/me is neither', async () => {
    const res = await call('GET', '/v1/leaderboard?range=month&sort=streak');
    assert.equal(res.headers.get('access-control-allow-origin'), '*');
    assert.match(res.headers.get('cache-control'), /max-age=300/);
    const mine = await call('GET', `/v1/me?installId=${ID}&range=all&sort=words`);
    assert.equal(mine.headers.get('access-control-allow-origin'), null);
    assert.equal(mine.headers.get('cache-control'), 'no-store');
  });

  await test('/v1/me gives your rank and speed percentile', async () => {
    const m = await (await call('GET', `/v1/me?installId=${ID}&range=all&sort=words`)).json();
    assert.equal(m.name, 'Night-Owl');
    assert.equal(m.rank, 2);
    assert.equal(m.total, 2);
    assert.equal(m.wpmTopPercent, 100);
    const other = await (await call('GET', `/v1/me?installId=${ID2}&range=all&sort=wpm`)).json();
    assert.equal(other.rank, 1);
    assert.equal(other.wpmTopPercent, 50);
    assert.equal((await call('GET', `/v1/me?installId=${ID}&range=week&sort=wpm`)).status, 400);
  });

  await test('preflight: open for the public board only', async () => {
    assert.equal((await call('OPTIONS', '/v1/leaderboard')).headers.get('access-control-allow-origin'), '*');
    assert.equal((await call('OPTIONS', '/v1/report')).headers.get('access-control-allow-origin'), null);
    assert.equal((await call('OPTIONS', '/v1/usage')).headers.get('access-control-allow-origin'), null);
  });

  await test('bad content type, oversized and malformed bodies are refused', async () => {
    const r1 = await worker.fetch(new Request('https://example.test/v1/report', {
      method: 'POST', headers: { 'content-type': 'text/plain' }, body: '{}',
    }), env, {});
    assert.equal(r1.status, 415);
    assert.equal((await call('POST', '/v1/report', { ...report(), pad: 'x'.repeat(70000) })).status, 413);
    const r3 = await worker.fetch(new Request('https://example.test/v1/report', {
      method: 'POST', headers: { 'content-type': 'application/json' }, body: '{nope',
    }), env, {});
    assert.equal(r3.status, 400);
  });

  await test('usage stats: stored separately, replaced per day, deletable', async () => {
    assert.equal((await call('POST', '/v1/usage', usage([usageDay('2026-12-17'), usageDay('2026-12-18', { usage: { dictations: 2, words: 50 } })]))).status, 200);
    clock += hour;
    // Same day again with a bigger count: replaced, not added.
    assert.equal((await call('POST', '/v1/usage', usage([usageDay('2026-12-18', { usage: { dictations: 5, words: 300, wpm: 160 } })]))).status, 200);
    const row = q('SELECT * FROM usage_installs WHERE usage_id = ?', UID);
    assert.equal(row.words, 1500);
    assert.equal(row.dictations, 45);
    assert.equal(row.wpm, 160);
    assert.equal(q("SELECT words FROM usage_day_totals WHERE day = '2026-12-18'").words, 300);
    assert.equal(q('SELECT COUNT(*) AS n FROM installs WHERE install_id = ?', UID).n, 0);
    const stored = JSON.parse(q("SELECT payload FROM usage_daily WHERE usage_id = ? AND day = '2026-12-17'", UID).payload);
    assert.deepEqual(stored.env.chip, { family: 'M4', tier: 'Pro' });

    assert.equal((await call('DELETE', '/v1/usage', { usageId: UID })).status, 200);
    for (const t of ['usage_installs', 'usage_daily', 'usage_paid_months']) {
      assert.equal(q(`SELECT COUNT(*) AS n FROM ${t} WHERE usage_id = ?`, UID).n, 0, t);
    }
    assert.equal(q("SELECT words FROM usage_day_totals WHERE day = '2026-12-18'").words, 0);
    assert.equal(q("SELECT active FROM usage_day_totals WHERE day = '2026-12-17'").active, 0);
  });

  await test('subscription months are stored per usage ID and kept', async () => {
    const id = '22222222-2222-4333-8444-555555555555';
    clock += hour;
    // 12-14..12-20 week: 2,500 words, Sunday in December.
    await call('POST', '/v1/usage', usage([usageDay('2026-12-14', { usage: { dictations: 9, words: 2500 } })], id));
    assert.deepEqual(env.DB.raw.prepare('SELECT month FROM usage_paid_months WHERE usage_id = ?').all(id).map((r) => r.month), ['2026-12']);
    clock += hour;
    // Lowering that day later doesn't take the month away.
    await call('POST', '/v1/usage', usage([usageDay('2026-12-14', { usage: { dictations: 1, words: 10 } })], id));
    assert.equal(q('SELECT COUNT(*) AS n FROM usage_paid_months WHERE usage_id = ?', id).n, 1);
    await call('DELETE', '/v1/usage', { usageId: id });
  });

  await test('/v1/platform stays empty below the minimum, then reports totals', async () => {
    const empty = await (await call('GET', '/v1/platform')).json();
    assert.deepEqual(Object.keys(empty).sort(), ['ready', 'updatedAt']);
    assert.equal(empty.ready, false);

    for (let i = 0; i < LIMITS.platformMinPeople; i++) {
      const id = `33333333-2222-4333-8444-${String(i).padStart(12, '0')}`;
      await call('POST', '/v1/usage', usage([usageDay('2026-12-17'), usageDay('2026-12-18', { usage: { dictations: 3, words: 100, minutesSaved: 2, tokens: 150, cloudCostUSD: 0.0045, wpm: 140 } })], id));
    }
    const res = await worker.fetch(new Request('https://example.test/v1/platform?bust=1'), env, {});
    // The per-isolate cache still holds the empty answer; check the uncached shape through a fresh module.
    const fresh = (await import(`./src/worker.mjs?fresh=${Date.now()}`)).default;
    const p = await (await fresh.fetch(new Request('https://example.test/v1/platform'), env, {})).json();
    assert.equal(res.headers.get('access-control-allow-origin'), '*');
    assert.match(res.headers.get('cache-control'), /max-age=300/);
    assert.deepEqual(Object.keys(p).sort(), ['averageWpm', 'cloudCostSavedUSDAllTime', 'minutesSavedAllTime',
      'minutesSavedThisWeek', 'minutesSavedToday', 'peopleActive30d', 'ready', 'subscriptionSavedUSDAllTime',
      'tokensAllTime', 'updatedAt', 'wordsAllTime', 'wordsThisWeek', 'wordsToday']);
    assert.equal(p.ready, true);
    assert.equal(p.wordsToday, 1000);
    assert.equal(p.wordsThisWeek, 13000);
    assert.equal(p.wordsAllTime, 13000);
    assert.equal(p.averageWpm, 140);
    assert.equal(p.peopleActive30d, 10);
    assert.equal(p.subscriptionSavedUSDAllTime, 0);
  });

  await test('admin endpoints reject a missing or wrong token', async () => {
    assert.equal((await call('GET', '/v1/admin/usage')).status, 401);
    assert.equal((await call('GET', '/v1/admin/usage', undefined, { authorization: 'Bearer wrong' })).status, 401);
    assert.equal((await call('GET', '/v1/admin/usage', undefined, { authorization: TOKEN })).status, 401);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'ban', name: 'Night-Owl' })).status, 401);
    const noToken = { DB: env.DB };
    const res = await worker.fetch(new Request('https://example.test/v1/admin/usage', { headers: { authorization: 'Bearer x' } }), noToken, {});
    assert.equal(res.status, 404, 'admin endpoints must not exist without ADMIN_TOKEN');
  });

  await test('admin usage summary has every panel', async () => {
    const res = await call('GET', '/v1/admin/usage', undefined, { authorization: `Bearer ${TOKEN}` });
    assert.equal(res.status, 200);
    assert.equal(res.headers.get('cache-control'), 'no-store');
    const s = await res.json();
    assert.deepEqual(Object.keys(s).sort(), ['engagement', 'environment', 'features', 'generatedAt', 'growth', 'quality']);
    assert.equal(s.growth.activeNow.daily, 10);
    assert.equal(s.growth.dailyActive.length, 90);
    assert.deepEqual(s.environment.chip, [{ value: 'M4 Pro', count: 10 }]);
    assert.ok(s.features.perFeature.find((f) => f.feature === 'emailFormat').adoptionPct === 100);
    assert.deepEqual(s.engagement.modes.map((m) => m.value), ['default', 'email', 'custom']);
  });

  await test('creator badge: owner-only, fixed value, shown on the board and in /v1/me', async () => {
    const auth = { authorization: `Bearer ${TOKEN}` };
    const id = 'b0000000-bbbb-4ccc-8ddd-000000000001';
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'Badge-Holder' })).status, 200);
    clock += hour;
    assert.equal((await call('POST', '/v1/report', report({ installId: id, displayName: 'Badge-Holder', days: [{ day: '2026-12-18', words: 777 }] }))).status, 200);

    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'Badge-Holder', badge: 'creator' })).status, 401);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'Badge-Holder', badge: 'creator' }, { authorization: 'Bearer nope' })).status, 401);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'Badge-Holder', badge: 'owner' }, auth)).status, 400);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'Badge-Holder', badge: 'Creator' }, auth)).status, 400);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'Badge-Holder' }, auth)).status, 400, 'badge must be given');
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'Nobody-Here', badge: 'creator' }, auth)).status, 404);
    const set = await call('POST', '/v1/admin/moderate', { action: 'badge', name: 'badge-holder', badge: 'creator' }, auth);
    assert.equal(set.status, 200);
    assert.equal((await set.json()).installId, id);

    const board = await (await call('GET', '/v1/leaderboard?range=all&sort=words&chip=M9')).json(); // fresh cache key
    assert.equal(board.entries.length, 0);
    const uncached = (await import(`./src/worker.mjs?badge=${Date.now()}`)).default;
    const all = await (await uncached.fetch(new Request('https://example.test/v1/leaderboard?range=all&sort=words'), env, {})).json();
    const mine = all.entries.find((e) => e.name === 'Badge-Holder');
    assert.equal(mine.badge, 'creator');
    assert.ok(all.entries.filter((e) => e.name !== 'Badge-Holder').every((e) => !('badge' in e)), 'no badge key unless set');
    const me = await (await call('GET', `/v1/me?installId=${id}&range=all&sort=words`)).json();
    assert.equal(me.badge, 'creator');

    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'badge', installId: id, badge: null }, auth)).status, 200);
    const cleared = await (await call('GET', `/v1/me?installId=${id}&range=all&sort=words`)).json();
    assert.equal('badge' in cleared, false);
    await call('DELETE', '/v1/me', { installId: id });
  });

  await test('migration 0002 adds the badge column to an older database', () => {
    const old = new sqlite.DatabaseSync(':memory:');
    old.exec(readFileSync(join(here, 'schema.sql'), 'utf8').replace(/^\s*badge\s+TEXT,.*$/m, ''));
    assert.equal(old.prepare('PRAGMA table_info(installs)').all().some((c) => c.name === 'badge'), false);
    old.exec(readFileSync(join(here, 'migrations', '0002_badge.sql'), 'utf8'));
    assert.equal(old.prepare('PRAGMA table_info(installs)').all().some((c) => c.name === 'badge'), true);
  });

  await test('admin moderation: remove a name, ban, and banned installs stay off', async () => {
    const auth = { authorization: `Bearer ${TOKEN}` };
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'ban', name: 'n1ght-owl' }, auth)).status, 200);
    assert.equal(q('SELECT banned, name FROM installs WHERE install_id = ?', ID2).banned, 1);
    assert.equal((await call('POST', '/v1/name', { installId: ID2, displayName: 'Fresh-Start' })).status, 403);
    clock += hour;
    assert.equal((await call('POST', '/v1/report', report({ installId: ID2 }))).status, 403);
    // Leaving doesn't lift a ban.
    await call('DELETE', '/v1/me', { installId: ID2 });
    assert.equal((await call('POST', '/v1/name', { installId: ID2, displayName: 'Fresh-Start' })).status, 403);

    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'remove-name', installId: ID }, auth)).status, 200);
    const m = await (await call('GET', `/v1/me?installId=${ID}&range=all&sort=words`)).json();
    assert.equal(m.name, null);
    assert.equal(m.rank, null);
  });

  await test('leaving deletes the leaderboard rows', async () => {
    assert.equal((await call('DELETE', '/v1/me', { installId: ID })).status, 200);
    assert.equal(q('SELECT COUNT(*) AS n FROM installs WHERE install_id = ?', ID).n, 0);
    assert.equal(q('SELECT COUNT(*) AS n FROM daily WHERE install_id = ?', ID).n, 0);
  });

  await test('names held by installs that never reported expire', async () => {
    const squatter = 'dddddddd-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    assert.equal((await call('POST', '/v1/name', { installId: squatter, displayName: 'Squatter' })).status, 200);
    clock += (LIMITS.unreportedTTLDays + 1) * 86400000;
    const late = 'eeeeeeee-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    assert.equal((await call('POST', '/v1/name', { installId: late, displayName: 'Squatter' })).status, 200);
  });

  // History: a two-year fixture, sent in backfill batches like the app does.
  const twoYears = (fromDay, toDay, words = 300, minutesSaved = 4) => {
    const out = [];
    for (let n = parseDay(fromDay); n <= parseDay(toDay); n++) out.push({ day: dayString(n), words, minutesSaved });
    return out;
  };
  async function backfill(id, name, days) {
    for (let i = 0; i < days.length; i += LIMITS.maxDaysPerReport) {
      const batch = days.slice(i, i + LIMITS.maxDaysPerReport);
      const last = i + LIMITS.maxDaysPerReport >= days.length;
      const res = await call('POST', '/v1/report', report({ installId: id, displayName: name, days: batch, backfill: true, ...(last ? { backfillComplete: true } : {}) }));
      assert.equal(res.status, 200, `batch ${i}`);
    }
  }
  const sum = (rows) => rows.reduce((a, r) => a + r.words, 0);

  await test('default: keeps the 30 days before joining and everything after, drops older', async () => {
    const id = 'aaaa0000-bbbb-4ccc-8ddd-000000000001';
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'Window-Test' })).status, 200);
    const joinedDay = q('SELECT created_day FROM installs WHERE install_id = ?', id).created_day;
    const join = parseDay(joinedDay);
    const today = dayString(Math.floor(clock / 86400000));
    const days = twoYears(dayString(join - 730), today);
    await backfill(id, 'Window-Test', days);
    const rows = env.DB.raw.prepare('SELECT day, words FROM daily WHERE install_id = ? ORDER BY day').all(id);
    assert.equal(rows[0].day, dayString(join - LIMITS.joinWindowDays), 'first kept day is 30 days before joining');
    assert.equal(rows.length, days.filter((d) => parseDay(d.day) >= join - 30).length);
    const inst = q('SELECT total_words, total_minutes FROM installs WHERE install_id = ?', id);
    assert.equal(inst.total_words, sum(rows));
    assert.equal(inst.total_minutes, rows.length * 4);
    const me = await (await call('GET', `/v1/me?installId=${id}&range=all&sort=words`)).json();
    assert.deepEqual([me.historyImport, me.historyComplete], [false, false]);
  });

  await test('history import: a two-year history backfills fully, re-sending never double-counts', async () => {
    const auth = { authorization: `Bearer ${TOKEN}` };
    const id = 'aaaa0000-bbbb-4ccc-8ddd-000000000002';
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'History-Test' })).status, 200);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'history', name: 'History-Test', allow: 'yes' }, auth)).status, 400);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'history', name: 'History-Test', allow: true })).status, 401);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'history', name: 'History-Test', allow: true }, auth)).status, 200);
    let me = await (await call('GET', `/v1/me?installId=${id}&range=all&sort=words`)).json();
    assert.deepEqual([me.historyImport, me.historyComplete], [true, false], 'the app sees it should re-send');

    const today = dayString(Math.floor(clock / 86400000));
    const days = twoYears(dayString(parseDay(today) - 730), today);
    // A fake day inside the history is still clamped.
    days[5] = { day: days[5].day, words: 9e6, minutesSaved: 9e6 };
    await backfill(id, 'History-Test', days);
    const rows = env.DB.raw.prepare('SELECT words, minutes_saved FROM daily WHERE install_id = ?').all(id);
    assert.equal(rows.length, days.length, 'every day kept');
    const expected = (days.length - 1) * 300 + LIMITS.maxWordsPerDay;
    assert.equal(q('SELECT total_words FROM installs WHERE install_id = ?', id).total_words, expected);
    assert.equal(sum(rows), expected);
    me = await (await call('GET', `/v1/me?installId=${id}&range=all&sort=words`)).json();
    assert.equal(me.historyComplete, true);

    // The whole history again: replaced, not added.
    await backfill(id, 'History-Test', days);
    assert.equal(q('SELECT total_words FROM installs WHERE install_id = ?', id).total_words, expected);

    // Revoking removes the days before the join window and their share of the totals.
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'history', installId: id, allow: false }, auth)).status, 200);
    const left = env.DB.raw.prepare('SELECT words FROM daily WHERE install_id = ?').all(id);
    assert.equal(q('SELECT total_words FROM installs WHERE install_id = ?', id).total_words, sum(left));
    assert.ok(left.length < rows.length);
  });

  await test('backfill batches skip the hourly limit up to a cap, and never move Today backwards', async () => {
    const id = 'aaaa0000-bbbb-4ccc-8ddd-000000000003';
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'Batch-Test' })).status, 200);
    const today = dayString(Math.floor(clock / 86400000));
    assert.equal((await call('POST', '/v1/report', report({ installId: id, displayName: 'Batch-Test', days: [{ day: today, words: 10 }] }))).status, 200);
    assert.equal((await call('POST', '/v1/report', report({ installId: id, displayName: 'Batch-Test', days: [{ day: today, words: 11 }] }))).status, 429);
    const old = dayString(parseDay(today) - 3);
    for (let i = 0; i < LIMITS.backfillPerHour; i++) {
      assert.equal((await call('POST', '/v1/report', report({ installId: id, displayName: 'Batch-Test', days: [{ day: old, words: 5 }], backfill: true }))).status, 200);
    }
    assert.equal((await call('POST', '/v1/report', report({ installId: id, displayName: 'Batch-Test', days: [{ day: old, words: 5 }], backfill: true }))).status, 429);
    assert.equal(q('SELECT local_today FROM installs WHERE install_id = ?', id).local_today, today);
  });

  await test('time saved: ranked for every range, shown on rows and in /v1/me', async () => {
    const uncached = (await import(`./src/worker.mjs?time=${Date.now()}`)).default;
    const get = async (path) => (await uncached.fetch(new Request(`https://example.test${path}`), env, {})).json();
    for (const range of ['today', 'week', 'month', 'all']) {
      const b = await get(`/v1/leaderboard?range=${range}&sort=time`);
      assert.ok(b.entries.length > 0, range);
      assert.ok(b.entries.every((e, i, a) => typeof e.minutesSaved === 'number' && (i === 0 || a[i - 1].minutesSaved >= e.minutesSaved)), range);
    }
    const me = await (await call('GET', '/v1/me?installId=aaaa0000-bbbb-4ccc-8ddd-000000000001&range=all&sort=time')).json();
    assert.ok(me.rank >= 1);
    assert.equal(typeof me.minutesSaved, 'number');
  });

  await test('migrations 0003 and 0004 bring an older database up to schema.sql', () => {
    const older = readFileSync(join(here, 'schema.sql'), 'utf8')
      .replace(/^\s*total_minutes .*$/m, '').replace(/^\s*minutes_saved REAL  NOT NULL DEFAULT 0,$/m, '')
      .replace(/^\s*(backfill_at|backfill_n|history_import|history_complete) .*$/gm, '');
    const db = new sqlite.DatabaseSync(':memory:');
    db.exec(older);
    const cols = (t) => db.prepare(`PRAGMA table_info(${t})`).all().map((c) => c.name);
    assert.equal(cols('installs').includes('total_minutes'), false);
    db.exec(readFileSync(join(here, 'migrations', '0003_minutes_saved.sql'), 'utf8'));
    db.exec(readFileSync(join(here, 'migrations', '0004_history.sql'), 'utf8'));
    const fresh = new sqlite.DatabaseSync(':memory:');
    fresh.exec(readFileSync(join(here, 'schema.sql'), 'utf8'));
    for (const t of ['installs', 'daily']) {
      assert.deepEqual(new Set(cols(t)), new Set(fresh.prepare(`PRAGMA table_info(${t})`).all().map((c) => c.name)), t);
    }
  });

  await test('scorecard badge and report keep the last good result when Scorecard is down', async () => {
    const realFetch = globalThis.fetch;
    const get = async (path) => {
      const w = (await import(`./src/worker.mjs?sc=${Math.random()}`)).default; // skip the per-isolate cache
      const res = await w.fetch(new Request(`https://example.test${path}`), env, { waitUntil() {} });
      assert.equal(res.status, 200);
      return res.json();
    };
    const api = (score, date = '2026-12-18T12:00:00Z') => async () => new Response(JSON.stringify({
      date, score, repo: { commit: 'abc1234' },
      checks: [{ name: 'License', score: 10, reason: 'license file detected', details: ['x'], documentation: { url: 'https://example.test/doc' } }],
    }), { status: 200 });
    try {
      globalThis.fetch = async () => new Response('{}', { status: 500 });
      assert.equal((await get('/v1/badge/scorecard')).message, 'see report');   // nothing stored yet
      assert.equal((await get('/v1/scorecard')).ok, false);
      globalThis.fetch = api(7.1);
      assert.equal((await get('/v1/badge/scorecard')).message, '7.1');
      globalThis.fetch = async () => new Response('not found', { status: 404 });
      assert.equal((await get('/v1/badge/scorecard')).message, '7.1');           // outage: last good score
      const r = await get('/v1/scorecard');
      assert.deepEqual([r.score, r.commit, r.checks[0].name, r.checks[0].url], [7.1, 'abc1234', 'License', 'https://example.test/doc']);
      assert.equal(r.checks[0].details, undefined);                              // trimmed
      globalThis.fetch = async () => { throw new Error('network'); };
      assert.equal((await get('/v1/scorecard')).score, 7.1);
      globalThis.fetch = api(7.6, '2026-12-18T13:00:00Z');
      assert.equal((await get('/v1/badge/scorecard')).message, '7.6');
      globalThis.fetch = api(7.1, '2026-12-18T12:00:00Z');                       // a stale copy of the older scan
      assert.equal((await get('/v1/badge/scorecard')).message, '7.6');
      env.DB.raw.prepare(`UPDATE meta SET value = '6.5' WHERE key = 'scorecard'`).run(); // a row from before reports were kept
      globalThis.fetch = async () => new Response('', { status: 404 });
      assert.equal((await get('/v1/badge/scorecard')).message, '6.5');
    } finally {
      globalThis.fetch = realFetch;
    }
  });

  await test('7-day window ends on the install\'s local date, so evenings west of UTC keep the oldest day', async () => {
    const saved = clock;
    // 2026-12-21 01:00 UTC is still 2026-12-20 in New York.
    clock = Date.UTC(2026, 11, 21, 1, 0, 0);
    const id = 'aaaa0000-bbbb-4ccc-8ddd-000000000009';
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'West-Coast' })).status, 200);
    const days = ['2026-12-13', '2026-12-14', '2026-12-17', '2026-12-20'].map((day) => ({ day, words: 100 }));
    assert.equal((await call('POST', '/v1/report', report({ installId: id, displayName: 'West-Coast', days }))).status, 200);
    const uncached = (await import(`./src/worker.mjs?evening=${Date.now()}`)).default;
    const me = async (range) => (await (await uncached.fetch(new Request(
      `https://example.test/v1/me?installId=${id}&range=${range}&sort=words`), env, {})).json()).words;
    assert.equal(await me('week'), 300, 'Dec 14..20 locally, not Dec 15..21 UTC');
    assert.equal(await me('month'), 400);
    // A stale local date falls back to the server's date.
    clock = Date.UTC(2026, 11, 26, 12, 0, 0);
    const later = (await import(`./src/worker.mjs?stale=${Date.now()}`)).default;
    const week = (await (await later.fetch(new Request(
      `https://example.test/v1/me?installId=${id}&range=week&sort=words`), env, {})).json()).words;
    assert.equal(week, 100, 'Dec 20..26 only');
    clock = saved;
  });

  // Several Macs on one entry

  const linkAuth = async (id) => (await call('POST', '/v1/link/code', { installId: id })).json();
  const uncachedWorker = async () => (await import(`./src/worker.mjs?e=${Math.random()}`)).default;
  const getJson = async (path) => {
    const w = await uncachedWorker();
    const res = await w.fetch(new Request(`https://example.test${path}`), env, {});
    return { status: res.status, body: await res.json() };
  };

  await test('a second Mac joins an entry with a one-time code; the board shows one combined row', async () => {
    clock = Date.UTC(2026, 11, 28, 15, 0, 0);
    const studio = 'bbbb0000-bbbb-4ccc-8ddd-000000000001';
    const air = 'bbbb0000-bbbb-4ccc-8ddd-000000000002';
    assert.equal((await call('POST', '/v1/name', { installId: studio, displayName: 'Two-Macs' })).status, 200);
    assert.equal((await call('POST', '/v1/report', report({ installId: studio, displayName: 'Two-Macs',
      days: [{ day: '2026-12-27', words: 1000, minutesSaved: 20 }, { day: '2026-12-28', words: 400, minutesSaved: 8 }], wpm: 150, streak: 2 }))).status, 200);

    const issued = await linkAuth(studio);
    assert.match(issued.code, /^[23456789A-HJKMNP-Z]{4}-[23456789A-HJKMNP-Z]{4}$/);
    assert.equal(issued.expiresIn, LIMITS.linkCodeTTLSec);
    assert.equal(q('SELECT COUNT(*) AS n FROM link_codes WHERE code_hash = ?', issued.code).n, 0, 'only a hash is stored');

    const res = await call('POST', '/v1/link', { installId: air, code: issued.code.toLowerCase().replace('-', ' ') });
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { ok: true, displayName: 'Two-Macs', macs: 2 });
    assert.equal((await call('POST', '/v1/link', { installId: 'bbbb0000-bbbb-4ccc-8ddd-000000000003', code: issued.code })).status, 404,
      'a code works once');

    // The Air reports without a name; days add up per day.
    clock += 2 * 60 * 1000;
    assert.equal((await call('POST', '/v1/report', report({ installId: air, displayName: undefined,
      days: [{ day: '2026-12-26', words: 50, minutesSaved: 1 }, { day: '2026-12-28', words: 600, minutesSaved: 12 }], wpm: 100, streak: 1 }))).status, 200);
    const e = q('SELECT e_words, e_minutes, e_wpm, e_streak, e_today FROM installs WHERE install_id = ?', studio);
    assert.deepEqual([e.e_words, e.e_minutes, e.e_today], [2050, 41, '2026-12-28']);
    assert.equal(e.e_wpm, Math.round((150 * 1400 + 100 * 650) / 2050), 'speed weighted by words');
    assert.equal(e.e_streak, 3, 'Dec 26 (Air), 27 (Studio), 28 (both)');

    const board = (await getJson('/v1/leaderboard?range=today&sort=words')).body;
    const rows = board.entries.filter((r) => r.name === 'Two-Macs');
    assert.equal(rows.length, 1);
    assert.equal(rows[0].words, 1000);
    for (const from of [studio, air]) {
      const me = (await getJson(`/v1/me?installId=${from}&range=all&sort=words`)).body;
      assert.deepEqual([me.name, me.words, me.macs, me.linked], ['Two-Macs', 2050, 2, from === air]);
    }
    const t = (await getJson(`/v1/me/totals?installId=${air}`)).body;
    assert.deepEqual([t.macs, t.today.words, t.week.words, t.year.words, t.all.words, t.all.minutesSaved], [2, 1000, 2050, 2050, 2050, 41]);
  });

  await test('the per-day caps apply to the combined total', async () => {
    const studio = 'bbbb0000-bbbb-4ccc-8ddd-000000000001';
    const air = 'bbbb0000-bbbb-4ccc-8ddd-000000000002';
    clock += 2 * 60 * 1000;
    await call('POST', '/v1/report', report({ installId: studio, displayName: 'Two-Macs',
      days: [{ day: '2026-12-28', words: 40000, minutesSaved: 900 }], wpm: 150, streak: 2 }));
    await call('POST', '/v1/report', report({ installId: air, displayName: undefined,
      days: [{ day: '2026-12-28', words: 40000, minutesSaved: 900 }], wpm: 100, streak: 1 }));
    const d = q("SELECT words, minutes_saved FROM entry_daily WHERE entry_id = ? AND day = '2026-12-28'", studio);
    assert.deepEqual([d.words, d.minutes_saved], [LIMITS.maxWordsPerDay, LIMITS.maxMinutesPerDay]);
    assert.equal(q('SELECT total_words FROM installs WHERE install_id = ?', air).total_words, 40050, 'each Mac keeps its own figures');
  });

  await test('a linked Mac gets the join window from the day it was added, or everything with the entry\'s grant', async () => {
    const auth = { authorization: `Bearer ${TOKEN}` };
    const owner = 'bbbb0000-bbbb-4ccc-8ddd-000000000011';
    const second = 'bbbb0000-bbbb-4ccc-8ddd-000000000012';
    const third = 'bbbb0000-bbbb-4ccc-8ddd-000000000013';
    assert.equal((await call('POST', '/v1/name', { installId: owner, displayName: 'Window-Link' })).status, 200);
    await call('POST', '/v1/report', report({ installId: owner, displayName: 'Window-Link', days: [{ day: '2026-12-28', words: 10 }] }));
    const old = twoYears('2026-01-01', '2026-12-28', 100, 1);
    assert.equal((await call('POST', '/v1/link', { installId: second, code: (await linkAuth(owner)).code })).status, 200);
    await backfill(second, undefined, old);
    const kept = env.DB.raw.prepare('SELECT MIN(day) AS first FROM daily WHERE install_id = ?').get(second).first;
    assert.equal(kept, dayString(parseDay('2026-12-28') - LIMITS.joinWindowDays));

    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'history', name: 'Window-Link', allow: true }, auth)).status, 200);
    assert.equal(q('SELECT history_complete FROM installs WHERE install_id = ?', second).history_complete, 0, 'asked to re-send');
    assert.equal((await call('POST', '/v1/link', { installId: third, code: (await linkAuth(second)).code })).status, 200, 'any Mac on the entry makes codes');
    await backfill(third, undefined, old);
    assert.equal(env.DB.raw.prepare('SELECT MIN(day) AS first FROM daily WHERE install_id = ?').get(third).first, '2026-01-01');
    assert.equal(q('SELECT history_complete FROM installs WHERE install_id = ?', third).history_complete, 1);
    const me = (await getJson(`/v1/me?installId=${third}&range=year&sort=words`)).body;
    assert.deepEqual([me.historyImport, me.macs], [true, 3]);
  });

  await test('codes: five Macs at most, five codes an hour, wrong and expired codes refused', async () => {
    const owner = 'bbbb0000-bbbb-4ccc-8ddd-000000000021';
    assert.equal((await call('POST', '/v1/name', { installId: owner, displayName: 'Code-Limits' })).status, 200);
    assert.equal((await call('POST', '/v1/link', { installId: owner, code: 'ABCD-EFGH' })).status, 404);
    assert.equal((await call('POST', '/v1/link', { installId: owner, code: 'nope' })).status, 404);
    const expired = (await linkAuth(owner)).code;
    clock += (LIMITS.linkCodeTTLSec + 1) * 1000;
    assert.equal((await call('POST', '/v1/link', { installId: 'bbbb0000-bbbb-4ccc-8ddd-000000000022', code: expired })).status, 404);
    for (let k = 2; k <= LIMITS.maxMacsPerEntry; k++) {
      const code = (await linkAuth(owner)).code;
      assert.equal((await call('POST', '/v1/link', { installId: `bbbb0000-bbbb-4ccc-8ddd-0000000000${20 + k}`, code })).status, 200, `Mac ${k}`);
    }
    const full = await call('POST', '/v1/link/code', { installId: owner });
    assert.equal(full.status, 409);
    assert.equal((await full.json()).code, 'full');

    const busy = 'bbbb0000-bbbb-4ccc-8ddd-000000000031';
    assert.equal((await call('POST', '/v1/name', { installId: busy, displayName: 'Busy-Codes' })).status, 200);
    for (let k = 0; k < LIMITS.linkCodesPerHour; k++) assert.equal((await call('POST', '/v1/link/code', { installId: busy })).status, 200);
    const limited = await call('POST', '/v1/link/code', { installId: busy });
    assert.equal(limited.status, 429);
    assert.ok((await limited.json()).retryAfter > 0);
    assert.equal((await call('POST', '/v1/link/code', { installId: 'bbbb0000-bbbb-4ccc-8ddd-000000000099' })).status, 404, 'not joined');
  });

  await test('a Mac with its own name gives it up when it joins another entry; linked Macs can\'t take a name', async () => {
    const a = 'bbbb0000-bbbb-4ccc-8ddd-000000000041';
    const b = 'bbbb0000-bbbb-4ccc-8ddd-000000000042';
    assert.equal((await call('POST', '/v1/name', { installId: a, displayName: 'Main-Entry' })).status, 200);
    assert.equal((await call('POST', '/v1/name', { installId: b, displayName: 'Old-Name' })).status, 200);
    clock += hour;
    await call('POST', '/v1/report', report({ installId: b, displayName: 'Old-Name', days: [{ day: '2026-12-28', words: 70 }] }));
    assert.equal((await call('POST', '/v1/link', { installId: b, code: (await linkAuth(a)).code })).status, 200);
    assert.equal(q('SELECT name FROM installs WHERE install_id = ?', b).name, null);
    assert.equal(q('SELECT e_words FROM installs WHERE install_id = ?', a).e_words, 70, 'its days come along');
    assert.equal((await (await call('GET', '/v1/name/check?name=Old-Name')).json()).available, true, 'old name freed');
    const again = await call('POST', '/v1/name', { installId: b, displayName: 'Sneaky' });
    assert.deepEqual([again.status, (await again.json()).code], [409, 'linked']);

    // A Mac that others joined can't move onto another entry.
    const c = 'bbbb0000-bbbb-4ccc-8ddd-000000000043';
    assert.equal((await call('POST', '/v1/name', { installId: c, displayName: 'Third-Entry' })).status, 200);
    const moved = await call('POST', '/v1/link', { installId: a, code: (await linkAuth(c)).code });
    assert.deepEqual([moved.status, (await moved.json()).code], [409, 'has_macs']);
  });

  await test('removing a Mac: its days leave the entry; the last named Mac hands the name on', async () => {
    const a = 'bbbb0000-bbbb-4ccc-8ddd-000000000041';
    const b = 'bbbb0000-bbbb-4ccc-8ddd-000000000042';
    clock += hour;
    await call('POST', '/v1/report', report({ installId: a, displayName: 'Main-Entry', days: [{ day: '2026-12-28', words: 30 }], streak: 1 }));
    assert.equal(q('SELECT e_words FROM installs WHERE install_id = ?', a).e_words, 100);
    // The named Mac leaves: the other one takes over the name.
    assert.equal((await call('DELETE', '/v1/me', { installId: a })).status, 200);
    const heir = q('SELECT name, owner_id, e_words FROM installs WHERE install_id = ?', b);
    assert.deepEqual([heir.name, heir.owner_id, heir.e_words], ['Main-Entry', null, 70]);
    assert.equal(q('SELECT COUNT(*) AS n FROM installs WHERE install_id = ?', a).n, 0);
    assert.equal(q('SELECT COUNT(*) AS n FROM entry_daily WHERE entry_id = ?', a).n, 0);
    // A plain Mac on the entry leaves: only its days go.
    const c = 'bbbb0000-bbbb-4ccc-8ddd-000000000044';
    assert.equal((await call('POST', '/v1/link', { installId: c, code: (await linkAuth(b)).code })).status, 200);
    await call('POST', '/v1/report', report({ installId: c, displayName: undefined, days: [{ day: '2026-12-28', words: 5 }] }));
    assert.equal(q('SELECT e_words FROM installs WHERE install_id = ?', b).e_words, 75);
    assert.equal((await call('DELETE', '/v1/me', { installId: c })).status, 200);
    assert.equal(q('SELECT e_words FROM installs WHERE install_id = ?', b).e_words, 70);
    // A Mac whose entry is gone is told so and stops.
    assert.equal((await call('POST', '/v1/report', report({ installId: c, displayName: undefined, days: [{ day: '2026-12-28', words: 5 }] }))).status, 404);
  });

  await test('a ban on the entry stops every Mac on it', async () => {
    const auth = { authorization: `Bearer ${TOKEN}` };
    const a = 'bbbb0000-bbbb-4ccc-8ddd-000000000051';
    const b = 'bbbb0000-bbbb-4ccc-8ddd-000000000052';
    assert.equal((await call('POST', '/v1/name', { installId: a, displayName: 'Ban-Entry' })).status, 200);
    assert.equal((await call('POST', '/v1/link', { installId: b, code: (await linkAuth(a)).code })).status, 200);
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'ban', name: 'Ban-Entry' }, auth)).status, 200);
    clock += hour;
    assert.equal((await call('POST', '/v1/report', report({ installId: b, displayName: undefined, days: [{ day: '2026-12-28', words: 5 }] }))).status, 403);
    assert.equal((await getJson(`/v1/me?installId=${b}&range=all&sort=words`)).status, 403);
  });

  await test('year to date: January 1 of each entry\'s own year, ranked like the other ranges', async () => {
    const id = 'bbbb0000-bbbb-4ccc-8ddd-000000000061';
    clock = Date.UTC(2027, 0, 1, 3, 0, 0); // still Dec 31 in New York
    assert.equal((await call('POST', '/v1/name', { installId: id, displayName: 'New-Year' })).status, 200);
    const auth = { authorization: `Bearer ${TOKEN}` };
    assert.equal((await call('POST', '/v1/admin/moderate', { action: 'history', name: 'New-Year', allow: true }, auth)).status, 200);
    await call('POST', '/v1/report', report({ installId: id, displayName: 'New-Year',
      days: [{ day: '2025-12-31', words: 7 }, { day: '2026-01-01', words: 11 }, { day: '2026-12-31', words: 13 }] }));
    const ytd = async () => (await getJson(`/v1/me?installId=${id}&range=year&sort=words`)).body;
    assert.equal((await ytd()).words, 24, '2026 locally, though it is 2027 in UTC');
    assert.ok((await ytd()).rank >= 1);
    assert.equal((await getJson(`/v1/me?installId=${id}&range=year&sort=wpm`)).status, 200, 'speed is ranked for the year');
    const board = (await getJson('/v1/leaderboard?range=year&sort=words')).body;
    assert.equal(board.range, 'year');
    clock = Date.UTC(2027, 0, 1, 15, 0, 0);
    await call('POST', '/v1/report', report({ installId: id, displayName: 'New-Year', days: [{ day: '2027-01-01', words: 3 }] }));
    assert.equal((await ytd()).words, 3, 'a new year starts from zero');
    assert.equal((await getJson(`/v1/me/totals?installId=${id}`)).body.year.words, 3);
  });

  await test('migration 0006 brings an older database up to schema.sql and fills the combined figures', () => {
    const older = readFileSync(join(here, 'schema.sql'), 'utf8')
      .replace(/^\s*created_day    TEXT NOT NULL,$/m, '  created_day    TEXT NOT NULL')
      .replace(/^\s*(owner_id|e_words|e_minutes|e_wpm|e_streak|e_today) .*$/gm, '')
      .replace(/^\s*--.*(Another Mac|rows have no name|combined figures).*$/gm, '')
      .replace(/CREATE TABLE IF NOT EXISTS (entry_daily|link_codes) \([\s\S]*?\);/g, '')
      .replace(/^CREATE INDEX IF NOT EXISTS (installs_owner|installs_e_words|entry_daily_day|link_codes_entry) .*$/gm, '');
    const db = new sqlite.DatabaseSync(':memory:');
    db.exec(older);
    const cols = (d, t) => d.prepare(`PRAGMA table_info(${t})`).all().map((c) => c.name);
    assert.equal(cols(db, 'installs').includes('owner_id'), false);
    db.exec(`INSERT INTO installs (install_id, name, name_key, total_words, total_minutes, wpm, streak, local_today, created_day)
             VALUES ('x', 'Old', 'old', 60000, 5, 120, 4, '2026-12-20', '2026-12-01')`);
    db.exec(`INSERT INTO daily VALUES ('x', '2026-12-19', 60000, 1000), ('x', '2026-12-20', 10, 5)`);
    db.exec(readFileSync(join(here, 'migrations', '0006_entries.sql'), 'utf8'));
    const fresh = new sqlite.DatabaseSync(':memory:');
    fresh.exec(readFileSync(join(here, 'schema.sql'), 'utf8'));
    for (const t of ['installs', 'daily', 'entry_daily', 'link_codes']) assert.deepEqual(new Set(cols(db, t)), new Set(cols(fresh, t)), t);
    const r = db.prepare("SELECT e_words, e_minutes, e_wpm, e_streak, e_today FROM installs WHERE install_id = 'x'").get();
    assert.deepEqual([r.e_words, r.e_minutes, r.e_wpm, r.e_streak, r.e_today], [50010, 965, 120, 4, '2026-12-20']);
  });

  Date.now = realNow;
}

await test('admin summary: retention by install week', () => {
  const today = parseDay('2026-12-18');
  const rows = [
    { id: 'a', day: '2026-11-02', data: { usage: { dictations: 1 } } },
    { id: 'a', day: '2026-11-03', data: { usage: { dictations: 1 } } },
    { id: 'a', day: '2026-11-10', data: { usage: { dictations: 1 } } },
    { id: 'b', day: '2026-11-04', data: { usage: { dictations: 1 } } },
  ];
  const installs = [{ id: 'a', firstDay: '2026-11-02', wpm: 150, lastActiveDay: '2026-11-10' },
    { id: 'b', firstDay: '2026-11-04', wpm: 0, lastActiveDay: '2026-11-04' }];
  const s = summarize({ rows, installs, dayTotals: [], today });
  const c = s.growth.retention.find((r) => r.week === '2026-11-02');
  assert.deepEqual([c.installs, c.d1, c.d7, c.d30], [2, 50, 50, 0]);
});

console.log(`${passed} passed, ${failures.length} failed`);
if (failures.length) process.exit(1);
