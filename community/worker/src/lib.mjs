// Validation and small helpers for the Worker. No Cloudflare APIs here, so test.mjs can
// run them under plain node.

import { isOffensiveName } from './namefilter.mjs';

export const LIMITS = {
  // A report carries up to this many days; a longer history goes in backfill batches.
  maxDaysPerReport: 400,
  // Backfill batches skip the hourly limit, up to this many per hour.
  backfillPerHour: 30,
  // Days kept from before joining, unless the owner grants a history import.
  joinWindowDays: 30,
  // No dictation history can be older than this.
  earliestDay: '2015-01-01',
  maxWordsPerDay: 50000,
  maxDictationsPerDay: 2000,
  maxMinutesPerDay: 960,
  // Minutes saved can't be more than typing every word at this speed.
  slowestTypingWPM: 20,
  maxWPM: 350,
  maxStreak: 3650,
  // Usage-stats daily rows are pruned after this. Leaderboard daily rows are kept.
  keepDailyDays: 40,
  // Usage reports carry the last few days at most. Raw usage rows are kept this long;
  // per-install totals, per-day totals and paid months are kept for good.
  usageDaysBack: 7,
  maxUsageDays: 8,
  keepUsageDays: 400,
  maxUsageBodyBytes: 65536,
  // Tokens are about 1.5 per word plus at least one per dictation; this leaves room.
  maxTokensPerWord: 3,
  cloudPricePerMTokens: 30,
  // Subscription cost avoided, same rule as StatsStore in the app.
  paidPlanMonthlyUSD: 12,
  freeTierWordsPerWeek: 2000,
  // /v1/platform stays empty until this many IDs have shared usage stats, so one person's
  // numbers are never shown on their own.
  platformMinPeople: 10,
  // Leaderboard reports: at most one a minute, so the board follows dictation closely.
  reportGapSec: 60,
  // Backfill batches are counted per hour; usage stats stay hourly.
  backfillWindowSec: 3600,
  usageIntervalSec: 3600,
  maxBodyBytes: 8192,
  maxReportBodyBytes: 65536,
  nameMin: 3,
  nameMax: 24,
  boardSize: 100,
  // Installs that joined but never reported are dropped after this.
  unreportedTTLDays: 14,
  // Other Macs can join an entry with a one-time code from a Mac already on it.
  maxMacsPerEntry: 5,
  linkCodeTTLSec: 600,
  linkCodesPerHour: 5,
};

export const RANGES = ['today', 'week', 'month', 'year', 'all'];
// Apple silicon chip, as UsageCounters.chip(fromBrand:) reports it: "M1".."M9" or "Apple",
// and "" / "Pro" / "Max" / "Ultra".
export const CHIP_FAMILY_RE = /^(M[1-9]|Apple)$/;
export const CHIP_TIERS = ['', 'Pro', 'Max', 'Ultra'];
// Badges the owner can give an entry. Nothing else is accepted.
export const BADGES = ['creator'];
export const SORTS = ['words', 'wpm', 'streak', 'time'];

const DAY_MS = 86400000;
const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DAY_RE = /^(\d{4})-(\d{2})-(\d{2})$/;
const VERSION_RE = /^\d{1,4}(\.\d{1,4}){0,3}([-+][0-9A-Za-z.-]{1,32})?$/;

const REPORT_KEYS = new Set(['installId', 'displayName', 'appVersion', 'days', 'wpm', 'streak', 'chip',
  'backfill', 'backfillComplete']);

/** {family, tier} or an error string. */
export function checkChip(chip) {
  if (!isPlainObject(chip)) return 'chip must be {family, tier}';
  for (const k of Object.keys(chip)) if (k !== 'family' && k !== 'tier') return `unknown field: chip.${k.slice(0, 32)}`;
  if (typeof chip.family !== 'string' || !CHIP_FAMILY_RE.test(chip.family)) return 'chip.family is not an allowed value';
  if (!CHIP_TIERS.includes(chip.tier)) return 'chip.tier is not an allowed value';
  return null;
}

export function isUUID(v) {
  return typeof v === 'string' && UUID_V4.test(v);
}

/** "YYYY-MM-DD" -> days since 1970-01-01 (UTC), or null if it isn't a real date. */
export function parseDay(s) {
  if (typeof s !== 'string') return null;
  const m = DAY_RE.exec(s);
  if (!m) return null;
  const y = +m[1], mo = +m[2], d = +m[3];
  const t = Date.UTC(y, mo - 1, d);
  const back = new Date(t);
  if (back.getUTCFullYear() !== y || back.getUTCMonth() !== mo - 1 || back.getUTCDate() !== d) return null;
  return t / DAY_MS;
}

export function dayString(n) {
  return new Date(n * DAY_MS).toISOString().slice(0, 10);
}

export function todayNumber(nowMs) {
  return Math.floor(nowMs / DAY_MS);
}

function isCount(v) {
  return Number.isSafeInteger(v) && v >= 0;
}

function isAmount(v) {
  return typeof v === 'number' && Number.isFinite(v) && v >= 0;
}

function isPlainObject(v) {
  return !!v && typeof v === 'object' && !Array.isArray(v);
}

function unknownKey(obj, allowed, prefix = '') {
  for (const k of Object.keys(obj)) if (!allowed.has(k)) return `unknown field: ${prefix}${k.slice(0, 32)}`;
  return null;
}

/**
 * Leaderboard report. Days carry absolute word counts and replace what the server has for
 * those days, so sending the same report twice changes nothing.
 * Returns { ok: true, value } or { ok: false, error }.
 */
export function validateReport(body, nowMs) {
  if (!isPlainObject(body)) return fail('body must be a JSON object');
  const extra = unknownKey(body, REPORT_KEYS);
  if (extra) return fail(extra);
  if (!isUUID(body.installId)) return fail('installId must be a random UUID (v4)');
  if (typeof body.appVersion !== 'string' || !VERSION_RE.test(body.appVersion)) return fail('bad appVersion');
  if (body.displayName !== undefined && body.displayName !== null && typeof body.displayName !== 'string') {
    return fail('displayName must be a string');
  }
  if (!isCount(body.wpm)) return fail('wpm must be a whole number >= 0');
  if (!isCount(body.streak)) return fail('streak must be a whole number >= 0');
  for (const k of ['backfill', 'backfillComplete']) {
    if (body[k] !== undefined && typeof body[k] !== 'boolean') return fail(`${k} must be true or false`);
  }
  // Optional: only sent when the person chose to show it. Missing means hidden.
  if (body.chip !== undefined && body.chip !== null) {
    const bad = checkChip(body.chip);
    if (bad) return fail(bad);
  }

  if (!Array.isArray(body.days) || body.days.length === 0) return fail('days must be a non-empty array');
  if (body.days.length > LIMITS.maxDaysPerReport) return fail(`at most ${LIMITS.maxDaysPerReport} days per report`);
  const today = todayNumber(nowMs);
  const seen = new Set();
  const days = [];
  for (const e of body.days) {
    if (!isPlainObject(e)) return fail('each day must be {day, words, minutesSaved}');
    const bad = unknownKey(e, new Set(['day', 'words', 'minutesSaved']), 'days.');
    if (bad) return fail(bad);
    const n = parseDay(e.day);
    if (n === null) return fail('day must be YYYY-MM-DD');
    // The app sends its local dates, which can be a day either side of UTC.
    if (n > today + 1) return fail('day is in the future');
    if (n < parseDay(LIMITS.earliestDay)) return fail('day is too old');
    if (seen.has(n)) return fail('duplicate day');
    seen.add(n);
    if (!isCount(e.words)) return fail('words must be a whole number >= 0');
    const words = Math.min(e.words, LIMITS.maxWordsPerDay);
    // Optional, so older apps still report; null leaves the stored value alone.
    let minutes = null;
    if (e.minutesSaved !== undefined) {
      if (!isAmount(e.minutesSaved)) return fail('minutesSaved must be a number >= 0');
      const capped = Math.min(e.minutesSaved, words / LIMITS.slowestTypingWPM, LIMITS.maxMinutesPerDay);
      minutes = Math.floor(capped * 10 + 1e-9) / 10;
    }
    days.push({ n, day: dayString(n), words, minutes });
  }
  days.sort((a, b) => a.n - b.n);

  return {
    ok: true,
    value: {
      installId: body.installId.toLowerCase(),
      displayName: typeof body.displayName === 'string' ? body.displayName : null,
      days,
      localToday: days[days.length - 1].day,
      wpm: Math.min(body.wpm, LIMITS.maxWPM),
      streak: Math.min(body.streak, LIMITS.maxStreak),
      chip: body.chip ? { family: body.chip.family, tier: body.chip.tier } : null,
      backfill: body.backfill === true,
      backfillComplete: body.backfillComplete === true,
    },
  };
}

/** Monday of the week (Monday to Sunday) holding day number `n`. 1970-01-01 was a Thursday. */
export function weekStart(n) {
  return n - ((n + 3) % 7 + 7) % 7;
}

/**
 * Months ("YYYY-MM") that earn a month of subscription cost avoided: a Monday-to-Sunday week
 * over the free tier counts for the month its Sunday falls in. Same rule as
 * StatsStore.paidMonths in the app. `days` is [{day, words}].
 */
export function paidMonths(days) {
  const weeks = new Map();
  for (const d of days) {
    const n = parseDay(d.day);
    if (n === null) continue;
    const w = weekStart(n);
    weeks.set(w, (weeks.get(w) || 0) + d.words);
  }
  const months = new Set();
  for (const [start, words] of weeks) {
    if (words > LIMITS.freeTierWordsPerWeek) months.add(dayString(start + 6).slice(0, 7));
  }
  return [...months].sort();
}

/**
 * range/sort for the board. Today and This week rank by words only; speed and streak need
 * a month or more to mean anything.
 */
export function validateBoardQuery(range, sort, chip = null, tier = null) {
  const r = range || 'week';
  const s = sort || 'words';
  if (!RANGES.includes(r)) return fail('range must be today, week, month, year or all');
  if (!SORTS.includes(s)) return fail('sort must be words, wpm, streak or time');
  if ((r === 'today' || r === 'week') && (s === 'wpm' || s === 'streak')) return fail('wpm and streak are only ranked for month, year and all');
  // Optional chip filter. tier=base means the plain chip ("M3", not "M3 Pro").
  if (chip && !CHIP_FAMILY_RE.test(chip)) return fail('chip must be M1..M9 or Apple');
  if (tier && !chip) return fail('tier needs chip');
  if (tier && !['base', 'Pro', 'Max', 'Ultra'].includes(tier)) return fail('tier must be base, Pro, Max or Ultra');
  return { ok: true, range: r, sort: s, chip: chip || null, tier: tier ? (tier === 'base' ? '' : tier) : null };
}

/** First day number kept for an install: 30 days before joining, or everything with a history import. */
export function keepFrom(createdDay, historyImport) {
  if (historyImport) return parseDay(LIMITS.earliestDay);
  const joined = parseDay(createdDay);
  return joined === null ? parseDay(LIMITS.earliestDay) : joined - LIMITS.joinWindowDays;
}

/**
 * First day of a range ending on `anchor` (an entry's local date): the day itself, the last 7
 * or 30 days, or January 1 of its year. Null for all time.
 */
export function rangeStart(range, anchor) {
  const n = parseDay(anchor);
  if (range === 'today') return anchor;
  if (range === 'week') return dayString(n - 6);
  if (range === 'month') return dayString(n - 29);
  if (range === 'year') return `${anchor.slice(0, 4)}-01-01`;
  return null;
}

/**
 * Day streak across several Macs: consecutive days in `days` (a Set of day numbers) ending on
 * `today`, or the day before when `today` has nothing yet.
 */
export function streakFromDays(days, today) {
  let d = days.has(today) ? today : today - 1;
  let n = 0;
  while (days.has(d) && n < LIMITS.maxStreak) { n++; d--; }
  return n;
}

// Link codes: 8 characters with no 0/O, 1/I/L look-alikes, shown as ABCD-EFGH.
export const LINK_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';

/** A typed code without case, spaces or dashes, or null if it can't be one. */
export function normalizeLinkCode(raw) {
  if (typeof raw !== 'string' || raw.length > 32) return null;
  const c = raw.toUpperCase().replace(/[\s-]/g, '');
  return new RegExp(`^[${LINK_ALPHABET}]{8}$`).test(c) ? c : null;
}

export function formatLinkCode(code) {
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

/** "Top N%" for a 1-based rank out of total, never below 1. */
export function topPercent(rank, total) {
  if (!rank || !total) return null;
  return Math.max(1, Math.ceil((100 * rank) / total));
}

/** Rows sorted by `key` descending get competition ranks: ties share a rank. */
export function withRanks(rows, key) {
  let prev = null;
  let prevRank = 0;
  return rows.map((r, i) => {
    const rank = i > 0 && r[key] === prev ? prevRank : i + 1;
    prev = r[key];
    prevRank = rank;
    return { rank, ...r };
  });
}

// Display names

export const NAME_MESSAGES = {
  length: 'Use 3 to 24 characters.',
  chars: 'Use only letters, digits and dashes.',
  dashes: 'Dashes go between letters or digits, one at a time.',
  letter: 'Include at least one letter.',
  blocked: "That name isn't allowed. Please choose another.",
};

/** Uniqueness key: case and dashes don't count. Look-alikes do: "N1ght" and "Night" differ. */
export function nameKey(name) {
  return name.toLowerCase().replace(/-/g, '');
}

/** Format rules only. Returns { ok: true, name } or { ok: false, code }. */
export function checkNameFormat(raw) {
  if (typeof raw !== 'string') return { ok: false, code: 'chars' };
  const name = raw.trim();
  // Characters first, so the length below counts ASCII only and matches the app exactly.
  if (!/^[A-Za-z0-9-]*$/.test(name)) return { ok: false, code: 'chars' };
  if (name.length < LIMITS.nameMin || name.length > LIMITS.nameMax) return { ok: false, code: 'length' };
  if (name.startsWith('-') || name.endsWith('-') || name.includes('--')) return { ok: false, code: 'dashes' };
  if (!/[A-Za-z]/.test(name)) return { ok: false, code: 'letter' };
  return { ok: true, name };
}

/** Format rules, then the offensive-name filter. Returns { ok, name, key } or { ok: false, code, error }. */
export function validateName(raw) {
  const f = checkNameFormat(raw);
  if (!f.ok) return { ok: false, code: f.code, error: NAME_MESSAGES[f.code] };
  if (isOffensiveName(f.name)) return { ok: false, code: 'blocked', error: NAME_MESSAGES.blocked };
  return { ok: true, name: f.name, key: nameKey(f.name) };
}

/** Valid variants of a taken name to offer instead: "Night-Owl" -> "Night-Owl-2", "-3", ... */
export function nameCandidates(name, count = 20) {
  const out = [];
  for (let n = 2; out.length < count && n < 1000; n++) {
    const suffix = `-${n}`;
    const base = name.slice(0, LIMITS.nameMax - suffix.length).replace(/-+$/, '');
    const v = validateName(base + suffix);
    if (v.ok) out.push(v);
  }
  return out;
}

function fail(error) {
  return { ok: false, error };
}

// Shields.io endpoint JSON for the README's OpenSSF Scorecard badge.
export function scorecardBadge(score) {
  const ok = typeof score === 'number' && Number.isFinite(score) && score >= 0 && score <= 10;
  if (!ok) return { schemaVersion: 1, label: 'openssf scorecard', message: 'see report', color: 'blue', cacheSeconds: 900 };
  const color = score >= 7 ? 'green' : score >= 5 ? 'yellowgreen' : score >= 3 ? 'orange' : 'red';
  return { schemaVersion: 1, label: 'openssf scorecard', message: score.toFixed(1), color, cacheSeconds: 900 };
}
