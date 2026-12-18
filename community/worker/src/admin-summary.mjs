// Builds the owner's usage dashboard from stored rows. Pure, so test.mjs can run it directly.
//
// Inputs:
//   rows       raw daily rows from the last 90 days: { id, day, data } (data = the validated day tree)
//   installs   one per usage ID: { id, firstDay, wpm, lastActiveDay }
//   dayTotals  per-day platform totals kept for good: { day, active, words, dictations }
//   today      day number (UTC)

import { dayString, parseDay, weekStart } from './lib.mjs';

const FEATURES = ['commandMode', 'snippetExpanded', 'correctionApplied', 'selfCorrectionPass', 'styleMatchPass',
  'emailFormat', 'translate', 'undoAIEdit', 'pasteLast', 'sendIt'];
const RATES = ['cancelled', 'empty', 'silentMic', 'tooShort', 'llmRejectedGuard', 'llmFallback'];
const ERRORS = ['stt', 'llm', 'insert', 'modelDownload'];
const LATENCY = ['sttP50', 'sttP90', 'llmP50', 'llmP90', 'totalP50', 'totalP90'];
const SETTINGS = ['overlay', 'sounds', 'sendIt', 'launchAtLogin', 'customHotkey', 'avoidBluetooth'];
const SIZES = ['customModes', 'dictionaryTerms', 'snippets', 'corrections'];
const ENV_FIELDS = ['appVersion', 'macOS', 'chip', 'memoryGB', 'language', 'cleanupLevel', 'modelTier',
  'sttBackend', 'daysSinceInstall'];

const pct = (a, b) => (b > 0 ? Math.round((1000 * a) / b) / 10 : null);
const per = (a, b) => (b > 0 ? Math.round((100 * a) / b) / 100 : null);
const dictationsOf = (r) => (r.data.usage && r.data.usage.dictations) || 0;
const active = (r) => dictationsOf(r) > 0;

/** The chip object as one label: {family: "M3", tier: "Pro"} -> "M3 Pro". */
export function chipLabel(chip) {
  if (!chip || typeof chip !== 'object') return undefined;
  return `${chip.family}${chip.tier ? ' ' + chip.tier : ''}`;
}

const envValue = (env, field) => (field === 'chip' ? chipLabel(env.chip) : env[field]);

function tally(map, key, n = 1) {
  if (key === undefined || key === null) return;
  map.set(String(key), (map.get(String(key)) || 0) + n);
}

function sorted(map) {
  return [...map.entries()].map(([value, count]) => ({ value, count })).sort((a, b) => b.count - a.count || (a.value < b.value ? -1 : 1));
}

function series(fromDay, toDay, fn) {
  const out = [];
  for (let n = fromDay; n <= toDay; n++) out.push({ day: dayString(n), value: fn(dayString(n), n) });
  return out;
}

export function summarize({ rows, installs, dayTotals, today }) {
  const since30 = dayString(today - 29);
  const recent = rows.filter((r) => r.day >= since30);
  const activeRecent = recent.filter(active);
  const activeIds = (from) => new Set(rows.filter((r) => r.day >= from && active(r)).map((r) => r.id));

  // Growth
  const totalsByDay = new Map(dayTotals.map((t) => [t.day, t]));
  const firstByDay = new Map();
  for (const i of installs) tally(firstByDay, i.firstDay);
  const weekly = [];
  for (let w = weekStart(today) - 7 * 11; w <= weekStart(today); w += 7) {
    const from = dayString(w), to = dayString(w + 6);
    weekly.push({ week: from, value: new Set(rows.filter((r) => r.day >= from && r.day <= to && active(r)).map((r) => r.id)).size });
  }
  const activeDays = new Map();
  for (const r of rows) if (active(r)) {
    if (!activeDays.has(r.id)) activeDays.set(r.id, new Set());
    activeDays.get(r.id).add(parseDay(r.day));
  }
  const cohorts = new Map();
  for (const i of installs) {
    const first = parseDay(i.firstDay);
    if (first === null || first < weekStart(today) - 7 * 11) continue;
    const key = dayString(weekStart(first));
    if (!cohorts.has(key)) cohorts.set(key, { week: key, installs: 0, d1: [0, 0], d7: [0, 0], d30: [0, 0] });
    const c = cohorts.get(key);
    c.installs++;
    const days = activeDays.get(i.id) || new Set();
    const hit = (from, to) => { for (let n = first + from; n <= first + to; n++) if (days.has(n)) return true; return false; };
    // [retained, eligible]: only installs old enough to have reached the window count.
    for (const [k, from, to] of [['d1', 1, 1], ['d7', 7, 13], ['d30', 30, 36]]) {
      if (first + to <= today) { c[k][1]++; if (hit(from, to)) c[k][0]++; }
    }
  }
  const growth = {
    activeNow: { daily: activeIds(dayString(today - 1)).size, weekly: activeIds(dayString(today - 6)).size, monthly: activeIds(since30).size },
    dailyActive: series(today - 89, today, (d) => (totalsByDay.get(d) || {}).active || 0),
    weeklyActive: weekly,
    newInstalls: series(today - 89, today, (d) => firstByDay.get(d) || 0),
    retention: [...cohorts.values()].sort((a, b) => (a.week < b.week ? -1 : 1)).map((c) => ({
      week: c.week, installs: c.installs,
      d1: pct(...c.d1), d7: pct(...c.d7), d30: pct(...c.d30),
    })),
  };

  // Engagement
  const wpmBuckets = new Map();
  for (const i of installs) {
    if (!(i.wpm > 0) || !(i.lastActiveDay >= since30)) continue;
    const lo = Math.min(300, Math.floor(i.wpm / 20) * 20);
    tally(wpmBuckets, lo >= 300 ? '300+' : `${lo}-${lo + 19}`);
  }
  const modes = new Map(), languages = new Map();
  for (const r of recent) {
    for (const [k, v] of Object.entries((r.data.usage || {}).modes || {})) tally(modes, k, v);
    for (const [k, v] of Object.entries((r.data.usage || {}).languages || {})) tally(languages, k, v);
  }
  const engagement = {
    perActiveUserDay: series(today - 29, today, (d) => {
      const day = rows.filter((r) => r.day === d && active(r));
      return {
        dictations: per(day.reduce((a, r) => a + dictationsOf(r), 0), day.length),
        words: per(day.reduce((a, r) => a + (r.data.usage.words || 0), 0), day.length),
      };
    }),
    wpm: [...wpmBuckets.entries()].map(([value, count]) => ({ value, count }))
      .sort((a, b) => parseInt(a.value, 10) - parseInt(b.value, 10)),
    modes: sorted(modes),
    languages: sorted(languages),
  };

  // Features (last 30 days, active user-days only)
  const users = new Set(activeRecent.map((r) => r.id));
  const features = FEATURES.map((f) => {
    const usersWith = new Set(activeRecent.filter((r) => ((r.data.features || {})[f] || 0) > 0).map((r) => r.id));
    const uses = activeRecent.reduce((a, r) => a + ((r.data.features || {})[f] || 0), 0);
    return { feature: f, adoptionPct: pct(usersWith.size, users.size), usesPerActiveDay: per(uses, activeRecent.length) };
  });
  const imports = new Map();
  for (const r of recent) for (const [k, v] of Object.entries((r.data.features || {}).importedFrom || {})) tally(imports, k, v);

  // Quality (last 30 days)
  const latencyBy = (field) => {
    const groups = new Map();
    for (const r of recent) {
      const key = envValue(r.data.env || {}, field);
      const lat = r.data.latencyMs;
      if (key === undefined || !lat) continue;
      if (!groups.has(key)) groups.set(key, { n: 0, sums: {}, counts: {} });
      const g = groups.get(key);
      g.n++;
      for (const k of LATENCY) if (k in lat) { g.sums[k] = (g.sums[k] || 0) + lat[k]; g.counts[k] = (g.counts[k] || 0) + 1; }
    }
    return [...groups.entries()].map(([value, g]) => ({
      value: String(value), days: g.n,
      ...Object.fromEntries(LATENCY.map((k) => [k, g.counts[k] ? Math.round(g.sums[k] / g.counts[k]) : null])),
    })).sort((a, b) => b.days - a.days);
  };
  const dictations = recent.reduce((a, r) => a + dictationsOf(r), 0);
  const outcomeSum = (k) => recent.reduce((a, r) => a + ((r.data.outcomes || {})[k] || 0), 0);
  const errorSum = (k) => recent.reduce((a, r) => a + (((r.data.outcomes || {}).errors || {})[k] || 0), 0);
  const dl = (k) => recent.reduce((a, r) => a + ((r.data.downloads || {})[k] || 0), 0);
  const reportedCrash = recent.filter((r) => 'crashedLastSession' in r.data);
  const quality = {
    latencyByChip: latencyBy('chip'),
    latencyByModelTier: latencyBy('modelTier'),
    per100Dictations: Object.fromEntries([
      ...RATES.map((k) => [k, per(100 * outcomeSum(k), dictations)]),
      ...ERRORS.map((k) => [`error.${k}`, per(100 * errorSum(k), dictations)]),
    ]),
    crashRatePct: pct(reportedCrash.filter((r) => r.data.crashedLastSession).length, reportedCrash.length),
    downloadSuccessPct: pct(dl('completed'), dl('started')),
    downloads: { started: dl('started'), completed: dl('completed'), failed: dl('failed'), cancelled: dl('cancelled') },
  };

  // Environment: the latest day from each install active in the last 30 days.
  const latest = new Map();
  for (const r of recent) if (!latest.has(r.id) || latest.get(r.id).day < r.day) latest.set(r.id, r);
  const envRows = [...latest.values()].map((r) => r.data.env || {});
  const environment = Object.fromEntries(ENV_FIELDS.map((f) => {
    const m = new Map();
    for (const e of envRows) tally(m, envValue(e, f));
    return [f, sorted(m)];
  }));
  const mic = new Map();
  for (const r of recent) for (const [k, v] of Object.entries(r.data.mic || {})) tally(mic, k, v);
  const insert = new Map();
  for (const r of recent) for (const [k, v] of Object.entries(r.data.insertMethod || {})) tally(insert, k, v);
  environment.micUses = sorted(mic);
  environment.insertMethodUses = sorted(insert);
  environment.settingsOnPct = Object.fromEntries(SETTINGS.map((k) => {
    const known = envRows.filter((e) => e.settings && k in e.settings);
    return [k, pct(known.filter((e) => e.settings[k]).length, known.length)];
  }));
  environment.sizes = Object.fromEntries(SIZES.map((k) => {
    const m = new Map();
    for (const e of envRows) tally(m, e.sizes && e.sizes[k]);
    return [k, sorted(m)];
  }));
  environment.installs = envRows.length;

  return {
    growth,
    engagement,
    features: { perFeature: features, activeUsers: users.size, activeUserDays: activeRecent.length, imports: sorted(imports) },
    quality,
    environment,
  };
}
