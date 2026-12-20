// Psyflow API: the opt-in leaderboard and opt-in usage stats, backed by D1.
//
// Nothing here stores or logs IP addresses, headers or request bodies. The only headers read
// are Content-Type and Content-Length (to reject bad requests) and Authorization on the
// owner-only /v1/admin endpoints.

import {
  LIMITS, BADGES, validateReport, validateBoardQuery, validateName, nameCandidates,
  isUUID, dayString, todayNumber, topPercent, keepFrom, withRanks, nameKey, weekStart, paidMonths,
  scorecardBadge,
} from './lib.mjs';
import { validateUsage } from './usage-schema.mjs';
import { summarize } from './admin-summary.mjs';

const PUBLIC_MAX_AGE = 300;
const memo = new Map(); // cache key -> { expires, body }, per isolate

export default {
  async fetch(request, env, ctx) {
    try {
      return await route(request, env, ctx);
    } catch {
      // Deliberately not logged.
      return json({ error: 'internal error' }, 500);
    }
  },
};

async function route(request, env, ctx) {
  const url = new URL(request.url);
  const method = request.method;
  const path = url.pathname;

  if (method === 'OPTIONS') return preflight(path);

  switch (path) {
    case '/v1/leaderboard': {
      if (method !== 'GET') return notAllowed('GET');
      const q = boardQuery(url);
      if (!q.ok) return json({ error: q.error }, 400, publicHeaders(0));
      // Key on the validated params only, so extra query params can't bust the cache.
      const key = `${url.origin}/v1/leaderboard?range=${q.range}&sort=${q.sort}&chip=${q.chip ?? ''}&tier=${q.tier ?? '*'}`;
      return cachedGet(key, ctx, () => board(env, q));
    }
    case '/v1/me':
      if (method === 'GET') return me(url, env);
      if (method === 'DELETE') return leave(request, env);
      return notAllowed('GET, DELETE');
    case '/v1/name':
      return method === 'POST' ? join(request, env) : notAllowed('POST');
    case '/v1/name/check':
      return method === 'GET' ? checkName(url, env) : notAllowed('GET');
    case '/v1/report':
      return method === 'POST' ? report(request, env) : notAllowed('POST');
    case '/v1/platform':
      if (method !== 'GET') return notAllowed('GET');
      return cachedGet(`${url.origin}/v1/platform`, ctx, () => platform(env));
    case '/v1/usage':
      if (method === 'POST') return usageReport(request, env);
      if (method === 'DELETE') return usageDelete(request, env);
      return notAllowed('POST, DELETE');
    case '/v1/admin/usage':
      if (method !== 'GET') return notAllowed('GET');
      return (await isAdmin(request, env)) ? adminJson(await usageSummary(env)) : adminDenied(env);
    case '/v1/admin/moderate':
      if (method !== 'POST') return notAllowed('POST');
      return (await isAdmin(request, env)) ? moderate(request, env) : adminDenied(env);
    case '/v1/badge/scorecard':
      if (method !== 'GET') return notAllowed('GET');
      return cachedGet(`${url.origin}/v1/badge/scorecard`, ctx, async () => scorecardBadge((await scorecard(env))?.score));
    case '/v1/scorecard':
      if (method !== 'GET') return notAllowed('GET');
      return cachedGet(`${url.origin}/v1/scorecard`, ctx, async () => (await scorecard(env)) ?? { ok: false });
    default:
      return json({ error: 'not found' }, 404);
  }
}

function boardQuery(url) {
  const p = url.searchParams;
  return validateBoardQuery(p.get('range'), p.get('sort'), p.get('chip'), p.get('tier'));
}

// Leaderboard: POST /v1/name  {installId, displayName}

async function join(request, env) {
  const body = await readJson(request);
  if (body instanceof Response) return body;
  if (!body || typeof body !== 'object' || Array.isArray(body)) return json({ error: 'body must be a JSON object' }, 400);
  for (const k of Object.keys(body)) {
    if (k !== 'installId' && k !== 'displayName') return json({ error: `unknown field: ${k.slice(0, 32)}` }, 400);
  }
  if (!isUUID(body.installId)) return json({ error: 'installId must be a random UUID (v4)' }, 400);

  // Free names held by installs that joined but never reported.
  const cutoff = dayString(todayNumber(Date.now()) - LIMITS.unreportedTTLDays);
  await env.DB.prepare('DELETE FROM installs WHERE reports = 0 AND banned = 0 AND created_day < ?1').bind(cutoff).run();

  const r = await assignName(env, body.installId.toLowerCase(), body.displayName);
  if (r.ok) return json({ ok: true, displayName: r.name }, 200);
  const out = { error: r.error, code: r.code };
  if (r.suggestion) out.suggestion = r.suggestion;
  return json(out, r.status);
}

// GET /v1/name/check?name=...  For the join form; no ID is sent.
async function checkName(url, env) {
  const v = validateName(url.searchParams.get('name') || '');
  if (!v.ok) return json({ available: false, code: v.code, error: v.error }, 200);
  const row = await env.DB.prepare('SELECT 1 AS x FROM installs WHERE name_key = ?1').bind(v.key).first();
  if (!row) return json({ available: true, name: v.name }, 200);
  return json({ available: false, code: 'taken', error: 'that name is taken', suggestion: await freeVariant(env, v.name) }, 200);
}

async function assignName(env, id, raw) {
  const v = validateName(raw);
  if (!v.ok) return { ok: false, status: 422, code: v.code, error: v.error };

  const row = await env.DB.prepare('SELECT name, name_key, banned FROM installs WHERE install_id = ?1').bind(id).first();
  if (row && row.banned) return { ok: false, status: 403, code: 'banned', error: 'this install is off the leaderboard' };
  if (row && row.name_key === v.key) return { ok: true, name: row.name };
  if (row && row.name_key) return { ok: false, status: 409, code: 'already_set', error: 'name already set' };

  try {
    const res = await env.DB.prepare(
      `INSERT INTO installs (install_id, name, name_key, created_day) VALUES (?1, ?2, ?3, ?4)
       ON CONFLICT (install_id) DO UPDATE SET name = excluded.name, name_key = excluded.name_key
       WHERE installs.name_key IS NULL AND installs.banned = 0`
    ).bind(id, v.name, v.key, dayString(todayNumber(Date.now()))).run();
    if (res.meta && res.meta.changes === 0) return { ok: false, status: 409, code: 'already_set', error: 'name already set' };
  } catch (e) {
    if (!/UNIQUE/i.test(String(e && e.message))) throw e;
    return { ok: false, status: 409, code: 'taken', error: 'that name is taken', suggestion: await freeVariant(env, v.name) };
  }
  return { ok: true, name: v.name };
}

async function freeVariant(env, name) {
  const candidates = nameCandidates(name);
  if (!candidates.length) return null;
  const marks = candidates.map((_, i) => `?${i + 1}`).join(', ');
  const { results } = await env.DB
    .prepare(`SELECT name_key FROM installs WHERE name_key IN (${marks})`)
    .bind(...candidates.map((c) => c.key))
    .all();
  const taken = new Set(results.map((r) => r.name_key));
  const free = candidates.find((c) => !taken.has(c.key));
  return free ? free.name : null;
}

// Leaderboard: POST /v1/report

async function report(request, env) {
  const body = await readJson(request, LIMITS.maxReportBodyBytes);
  if (body instanceof Response) return body;

  const now = Date.now();
  const v = validateReport(body, now);
  if (!v.ok) return json({ error: v.error }, 400);
  const r = v.value;
  const nowSec = Math.floor(now / 1000);

  const select = `SELECT banned, last_report_at, backfill_at, backfill_n, created_day, history_import
                  FROM installs WHERE install_id = ?1`;
  let row = await env.DB.prepare(select).bind(r.installId).first();
  if (!row) {
    // Lost row (e.g. the database was reset): rejoin under the name the app holds.
    if (!r.displayName) return json({ error: 'not on the leaderboard', code: 'not_joined' }, 404);
    const named = await assignName(env, r.installId, r.displayName);
    if (!named.ok) return json({ error: named.error, code: named.code, suggestion: named.suggestion }, named.status);
    row = await env.DB.prepare(select).bind(r.installId).first();
  }
  if (row.banned) return json({ error: 'this install is off the leaderboard', code: 'banned' }, 403);
  // Backfill batches (the full history sent after joining) have their own allowance; anything
  // else is one report a minute. Either way days are replaced, never added twice.
  let backfillAt = row.backfill_at;
  let backfillN = row.backfill_n || 0;
  if (r.backfill) {
    if (!backfillAt || nowSec - backfillAt >= LIMITS.backfillWindowSec) { backfillAt = nowSec; backfillN = 0; }
    if (backfillN >= LIMITS.backfillPerHour) {
      const wait = LIMITS.backfillWindowSec - (nowSec - backfillAt);
      return json({ error: 'too many backfill batches this hour', retryAfter: wait }, 429, { 'retry-after': String(wait) });
    }
    backfillN++;
  } else if (row.last_report_at && nowSec - row.last_report_at < LIMITS.reportGapSec) {
    const wait = LIMITS.reportGapSec - (nowSec - row.last_report_at);
    return json({ error: 'one report a minute', retryAfter: wait }, 429, { 'retry-after': String(wait) });
  }

  // Days before the join window don't count, unless the owner granted a history import.
  const floor = keepFrom(row.created_day, row.history_import);
  const kept = r.days.filter((d) => d.n >= floor);

  // Days replace what's stored, so the all-time totals move by the difference.
  const { results: old } = kept.length ? await env.DB
    .prepare('SELECT day, words, minutes_saved FROM daily WHERE install_id = ?1 AND day >= ?2 AND day <= ?3')
    .bind(r.installId, kept[0].day, kept[kept.length - 1].day)
    .all() : { results: [] };
  const before = new Map(old.map((o) => [o.day, o]));
  let delta = 0;
  let minutesDelta = 0;
  for (const d of kept) {
    const was = before.get(d.day);
    delta += d.words - (was ? was.words : 0);
    if (d.minutes !== null) minutesDelta += d.minutes - (was ? was.minutes_saved : 0);
  }

  const stmts = kept.map((d) => env.DB.prepare(
    `INSERT INTO daily (install_id, day, words, minutes_saved) VALUES (?1, ?2, ?3, COALESCE(?4, 0))
     ON CONFLICT (install_id, day) DO UPDATE SET words = excluded.words,
       minutes_saved = CASE WHEN ?4 IS NULL THEN minutes_saved ELSE ?4 END`
  ).bind(r.installId, d.day, d.words, d.minutes));
  stmts.push(env.DB.prepare(
    `UPDATE installs SET
       total_words = MAX(0, total_words + ?2),
       total_minutes = MAX(0, total_minutes + ?9),
       wpm = CASE WHEN ?3 > 0 THEN ?3 ELSE wpm END,
       streak = ?4,
       local_today = MAX(COALESCE(local_today, ''), ?5),
       reports = reports + 1,
       last_report_at = CASE WHEN ?10 THEN last_report_at ELSE ?6 END,
       backfill_at = ?11,
       backfill_n = ?12,
       history_complete = CASE WHEN ?13 AND history_import = 1 THEN 1 ELSE history_complete END,
       chip_family = ?7,
       chip_tier = ?8
     WHERE install_id = ?1`
  ).bind(r.installId, delta, r.wpm, r.streak, r.localToday, nowSec,
    r.chip ? r.chip.family : null, r.chip ? r.chip.tier : null, minutesDelta,
    r.backfill ? 1 : 0, backfillAt, backfillN, r.backfillComplete ? 1 : 0));
  await env.DB.batch(stmts);

  return json({ ok: true, accepted: { days: kept.length, dropped: r.days.length - kept.length, wpm: r.wpm, streak: r.streak } }, 200);
}

// Leaderboard: DELETE /v1/me  {installId}

async function leave(request, env) {
  const body = await readJson(request);
  if (body instanceof Response) return body;
  if (!body || !isUUID(body.installId)) return json({ error: 'installId must be a random UUID (v4)' }, 400);
  const id = body.installId.toLowerCase();
  // A banned install keeps its row, so leaving and rejoining with the same ID doesn't lift the ban.
  await env.DB.batch([
    env.DB.prepare('DELETE FROM daily WHERE install_id = ?1').bind(id),
    env.DB.prepare('DELETE FROM installs WHERE install_id = ?1 AND banned = 0').bind(id),
    env.DB.prepare('UPDATE installs SET total_words = 0, wpm = 0, streak = 0 WHERE install_id = ?1').bind(id),
  ]);
  return json({ ok: true }, 200);
}

// Leaderboard: board queries

const SORT_COLUMN = { words: 'words', wpm: 'wpm', streak: 'streak', time: 'minutes' };

/**
 * The ranked set for a board as a CTE, with its bind values. With a chip filter only installs
 * showing that chip are in it, so ranks are within the filter.
 */
function boardSource(q, today) {
  // A streak counts only if the app reported it today or yesterday (its local dates).
  const binds = [dayString(today - 1)];
  const streak = 'CASE WHEN i.local_today >= ?1 THEN i.streak ELSE 0 END';
  const cols = `i.install_id, i.name, i.wpm AS wpm, ${streak} AS streak, i.chip_family, i.chip_tier, i.badge`;
  let filter = '';
  if (q.chip) {
    binds.push(q.chip);
    filter += ` AND i.chip_family = ?${binds.length}`;
    if (q.tier !== null && q.tier !== undefined) {
      binds.push(q.tier);
      filter += ` AND i.chip_tier = ?${binds.length}`;
    }
  }
  if (q.range === 'all') {
    return {
      sql: `SELECT ${cols}, i.total_words AS words, i.total_minutes AS minutes FROM installs i
            WHERE i.name IS NOT NULL AND i.total_words > 0${filter}`,
      binds,
    };
  }
  if (q.range === 'today') {
    return {
      sql: `SELECT ${cols}, d.words AS words, d.minutes_saved AS minutes
            FROM installs i JOIN daily d ON d.install_id = i.install_id AND d.day = i.local_today
            WHERE i.name IS NOT NULL AND i.local_today >= ?1 AND d.words > 0${filter}`,
      binds,
    };
  }
  // Last 7 or 30 days of each install's own calendar, ending on the local date it last
  // reported (when that's within a day of the server's UTC date), so the window doesn't lose
  // a day in the evening west of UTC or gain one east of it.
  const span = q.range === 'week' ? 6 : 29;
  binds.push(dayString(today - span - 1), dayString(today + 1), dayString(today));
  const [lo, hi, now] = [binds.length - 2, binds.length - 1, binds.length];
  const anchor = `CASE WHEN i.local_today BETWEEN ?1 AND ?${hi} THEN i.local_today ELSE ?${now} END`;
  return {
    sql: `SELECT ${cols}, SUM(d.words) AS words, SUM(d.minutes_saved) AS minutes
          FROM daily d JOIN installs i ON i.install_id = d.install_id
          WHERE i.name IS NOT NULL AND d.day >= ?${lo} AND d.day >= date(${anchor}, '-${span} days')${filter}
          GROUP BY i.install_id HAVING SUM(d.words) > 0`,
    binds,
  };
}

function chipOf(row) {
  return row.chip_family ? { family: row.chip_family, tier: row.chip_tier || '' } : null;
}

async function board(env, q) {
  const col = SORT_COLUMN[q.sort];
  const src = boardSource(q, todayNumber(Date.now()));
  const n = src.binds.length;
  const [{ results }, count, { results: chipRows }] = await Promise.all([
    env.DB.prepare(
      `WITH b AS (${src.sql}) SELECT name, words, minutes, wpm, streak, chip_family, chip_tier, badge FROM b WHERE ${col} > 0
       ORDER BY ${col} DESC, words DESC, name ASC LIMIT ?${n + 1}`
    ).bind(...src.binds, LIMITS.boardSize).all(),
    env.DB.prepare(`WITH b AS (${src.sql}) SELECT COUNT(*) AS n FROM b WHERE ${col} > 0`).bind(...src.binds).first(),
    // Chips anyone on the board shows, for the filter menu.
    env.DB.prepare(
      `SELECT DISTINCT chip_family AS family, chip_tier AS tier FROM installs
       WHERE name IS NOT NULL AND chip_family IS NOT NULL AND total_words > 0`
    ).all(),
  ]);
  const families = new Map();
  for (const c of chipRows) {
    if (!families.has(c.family)) families.set(c.family, new Set());
    families.get(c.family).add(c.tier || '');
  }
  const order = (f) => (f === 'Apple' ? 99 : Number(f.slice(1)));
  const tierOrder = (t) => ['', 'Pro', 'Max', 'Ultra'].indexOf(t);
  return {
    range: q.range,
    sort: q.sort,
    chip: q.chip,
    tier: q.tier,
    total: count.n,
    entries: withRanks(results, col).map((r) => ({
      rank: r.rank, name: r.name, words: r.words, minutesSaved: round1(r.minutes), wpm: r.wpm, streak: r.streak, chip: chipOf(r),
      ...(r.badge ? { badge: r.badge } : {}),
    })),
    chips: [...families.entries()].sort((a, b) => order(a[0]) - order(b[0]))
      .map(([family, tiers]) => ({ family, tiers: [...tiers].sort((a, b) => tierOrder(a) - tierOrder(b)) })),
    updatedAt: new Date().toISOString(),
  };
}

async function rankOf(env, q, id) {
  const col = SORT_COLUMN[q.sort];
  const src = boardSource(q, todayNumber(Date.now()));
  const n = src.binds.length;
  const row = await env.DB.prepare(
    `WITH b AS (${src.sql})
     SELECT m.words, m.minutes, m.wpm, m.streak, m.${col} AS v,
            (SELECT COUNT(*) FROM b x WHERE x.${col} > m.${col}) + 1 AS rank,
            (SELECT COUNT(*) FROM b x WHERE x.${col} > 0) AS total
     FROM b m WHERE m.install_id = ?${n + 1}`
  ).bind(...src.binds, id).first();
  if (!row || !(row.v > 0)) {
    const t = await env.DB.prepare(`WITH b AS (${src.sql}) SELECT COUNT(*) AS n FROM b WHERE ${col} > 0`).bind(...src.binds).first();
    return { rank: null, total: t.n, words: row ? row.words : 0, minutes: row ? row.minutes : 0, wpm: row ? row.wpm : 0, streak: row ? row.streak : 0 };
  }
  return { rank: row.rank, total: row.total, words: row.words, minutes: row.minutes, wpm: row.wpm, streak: row.streak };
}

function round1(x) {
  return Math.round((x || 0) * 10) / 10;
}

// Leaderboard: GET /v1/me?installId=...&range=...&sort=...

async function me(url, env) {
  const id = url.searchParams.get('installId');
  if (!isUUID(id)) return json({ error: 'installId must be a random UUID (v4)' }, 400);
  const q = boardQuery(url);
  if (!q.ok) return json({ error: q.error }, 400);
  const installId = id.toLowerCase();

  const row = await env.DB.prepare(
    'SELECT name, banned, chip_family, chip_tier, badge, history_import, history_complete FROM installs WHERE install_id = ?1'
  ).bind(installId).first();
  if (!row) return json({ error: 'not on the leaderboard', code: 'not_joined' }, 404);
  if (row.banned) return json({ error: 'this install is off the leaderboard', code: 'banned' }, 403);

  const mine = await rankOf(env, q, installId);
  const speed = await rankOf(env, { range: 'all', sort: 'wpm' }, installId);
  return json({
    name: row.name,
    chip: chipOf(row),
    ...(row.badge ? { badge: row.badge } : {}),
    // The app re-sends its full history when import is granted and not yet complete.
    historyImport: row.history_import === 1,
    historyComplete: row.history_complete === 1,
    range: q.range,
    sort: q.sort,
    rank: mine.rank,
    total: mine.total,
    words: mine.words,
    minutesSaved: round1(mine.minutes),
    wpm: mine.wpm,
    streak: mine.streak,
    wpmTopPercent: topPercent(speed.rank, speed.total),
  }, 200);
}

// Usage stats: POST /v1/usage, DELETE /v1/usage

const USAGE_SUMS = ['words', 'dictations', 'minutes_saved', 'tokens', 'cloud_usd'];

function usageNumbers(data) {
  const u = data.usage || {};
  return {
    words: u.words || 0,
    dictations: u.dictations || 0,
    minutes_saved: u.minutesSaved || 0,
    tokens: u.tokens || 0,
    cloud_usd: u.cloudCostUSD || 0,
  };
}

async function usageReport(request, env) {
  const body = await readJson(request, LIMITS.maxUsageBodyBytes);
  if (body instanceof Response) return body;
  const now = Date.now();
  const v = validateUsage(body, now);
  if (!v.ok) return json({ error: v.error }, 400);
  const { usageId: id, days } = v.value;
  const nowSec = Math.floor(now / 1000);
  const today = todayNumber(now);

  const row = await env.DB.prepare('SELECT last_report_at FROM usage_installs WHERE usage_id = ?1').bind(id).first();
  if (row && row.last_report_at && nowSec - row.last_report_at < LIMITS.usageIntervalSec) {
    return json({ error: 'one report per hour' }, 429);
  }

  // Days replace what's stored, so every running total moves by the difference.
  const marks = days.map((_, i) => `?${i + 2}`).join(', ');
  const { results: old } = await env.DB
    .prepare(`SELECT day, ${USAGE_SUMS.join(', ')} FROM usage_daily WHERE usage_id = ?1 AND day IN (${marks})`)
    .bind(id, ...days.map((d) => d.day)).all();
  const before = new Map(old.map((o) => [o.day, o]));

  const stmts = [];
  const total = Object.fromEntries(USAGE_SUMS.map((k) => [k, 0]));
  for (const d of days) {
    const cur = usageNumbers(d.data);
    const was = before.get(d.day) || Object.fromEntries(USAGE_SUMS.map((k) => [k, 0]));
    const delta = Object.fromEntries(USAGE_SUMS.map((k) => [k, cur[k] - was[k]]));
    const activeDelta = (cur.dictations > 0 ? 1 : 0) - (was.dictations > 0 ? 1 : 0);
    for (const k of USAGE_SUMS) total[k] += delta[k];

    stmts.push(env.DB.prepare(
      `INSERT INTO usage_daily (usage_id, day, payload, words, dictations, minutes_saved, tokens, cloud_usd)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
       ON CONFLICT (usage_id, day) DO UPDATE SET payload = excluded.payload, words = excluded.words,
         dictations = excluded.dictations, minutes_saved = excluded.minutes_saved,
         tokens = excluded.tokens, cloud_usd = excluded.cloud_usd`
    ).bind(id, d.day, JSON.stringify(d.data), cur.words, cur.dictations, cur.minutes_saved, cur.tokens, cur.cloud_usd));
    stmts.push(env.DB.prepare(
      `INSERT INTO usage_day_totals (day, active, words, dictations, minutes_saved, tokens, cloud_usd)
       VALUES (?1, MAX(0, ?2), MAX(0, ?3), MAX(0, ?4), MAX(0, ?5), MAX(0, ?6), MAX(0, ?7))
       ON CONFLICT (day) DO UPDATE SET active = MAX(0, active + ?2), words = MAX(0, words + ?3),
         dictations = MAX(0, dictations + ?4), minutes_saved = MAX(0, minutes_saved + ?5),
         tokens = MAX(0, tokens + ?6), cloud_usd = MAX(0, cloud_usd + ?7)`
    ).bind(d.day, activeDelta, delta.words, delta.dictations, delta.minutes_saved, delta.tokens, delta.cloud_usd));
  }

  const last = days[days.length - 1];
  const lastActive = [...days].reverse().find((d) => usageNumbers(d.data).dictations > 0);
  const wpm = (last.data.usage && last.data.usage.wpm) || 0;
  stmts.push(env.DB.prepare(
    `INSERT INTO usage_installs (usage_id, first_day, last_day, last_active_day, words, dictations, minutes_saved,
                                 tokens, cloud_usd, wpm, last_report_at)
     VALUES (?1, ?2, ?3, ?4, MAX(0, ?5), MAX(0, ?6), MAX(0, ?7), MAX(0, ?8), MAX(0, ?9), ?10, ?11)
     ON CONFLICT (usage_id) DO UPDATE SET
       first_day = MIN(first_day, excluded.first_day),
       last_day = MAX(last_day, excluded.last_day),
       last_active_day = MAX(COALESCE(last_active_day, ''), COALESCE(excluded.last_active_day, '')),
       words = MAX(0, words + ?5), dictations = MAX(0, dictations + ?6), minutes_saved = MAX(0, minutes_saved + ?7),
       tokens = MAX(0, tokens + ?8), cloud_usd = MAX(0, cloud_usd + ?9),
       wpm = CASE WHEN ?10 > 0 THEN ?10 ELSE wpm END,
       last_report_at = excluded.last_report_at`
  ).bind(id, days[0].day, last.day, lastActive ? lastActive.day : null,
    total.words, total.dictations, total.minutes_saved, total.tokens, total.cloud_usd, wpm, nowSec));
  stmts.push(env.DB.prepare('DELETE FROM usage_daily WHERE usage_id = ?1 AND day < ?2')
    .bind(id, dayString(today - LIMITS.keepUsageDays)));
  await env.DB.batch(stmts);

  // Subscription months: recheck every Monday-to-Sunday week the report touched. Months
  // are only ever added, so later pruning of daily rows can't take one away.
  const weeks = [...new Set(days.map((d) => weekStart(d.n)))];
  const lo = dayString(Math.min(...weeks)), hi = dayString(Math.max(...weeks) + 6);
  const { results: weekRows } = await env.DB
    .prepare('SELECT day, words FROM usage_daily WHERE usage_id = ?1 AND day >= ?2 AND day <= ?3')
    .bind(id, lo, hi).all();
  const months = paidMonths(weekRows);
  if (months.length) {
    await env.DB.batch(months.map((m) => env.DB
      .prepare('INSERT OR IGNORE INTO usage_paid_months (usage_id, month) VALUES (?1, ?2)').bind(id, m)));
  }
  return json({ ok: true }, 200);
}

async function usageDelete(request, env) {
  const body = await readJson(request);
  if (body instanceof Response) return body;
  if (!body || !isUUID(body.usageId)) return json({ error: 'usageId must be a random UUID (v4)' }, 400);
  const id = body.usageId.toLowerCase();
  // Take this ID's days back out of the per-day platform totals first.
  const { results: rows } = await env.DB
    .prepare(`SELECT day, ${USAGE_SUMS.join(', ')} FROM usage_daily WHERE usage_id = ?1`).bind(id).all();
  const stmts = rows.map((r) => env.DB.prepare(
    `UPDATE usage_day_totals SET active = MAX(0, active - ?2), words = MAX(0, words - ?3),
       dictations = MAX(0, dictations - ?4), minutes_saved = MAX(0, minutes_saved - ?5),
       tokens = MAX(0, tokens - ?6), cloud_usd = MAX(0, cloud_usd - ?7) WHERE day = ?1`
  ).bind(r.day, r.dictations > 0 ? 1 : 0, r.words, r.dictations, r.minutes_saved, r.tokens, r.cloud_usd));
  stmts.push(
    env.DB.prepare('DELETE FROM usage_daily WHERE usage_id = ?1').bind(id),
    env.DB.prepare('DELETE FROM usage_installs WHERE usage_id = ?1').bind(id),
    env.DB.prepare('DELETE FROM usage_paid_months WHERE usage_id = ?1').bind(id),
  );
  await env.DB.batch(stmts);
  return json({ ok: true }, 200);
}

// GET /v1/platform: totals across everyone who shares usage stats. Nothing per person.

async function platform(env) {
  const today = todayNumber(Date.now());
  const people = await env.DB.prepare('SELECT COUNT(*) AS n FROM usage_installs').first();
  if (people.n < LIMITS.platformMinPeople) return { ready: false, updatedAt: new Date().toISOString() };

  const todayStr = dayString(today);
  const monday = dayString(weekStart(today));
  const row = await env.DB.prepare(
    `SELECT
       (SELECT COALESCE(SUM(words), 0) FROM usage_day_totals WHERE day = ?1) AS words_today,
       (SELECT COALESCE(SUM(words), 0) FROM usage_day_totals WHERE day >= ?2) AS words_week,
       (SELECT COALESCE(SUM(minutes_saved), 0) FROM usage_day_totals WHERE day = ?1) AS minutes_today,
       (SELECT COALESCE(SUM(minutes_saved), 0) FROM usage_day_totals WHERE day >= ?2) AS minutes_week,
       (SELECT COALESCE(SUM(words), 0) FROM usage_installs) AS words_all,
       (SELECT COALESCE(SUM(minutes_saved), 0) FROM usage_installs) AS minutes_all,
       (SELECT COALESCE(SUM(tokens), 0) FROM usage_installs) AS tokens_all,
       (SELECT COALESCE(SUM(cloud_usd), 0) FROM usage_installs) AS cloud_all,
       (SELECT AVG(wpm) FROM usage_installs WHERE wpm > 0 AND last_active_day >= ?3) AS avg_wpm,
       (SELECT COUNT(*) FROM usage_installs WHERE last_active_day >= ?3) AS active30,
       (SELECT COUNT(*) FROM usage_paid_months) AS paid_months`
  ).bind(todayStr, monday, dayString(today - 29)).first();

  return {
    ready: true,
    wordsToday: row.words_today,
    wordsThisWeek: row.words_week,
    wordsAllTime: row.words_all,
    minutesSavedToday: Math.round(row.minutes_today),
    minutesSavedThisWeek: Math.round(row.minutes_week),
    minutesSavedAllTime: Math.round(row.minutes_all),
    averageWpm: row.avg_wpm ? Math.round(row.avg_wpm) : null,
    tokensAllTime: row.tokens_all,
    cloudCostSavedUSDAllTime: Math.round(row.cloud_all * 100) / 100,
    subscriptionSavedUSDAllTime: row.paid_months * LIMITS.paidPlanMonthlyUSD,
    peopleActive30d: row.active30,
    updatedAt: new Date().toISOString(),
  };
}

// Owner only

async function isAdmin(request, env) {
  const token = env.ADMIN_TOKEN;
  if (typeof token !== 'string' || token.length < 32) return false;
  const header = request.headers.get('authorization') || '';
  const given = header.startsWith('Bearer ') ? header.slice(7) : '';
  // Compare digests so the time taken doesn't depend on where the strings differ.
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest('SHA-256', enc.encode(given)),
    crypto.subtle.digest('SHA-256', enc.encode(token)),
  ]);
  const x = new Uint8Array(a), y = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0 && given.length > 0;
}

function adminDenied(env) {
  // Without a configured token the admin endpoints don't exist.
  if (typeof env.ADMIN_TOKEN !== 'string' || env.ADMIN_TOKEN.length < 32) return json({ error: 'not found' }, 404);
  return adminJson({ error: 'unauthorized' }, 401);
}

async function usageSummary(env) {
  const today = todayNumber(Date.now());
  const since = dayString(today - 89);
  const [{ results: raw }, { results: inst }, { results: totals }] = await Promise.all([
    env.DB.prepare('SELECT usage_id, day, payload FROM usage_daily WHERE day >= ?1').bind(since).all(),
    env.DB.prepare('SELECT usage_id, first_day, wpm, last_active_day FROM usage_installs').all(),
    env.DB.prepare('SELECT day, active, words, dictations FROM usage_day_totals WHERE day >= ?1').bind(since).all(),
  ]);
  const rows = raw.map((r) => ({ id: r.usage_id, day: r.day, data: JSON.parse(r.payload) }));
  const installs = inst.map((i) => ({ id: i.usage_id, firstDay: i.first_day, wpm: i.wpm, lastActiveDay: i.last_active_day }));
  return { ...summarize({ rows, installs, dayTotals: totals, today }), generatedAt: new Date().toISOString() };
}

// POST /v1/admin/moderate  {action: "remove-name" | "ban" | "unban" | "badge", name? , installId?, badge?}
// "badge" sets {badge: "creator"} or clears it with {badge: null}.
// "history" with {allow: true} keeps days before the join window; {allow: false} removes them.
async function moderate(request, env) {
  const body = await readJson(request);
  if (body instanceof Response) return body;
  if (!body || typeof body !== 'object') return adminJson({ error: 'body must be a JSON object' }, 400);
  let id = null;
  if (isUUID(body.installId)) id = body.installId.toLowerCase();
  else if (typeof body.name === 'string') {
    const row = await env.DB.prepare('SELECT install_id FROM installs WHERE name_key = ?1').bind(nameKey(body.name)).first();
    id = row ? row.install_id : null;
  }
  if (!id) return adminJson({ error: 'no such install or name' }, 404);

  if (body.action === 'history') {
    if (typeof body.allow !== 'boolean') return adminJson({ error: 'allow must be true or false' }, 400);
    const stmts = [env.DB.prepare('UPDATE installs SET history_import = ?2, history_complete = 0 WHERE install_id = ?1')
      .bind(id, body.allow ? 1 : 0)];
    if (!body.allow) {
      // Take back the days before the join window and their share of the totals.
      const inst = await env.DB.prepare('SELECT created_day FROM installs WHERE install_id = ?1').bind(id).first();
      const cut = dayString(keepFrom(inst.created_day, false));
      const old = await env.DB.prepare(
        'SELECT COALESCE(SUM(words), 0) AS w, COALESCE(SUM(minutes_saved), 0) AS m FROM daily WHERE install_id = ?1 AND day < ?2'
      ).bind(id, cut).first();
      stmts.push(
        env.DB.prepare('UPDATE installs SET total_words = MAX(0, total_words - ?2), total_minutes = MAX(0, total_minutes - ?3) WHERE install_id = ?1')
          .bind(id, old.w, old.m),
        env.DB.prepare('DELETE FROM daily WHERE install_id = ?1 AND day < ?2').bind(id, cut),
      );
    }
    await env.DB.batch(stmts);
    memo.clear();
    return adminJson({ ok: true, installId: id, historyImport: body.allow }, 200);
  }

  if (body.action === 'badge') {
    if (body.badge !== null && !BADGES.includes(body.badge)) return adminJson({ error: 'badge must be "creator" or null' }, 400);
    const res = await env.DB.prepare('UPDATE installs SET badge = ?2 WHERE install_id = ?1').bind(id, body.badge).run();
    memo.clear();
    return adminJson({ ok: true, installId: id, badge: body.badge, changed: res.meta ? res.meta.changes : null }, 200);
  }

  let sql;
  if (body.action === 'remove-name') sql = 'UPDATE installs SET name = NULL, name_key = NULL WHERE install_id = ?1';
  else if (body.action === 'ban') sql = 'UPDATE installs SET name = NULL, name_key = NULL, banned = 1 WHERE install_id = ?1';
  else if (body.action === 'unban') sql = 'UPDATE installs SET banned = 0 WHERE install_id = ?1';
  else return adminJson({ error: 'action must be remove-name, ban, unban, badge or history' }, 400);

  if (body.action === 'ban') {
    // Ban an ID even if it never joined, so it can't take a name later.
    await env.DB.prepare(
      'INSERT OR IGNORE INTO installs (install_id, banned, created_day) VALUES (?1, 1, ?2)'
    ).bind(id, dayString(todayNumber(Date.now()))).run();
  }
  const res = await env.DB.prepare(sql).bind(id).run();
  memo.clear();
  return adminJson({ ok: true, installId: id, changed: res.meta ? res.meta.changes : null }, 200);
}

// README badge and the site's Scorecard page. Serve the last report Scorecard returned, so an
// outage on their side never shows up as an error.

const SCORECARD_URL = 'https://api.scorecard.dev/projects/github.com/sai-vmax/Psyflow';

function trimScorecard(r) {
  if (!r || typeof r.score !== 'number' || !Number.isFinite(r.score) || !Array.isArray(r.checks)) return null;
  const str = (v, n) => (typeof v === 'string' ? v.slice(0, n) : '');
  return {
    ok: true,
    score: r.score,
    date: str(r.date, 40),
    commit: str(r.repo?.commit, 40),
    checks: r.checks.slice(0, 40).map((c) => ({
      name: str(c.name, 60),
      score: typeof c.score === 'number' ? c.score : -1,
      reason: str(c.reason, 300),
      url: str(c.documentation?.url, 300),
    })),
  };
}

async function scorecard(env) {
  let report = null;
  try {
    // A one-off Origin skips the copies Scorecard's CDN keeps per origin, some of which go stale.
    const res = await fetch(SCORECARD_URL, {
      headers: { 'user-agent': 'Psyflow', origin: `https://${crypto.randomUUID()}.psyflow.invalid` },
      signal: AbortSignal.timeout(4000),
    });
    if (res.ok) report = trimScorecard(await res.json());
  } catch {
    // Fall back to the stored report below.
  }
  const row = await env.DB.prepare(`SELECT value FROM meta WHERE key = 'scorecard'`).first();
  let stored = null;
  try {
    const v = row ? JSON.parse(row.value) : null;
    stored = typeof v === 'number' ? { ok: true, score: v, checks: [] } : v; // older rows held just the score
  } catch {
    stored = null;
  }
  // Never step back to an older scan if a stale copy slips through.
  if (report && stored?.date && report.date && report.date < stored.date) report = null;
  if (report) {
    await env.DB.prepare(
      `INSERT INTO meta (key, value, updated_at) VALUES ('scorecard', ?1, ?2)
       ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
       WHERE meta.value <> excluded.value`,
    ).bind(JSON.stringify(report), Date.now()).run();
    return report;
  }
  return stored;
}

// Plumbing

async function cachedGet(key, ctx, produce) {
  const now = Date.now();
  const hit = memo.get(key);
  if (hit && hit.expires > now) return new Response(hit.body, { headers: publicHeaders(PUBLIC_MAX_AGE) });

  const cache = typeof caches !== 'undefined' ? caches.default : null;
  if (cache) {
    const cached = await cache.match(key);
    if (cached) return cached;
  }

  const body = JSON.stringify(await produce());
  memo.set(key, { expires: now + PUBLIC_MAX_AGE * 1000, body });
  const res = new Response(body, { headers: publicHeaders(PUBLIC_MAX_AGE) });
  if (cache && ctx && ctx.waitUntil) ctx.waitUntil(cache.put(key, res.clone()));
  return res;
}

function publicHeaders(maxAge) {
  return {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': maxAge > 0 ? `public, max-age=${maxAge}` : 'no-store',
    'access-control-allow-origin': '*',
  };
}

// The local admin page is opened from disk, so the admin read endpoint allows any origin.
// It's useless without the token, and no cookies are involved.
function adminJson(obj, status = 200) {
  return json(obj, status, { 'access-control-allow-origin': '*' });
}

// Only the public board, platform totals and the admin read endpoint are open to browsers. Everything else
// needs a JSON content type, which forces a preflight, and those preflights get no CORS headers.
function preflight(path) {
  if (path === '/v1/leaderboard' || path === '/v1/platform') {
    return new Response(null, {
      status: 204,
      headers: { 'access-control-allow-origin': '*', 'access-control-allow-methods': 'GET', 'access-control-max-age': '86400' },
    });
  }
  if (path === '/v1/admin/usage') {
    return new Response(null, {
      status: 204,
      headers: {
        'access-control-allow-origin': '*',
        'access-control-allow-methods': 'GET',
        'access-control-allow-headers': 'authorization',
        'access-control-max-age': '600',
      },
    });
  }
  return new Response(null, { status: 204 });
}

async function readJson(request, max = LIMITS.maxBodyBytes) {
  const type = request.headers.get('content-type') || '';
  if (!type.toLowerCase().startsWith('application/json')) return json({ error: 'content-type must be application/json' }, 415);
  const declared = Number(request.headers.get('content-length') || 0);
  if (declared > max) return json({ error: 'body too large' }, 413);

  const text = await readCapped(request, max);
  if (text === null) return json({ error: 'body too large' }, 413);
  try {
    return JSON.parse(text);
  } catch {
    return json({ error: 'body is not valid JSON' }, 400);
  }
}

async function readCapped(request, max) {
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > max) {
      try { await reader.cancel(); } catch { /* ignore */ }
      return null;
    }
    chunks.push(value);
  }
  const all = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) { all.set(c, at); at += c.byteLength; }
  return new TextDecoder().decode(all);
}

function notAllowed(allow) {
  return json({ error: 'method not allowed' }, 405, { allow });
}

function json(obj, status, extra = {}) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...extra },
  });
}
