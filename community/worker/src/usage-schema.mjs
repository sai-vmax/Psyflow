// The usage-stats payload, field by field. Anything not described here is rejected, numbers
// are capped, and strings must come from a fixed list, so no free text can get in.
//
// A report is { usageId, days: [day, ...] } and each day is the tree below plus "day".
// Keys may be missing (an older app, or nothing to count); unknown keys never pass.

import { LIMITS, CHIP_FAMILY_RE, CHIP_TIERS, isUUID, parseDay, dayString, todayNumber } from './lib.mjs';

// Each list matches Sources/psyFlow/Stats/UsageCounters.swift; change both together.
export const LISTS = {
  cleanupLevel: ['none', 'light', 'standard', 'heavy'],
  modelTier: ['none', 'light', 'standard', 'heavy', 'max', 'custom'],
  sttBackend: ['cohere', 'parakeet'],
  memoryGB: ['8', '16', '24', '32', '48', '64', '96', '128+'],
  sizeBucket: ['0', '1-9', '10-49', '50+'],
  installAge: ['0', '1-6', '7-29', '30-89', '90+'],
  chipTier: CHIP_TIERS,
  // Built-in modes only. The app reports any mode the person made as "custom".
  modeKey: ['code', 'default', 'document', 'email', 'imessage', 'notes', 'slack', 'transcript', 'custom'],
  // UsageCounters.importSources: where imported settings came from, or "file".
  importSource: ['superwhisper', 'wisprflow', 'voiceink', 'handy', 'file'],
};

const LANG_RE = /^([a-z]{2}|other)$/;
const APP_VERSION_RE = /^\d{1,6}(\.\d{1,6}){0,2}$/;
const MACOS_RE = /^\d{1,6}(\.\d{1,6})?$/;

const int = (max) => ({ t: 'int', max });
const num = (max) => ({ t: 'num', max });
const bool = { t: 'bool' };
const oneOf = (list) => ({ t: 'enum', list });
const match = (re) => ({ t: 'match', re });
const obj = (fields) => ({ t: 'obj', fields });
const map = (key, value, maxKeys) => ({ t: 'map', key, value, maxKeys });
const fields = (names, rule) => Object.fromEntries(names.map((n) => [n, rule]));

const EVENTS = 10000;

export const DAY_SCHEMA = obj({
  env: obj({
    appVersion: match(APP_VERSION_RE),
    macOS: match(MACOS_RE),
    chip: obj({ family: match(CHIP_FAMILY_RE), tier: oneOf(LISTS.chipTier) }),
    memoryGB: oneOf(LISTS.memoryGB),
    language: match(LANG_RE),
    cleanupLevel: oneOf(LISTS.cleanupLevel),
    modelTier: oneOf(LISTS.modelTier),
    sttBackend: oneOf(LISTS.sttBackend),
    settings: obj(fields(['overlay', 'sounds', 'sendIt', 'launchAtLogin', 'customHotkey', 'avoidBluetooth'], bool)),
    sizes: obj(fields(['customModes', 'dictionaryTerms', 'snippets', 'corrections'], oneOf(LISTS.sizeBucket))),
    daysSinceInstall: oneOf(LISTS.installAge),
  }),
  usage: obj({
    dictations: int(LIMITS.maxDictationsPerDay),
    words: int(LIMITS.maxWordsPerDay),
    audioSeconds: int(86400),
    minutesSaved: num(LIMITS.maxMinutesPerDay),
    tokens: int(LIMITS.maxWordsPerDay * LIMITS.maxTokensPerWord + LIMITS.maxDictationsPerDay),
    cloudCostUSD: num(100),
    wpm: int(LIMITS.maxWPM),
    modes: map(oneOf(LISTS.modeKey), int(LIMITS.maxDictationsPerDay), LISTS.modeKey.length),
    languages: map(match(LANG_RE), int(LIMITS.maxDictationsPerDay), 20),
  }),
  features: obj({
    ...fields(['commandMode', 'snippetExpanded', 'correctionApplied', 'selfCorrectionPass', 'styleMatchPass',
      'emailFormat', 'translate', 'undoAIEdit', 'pasteLast', 'sendIt'], int(EVENTS)),
    importedFrom: map(oneOf(LISTS.importSource), int(100000), LISTS.importSource.length),
  }),
  outcomes: obj({
    ...fields(['inserted', 'copiedNoField', 'remoteClipboard', 'cancelled', 'empty', 'silentMic', 'tooShort',
      'llmRejectedGuard', 'llmFallback'], int(EVENTS)),
    errors: obj(fields(['stt', 'llm', 'insert', 'modelDownload'], int(EVENTS))),
  }),
  insertMethod: obj(fields(['accessibility', 'keystrokes', 'clipboard'], int(EVENTS))),
  mic: obj(fields(['builtIn', 'usb', 'wired', 'bluetooth', 'other'], int(EVENTS))),
  latencyMs: obj(fields(['sttP50', 'sttP90', 'llmP50', 'llmP90', 'totalP50', 'totalP90'], int(600000))),
  downloads: obj(fields(['started', 'completed', 'failed', 'cancelled'], int(1000))),
  crashedLastSession: bool,
});

/**
 * Checks `value` against `rule`. Returns { ok: true, value } with numbers clamped to their
 * caps, or { ok: false, error } naming the offending path.
 */
export function check(rule, value, path = '') {
  const at = path || 'value';
  switch (rule.t) {
    case 'int':
      if (!Number.isSafeInteger(value) || value < (rule.min ?? 0)) return bad(`${at} must be a whole number >= ${rule.min ?? 0}`);
      if (value > rule.max) return rule.strict ? bad(`${at} is out of range`) : good(rule.max);
      return good(value);
    case 'num':
      if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) return bad(`${at} must be a number >= 0`);
      return good(Math.min(value, rule.max));
    case 'bool':
      return typeof value === 'boolean' ? good(value) : bad(`${at} must be true or false`);
    case 'enum':
      return rule.list.includes(value) ? good(value) : bad(`${at} is not an allowed value`);
    case 'match':
      return typeof value === 'string' && rule.re.test(value) ? good(value) : bad(`${at} is not an allowed value`);
    case 'obj': {
      if (!value || typeof value !== 'object' || Array.isArray(value)) return bad(`${at} must be an object`);
      const out = {};
      for (const [k, v] of Object.entries(value)) {
        const sub = rule.fields[k];
        if (!sub) return bad(`unknown field: ${path ? path + '.' : ''}${k.slice(0, 32)}`);
        const r = check(sub, v, path ? `${path}.${k}` : k);
        if (!r.ok) return r;
        out[k] = r.value;
      }
      return good(out);
    }
    case 'map': {
      if (!value || typeof value !== 'object' || Array.isArray(value)) return bad(`${at} must be an object`);
      const entries = Object.entries(value);
      if (entries.length > rule.maxKeys) return bad(`${at} has too many keys`);
      const out = {};
      for (const [k, v] of entries) {
        if (!check(rule.key, k).ok) return bad(`${at} has a key that is not allowed`);
        const r = check(rule.value, v, `${at}.${k}`);
        if (!r.ok) return r;
        out[k] = r.value;
      }
      return good(out);
    }
    default:
      return bad('schema error');
  }
}

/** Cross-field caps that a per-field schema can't express. Mutates and returns `day`. */
export function clampDay(day) {
  const u = day.usage || (day.usage = {});
  const words = u.words || 0;
  const dictations = u.dictations || 0;
  if (dictations === 0) {
    for (const k of ['words', 'minutesSaved', 'tokens', 'cloudCostUSD', 'audioSeconds']) if (k in u) u[k] = 0;
  } else {
    if ('minutesSaved' in u) u.minutesSaved = Math.min(u.minutesSaved, words / LIMITS.slowestTypingWPM);
    if ('tokens' in u) u.tokens = Math.min(u.tokens, words * LIMITS.maxTokensPerWord + dictations);
    if ('cloudCostUSD' in u) u.cloudCostUSD = Math.min(u.cloudCostUSD, ((u.tokens || 0) / 1e6) * LIMITS.cloudPricePerMTokens);
  }
  // Round down, so rounding can't lift a value over its cap.
  if ('minutesSaved' in u) u.minutesSaved = Math.floor(u.minutesSaved * 10 + 1e-9) / 10;
  if ('cloudCostUSD' in u) u.cloudCostUSD = Math.floor(u.cloudCostUSD * 10000 + 1e-9) / 10000;
  return day;
}

function good(value) {
  return { ok: true, value };
}

function bad(error) {
  return { ok: false, error };
}

/**
 * A whole usage report. Returns { ok: true, value: { usageId, days: [{ n, day, data }] } }
 * with days sorted oldest first, or { ok: false, error }.
 */
export function validateUsage(body, nowMs) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return bad('body must be a JSON object');
  for (const k of Object.keys(body)) if (k !== 'usageId' && k !== 'days') return bad(`unknown field: ${k.slice(0, 32)}`);
  if (!isUUID(body.usageId)) return bad('usageId must be a random UUID (v4)');
  if (!Array.isArray(body.days) || body.days.length === 0) return bad('days must be a non-empty array');
  if (body.days.length > LIMITS.maxUsageDays) return bad(`at most ${LIMITS.maxUsageDays} days per report`);

  const today = todayNumber(nowMs);
  const seen = new Set();
  const days = [];
  for (const entry of body.days) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) return bad('each day must be an object');
    const { day, ...rest } = entry;
    const n = parseDay(day);
    if (n === null) return bad('day must be YYYY-MM-DD');
    if (n > today + 1 || n < today - LIMITS.usageDaysBack) return bad('day out of range');
    if (seen.has(n)) return bad('duplicate day');
    seen.add(n);
    const r = check(DAY_SCHEMA, rest);
    if (!r.ok) return r;
    days.push({ n, day: dayString(n), data: clampDay(r.value) });
  }
  days.sort((a, b) => a.n - b.n);
  return good({ usageId: body.usageId.toLowerCase(), days });
}
