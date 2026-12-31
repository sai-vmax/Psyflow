# Leaderboard and usage stats (developer notes)

Psyflow has two optional, separate opt-ins. Both are off by default, and with both off the
app sends nothing to this server. The one exception is opening the Leaderboard pane, which
loads the public "Across Psyflow" totals (a plain GET with no ID, the same data the web page
shows).

- **Leaderboard**: a public board. The person joins under a display name they pick.
- **Anonymous usage stats**: numbers for the project owner (which defaults to pick, what
  breaks, what gets used). Only platform-wide totals are ever public.

Each has its own random ID. The two IDs are never stored together, never sent in the same
request, and live in separate tables on the server.

Both run on one Cloudflare Worker with a D1 database, on the free tier. No server to look after.

```
community/
  README.md                 this file
  admin.html                owner-only dashboard, opened locally, never deployed
  gen-namefilter.mjs        builds the name filter data and the shared Swift test fixtures
  worker/
    wrangler.toml           Worker config (placeholders only)
    schema.sql              D1 tables
    name-cases.json         name test cases (node and Swift)
    subscription-cases.json subscription-month fixture (node and Swift)
    test.mjs                node community/worker/test.mjs
    src/worker.mjs          the Worker
    src/lib.mjs             leaderboard validation, name rules, subscription rule
    src/usage-schema.mjs    usage payload schema
    src/admin-summary.mjs   builds the owner dashboard
    src/namefilter.mjs      offensive-name filter
    src/blocklist/          word lists (see below)
    src/blocklist.gen.mjs   generated
docs/leaderboard/index.html                     public page (static)
Sources/psyFlow/Sharing/                        clients, name filter, generated filter data
Sources/psyFlow/UI/LeaderboardView.swift        Leaderboard pane, join form, chip badge
Sources/psyFlow/UI/PrivacySettingsSection.swift Settings section and the usage-stats toggle
```

## What the app sends

### Leaderboard

While joined, a couple of minutes after dictation stops (no later than 10 minutes into a long
stretch, and right before the Leaderboard or Activity page loads), only when something changed:

```json
{
  "appVersion" : "1.2.0",
  "chip" : { "family" : "M3", "tier" : "Pro" },
  "days" : [
    { "day" : "2026-12-17", "minutesSaved" : 34.5, "words" : 1840 },
    { "day" : "2026-12-18", "minutesSaved" : 5.1, "words" : 312 }
  ],
  "displayName" : "Night-Owl",
  "installId" : "3f2b8c1e-9a4d-4e7f-8b6a-1c2d3e4f5a6b",
  "streak" : 12,
  "wpm" : 148
}
```

- `days`: absolute words and minutes saved per local day, from the day of the last report
  (re-sent, since it may have grown) through today. Days with no words are left out, except
  today. Minutes saved use the Activity page's rule (`StatsStore.timeSaved`), one decimal.
  The server replaces each day's values, so a repeated or double-sent report can't inflate
  anything.
- History: after joining (and once after updating, for people who joined earlier) the app
  sends its whole history, oldest first, in batches of up to 400 days marked `"backfill":
  true`, the last also `"backfillComplete": true`. Backfill batches skip the hourly limit
  (up to 30 an hour); an interrupted backfill resumes where it stopped. The app always sends
  everything; the server keeps the 30 days before the join day and everything after, and
  drops older days, unless the owner granted a history import (below). The join form tells
  people when they have activity older than that.
- `wpm`: total words / total audio minutes over the last 100 dictations that have words and
  under 400 seconds of audio, rounded.
- `streak`: consecutive days with a dictation, ending today, or yesterday if today has none
  yet (the same rule as the Activity page).
- `chip`: only when "Show my Mac's chip" is on (the default when joining; changeable from
  the pane's menu). Same detection as usage stats (`UsageCounters.chip(fromBrand:)`).
  Turning it off removes the badge with the next update, within a minute.

Joining sends `{installId, displayName}` to `/v1/name`. The join form checks names with
`/v1/name/check?name=...`, which carries no ID.

### Usage stats

At most once an hour while on, and only when something changed: `{ "usageId", "days": [...] }`,
where each day is `UsageCounters.dailyPayload(for:environment:)` plus `"day"`, for each local
day since the last report (re-sent, since it may have grown) through today. The server
replaces each day's row, so a repeated report changes nothing. The tree:

- `env`: appVersion, macOS ("15.2"), chip {family, tier}, memoryGB (a class: 8, 16, 24, 32,
  48, 64, 96, 128+), language (ISO 639-1 or "other"), cleanupLevel, modelTier, sttBackend,
  settings (six on/off switches), sizes (buckets 0, 1-9, 10-49, 50+), daysSinceInstall (bucket)
- `usage`: dictations, words, audioSeconds, minutesSaved, tokens, cloudCostUSD, wpm,
  modes (built-in modes, anything custom as "custom"), languages
- `features`, `outcomes` (with `errors`), `insertMethod`, `mic`, `latencyMs` (p50/p90; keys
  may be missing), `downloads`, `crashedLastSession`

Turning it off deletes this ID's data on the server (retried hourly until it goes through)
and forgets the ID. The first check after launch is delayed by a random few minutes so it
doesn't line up with leaderboard requests.

Neither feature ever sends dictated text, app names, custom mode names, recording data or
the time of any dictation. "See what's shared" shows each payload exactly as it would go
out. The server rejects unknown keys at every level, caps every number, and only accepts
strings from fixed lists (`src/usage-schema.mjs`, kept in step with `UsageCounters.swift`).

To check the app's real payload against the server schema:

```sh
PSYFLOW_DUMP_USAGE=/tmp/usage.json swift test --filter UsageClientTests/testPayloadIsUsageCountersTreePlusIdAndDay
node -e "import('./community/worker/src/usage-schema.mjs').then(m => console.log(m.validateUsage(JSON.parse(require('fs').readFileSync('/tmp/usage.json')), Date.UTC(2026, 11, 18, 15))))"
```

## API

All bodies are JSON. POST and DELETE need `Content-Type: application/json`.

| Endpoint | Notes |
| --- | --- |
| `POST /v1/name` `{installId, displayName}` | Join. 422 `length`/`chars`/`dashes`/`letter`/`blocked`; 409 `taken` with a free `suggestion`, or `already_set`; 403 `banned`. |
| `GET /v1/name/check?name=` | `{available}` or `{available: false, code, suggestion?}`. |
| `POST /v1/report` | Leaderboard report above. 429 within a minute of the last one, with `retryAfter` in seconds (backfill batches: 30 an hour); 403 if banned. Reply says how many days were kept and dropped. |
| `GET /v1/leaderboard?range=&sort=&chip=&tier=` | Public, cached 5 min. `range` today, week, month, year or all; `sort` words, wpm, streak or time (wpm and streak only for month, year and all, 400 otherwise; time for every range). Entries include `minutesSaved` for the range. Optional `chip=M3` and `tier=base\|Pro\|Max\|Ultra`; ranks are within the filter. Top 100, `total` ranked, each entry's `chip` (or null) and `badge` (only when set), and `chips` (families and tiers on the board, for the filter). |
| `GET /v1/me?installId=&range=&sort=&chip=&tier=` | Your entry's rank and `total` for that board, `minutesSaved`, its `chip`, `badge` when set, `wpmTopPercent` among everyone ranked by speed, `historyImport` / `historyComplete` (the app re-sends its history once when import is granted and not complete), `linked` (this Mac was added to the entry with a code) and `macs`. Works from any Mac on the entry. Not cached. |
| `GET /v1/me/totals?installId=` | The entry's words and `minutesSaved` for today, week, month, year and all, plus `macs`, `wpm` and `streak`, every Mac together. For the app's Activity page. Not cached. |
| `POST /v1/link/code` `{installId}` | A one-time code (`ABCD-EFGH`, 8 characters without 0/O/1/I/L) for adding another Mac to this entry, with `expiresIn` (600 s). Any Mac on the entry can ask. 409 `full` at 5 Macs; 429 after 5 codes in an hour. Only a SHA-256 of the code is stored. |
| `POST /v1/link` `{installId, code}` | Adds this Mac to the code's entry. The code works once. 404 `bad_code` (wrong, used or expired); 409 `full` or `has_macs` (other Macs are on this Mac's own entry); 403 if banned. A Mac that had its own name gives it up and its days move to the entry. Reply: `{displayName, macs}`. |
| `DELETE /v1/me` `{installId}` | Takes this Mac off the board and deletes its rows. If other Macs share its entry they keep it; when the named Mac leaves, the next one takes over the name, badge and history grant. |
| `POST /v1/usage` | Usage report above. 429 within an hour. |
| `DELETE /v1/usage` `{usageId}` | Deletes everything for that ID and takes its days back out of the platform totals. |
| `GET /v1/platform` | Public, cached 5 min: words and minutes saved today / this week / all time, average wpm, tokens, cloud cost and subscription cost avoided, people active in 30 days. `{ready: false}` until at least 10 IDs share usage stats, so one person's numbers are never shown alone. |
| `GET /v1/admin/usage` | Owner only, see below. |
| `POST /v1/admin/moderate` | Owner only: remove-name, ban, unban, badge or history (see below). |

Several Macs: an entry is one named install plus up to four Macs added to it with a code.
Each Mac keeps its own random ID and reports only its own days, so neither overwrites the
other. The board ranks entries: `entry_daily` holds each entry's days with its Macs added
together, capped at the per-day limits (50,000 words, 960 minutes), so more Macs never count
for more than one person could dictate. Speed is each Mac's, weighted by how much was
dictated on it. The streak of a one-Mac entry is the one its app reports; with several Macs,
a day counts if any of them dictated. A Mac added to an entry gets the 30-day join window
from the day it was added, unless the entry has the owner's history grant, which covers
every Mac on it.

Leaderboard ranges: Today is each entry's own local today (the latest day any of its Macs
reported, if no older than yesterday UTC). Week and month are the last 7 and 30 days of
each entry's own calendar, ending on that same local date (or the UTC date if it's stale), and
year is January 1 of that date's year through it. All time is the sum of the entry's
combined days. Leaderboard daily rows are kept for good: they're the ledger that makes a
re-sent day replace rather than add. A streak counts only if reported today or yesterday.
Ties share a rank.

Platform ranges: "Today" and "This week" are UTC days and the ISO week (from Monday). People
share usage stats at most hourly, so today's figures trail by up to an hour plus the
5-minute cache.

Subscription cost avoided, same rule as `StatsStore.paidMonths`: each Monday-to-Sunday week
over 2,000 words earns $12 for the month its Sunday falls in. The server recomputes the
weeks a report touches and keeps earned months per usage ID permanently (they're only ever
added, and deleted only when the person turns usage stats off).

Caps (values above are clamped): 50,000 words a day, 350 wpm, 3,650-day streak, 2,000
dictations a day, 960 minutes saved a day and no more than words / 20, tokens no more than
3 per word plus one per dictation, cloud cost no more than the tokens at $30 per million.

CORS: only `/v1/leaderboard`, `/v1/platform` and the admin read endpoint answer browsers
from other origins. Everything else needs a JSON content type, which forces a preflight, and
those preflights get no CORS headers.

## Display names

- ASCII letters, digits and `-` only; 3 to 24 characters; no leading, trailing or double
  dash; at least one letter.
- Unique ignoring case and dashes only: `Night-Owl`, `nightowl` and `NIGHT-OWL` are the same
  name, `N1ght-Owl` is a different one. The stored name keeps the person's capitals and dashes.
- Picked once. To change it, leave and join again.
- A taken name gets a free suggestion (`Night-Owl-2`). A rejected name gets one generic
  message, never the word that matched.

The app runs the same checks before sending (`Sources/psyFlow/Sharing/NameFilter.swift`),
but the server decides.

### The offensive-name filter

Lists live in `worker/src/blocklist/`:

| File | Matched |
| --- | --- |
| `substring-slurs.txt`, `substring-hate.txt`, `substring-profanity.txt`, `substring-reserved.txt` | anywhere in the name |
| `word-slurs.txt`, `word-reserved.txt`, `ldnoobw-en.txt` | as a whole word of the name, a run of up to three words, or the whole name |
| `whole-reserved.txt` | only as the entire name |
| `hate-88-context.txt` | "88" is blocked only alongside one of these |
| `allowlist.txt` | known false positives, cut out before matching |
| `allow-words.txt` | whole words exempt from the word lists only ("Dick" passes, "Dickhead" doesn't) |

Before matching, a name is folded several ways: accents stripped (NFKD), Cyrillic and Greek
look-alikes mapped to Latin, lowercased, leetspeak undone (`0 1 3 4 5 7 8 @ $ !`, with `1`
tried as both `i` and `l`), separators dropped. Words are split at dashes and camelCase.
Repeated letters are tolerated: `fuuuck` matches, but `Nigeria` doesn't match a term with
a double letter. Terms with digits (`1488`) are matched with the name's digits kept.

`ldnoobw-en.txt` is an unmodified copy of the English list from
[LDNOOBW](https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words),
CC BY 4.0. Attribution and the file's checksum are in `blocklist/ldnoobw-NOTICE.txt`.

After editing any list or either fixture:

```sh
node community/gen-namefilter.mjs        # rewrites the generated JS, Swift data and Swift fixtures
node community/worker/test.mjs           # fails if the generated files are stale
swift test --filter "NameFilterTests|SubscriptionParityTests"
```

No filter is complete. The owner can also remove names by hand (below).

## Privacy, and its limits

- The Worker never reads the IP address or user agent. The only headers it looks at are
  `Content-Type`, `Content-Length` and, on the admin endpoints, `Authorization`. None are
  stored. Request bodies are never logged. `wrangler.toml` turns Workers Logs and Logpush
  off, and errors are swallowed, not logged.
- The app uses a separate ephemeral session for each feature (no cookies, no cache) and a
  plain `Psyflow` user agent.
- Leaderboard rows: install ID, display name, chip if shown, per-day words and minutes saved,
  the all-time totals, latest speed and streak, the app's last local date, the time of the
  last report (for the one-a-minute limit), the day the row was created, and for a Mac added
  to someone's entry, that entry's install ID. Per entry: the same per-day figures with its
  Macs added together. Link codes: a SHA-256 of each code, its entry and times, deleted an
  hour after it was made.
- Usage rows: the validated tree per usage ID per day, kept 400 days. Kept for good: per-ID
  running totals (words, dictations, minutes saved, tokens, cloud cost, latest wpm, first
  and last day), per-day platform totals, and earned subscription months.
- Leaving the leaderboard deletes its rows. Turning off usage stats deletes its rows and
  takes its days back out of the platform totals.
- Cloudflare, like any host, sees the connecting IP while handling a request. This code
  doesn't keep it, but that's Cloudflare's network, covered by their policies.
- Requests from the same Mac come from the same IP, so whoever runs the network (not this
  code) could in principle line them up. The random delay on usage reports makes that
  harder, not impossible.
- **The numbers are self-reported and can be faked.** Anyone can make up an ID and send
  reports within the caps. The caps keep the board plausible; they don't make it
  trustworthy. A ban stops one ID; someone determined can make another.

## Deploying (owner, one time)

You need Node.js for `npx wrangler`. All commands run from `community/worker/`.

1. Create a free Cloudflare account. When it asks for a workers.dev subdomain, pick a
   neutral one such as `psyflow-app`, not a personal name. The API URL becomes
   `https://api.<subdomain>.workers.dev`.
2. `npx wrangler login`
3. `npx wrangler d1 create psyflow-api`, then put the printed `database_id` into
   `wrangler.toml` in place of `REPLACE_WITH_DATABASE_ID`, locally only:
   `git update-index --skip-worktree community/worker/wrangler.toml`
4. `npx wrangler d1 execute psyflow-api --remote --file schema.sql`
   (`--remote` matters; without it wrangler only touches a local copy).
5. Set the admin token, a long random string you keep in your password manager:
   `openssl rand -hex 32` to make one, then `npx wrangler secret put ADMIN_TOKEN` and paste
   it. It never goes in the repo. Without it the admin endpoints answer 404.
6. `npx wrangler deploy`
7. Check: `curl "https://api.<subdomain>.workers.dev/v1/leaderboard?range=week"`
   should return an empty board.
8. Point the app and page at it, then rebuild and release:
   - `SharingServer.baseURL` in `Sources/psyFlow/Sharing/SharingServer.swift`
   - `API_BASE` in `docs/leaderboard/index.html`
   - `SharingServer.leaderboardPageURL` once the page is hosted (GitHub Pages serving
     `docs/` on sai-vmax/Psyflow gives `https://sai-vmax.github.io/Psyflow/leaderboard/`).

Until step 8 ships, the app shows both features as opening soon and sends nothing.

Local trial: `npx wrangler d1 execute psyflow-api --local --file schema.sql`, then
`npx wrangler dev`, and temporarily set the base URL to `http://localhost:8787` (the app
allows plain http only for localhost). Put a local admin token in `.dev.vars`
(`ADMIN_TOKEN=...`), which wrangler reads and git should ignore.

## Owner tools

Dashboard: open `community/admin.html` in a browser straight from disk, paste the API base
and the admin token. Panels:

- Growth: active today/7/30 days, daily active (90 days), weekly active (12 weeks), new
  installs per day, retention D1/D7/D30 by install week
- Engagement: dictations and words per active user per day, speaking-speed spread, modes,
  languages
- Features: share of active users using each feature and uses per active day, import sources
- Quality: latency p50/p90 by chip and by model tier, outcome and error rates per 100
  dictations, crash rate, download success
- Environment: app version, macOS, chip, memory, language, cleanup level, model tier, speech
  engine, install age, mic types, insert method, settings turned on, size buckets

The token stays in that tab's memory. The dashboard reads the last 90 days of raw rows, which
is fine for thousands of people; past that, add pre-aggregated tables.

Moderation:

```sh
API=https://api.<subdomain>.workers.dev
TOKEN=paste-your-admin-token

# take a name off the board (the install can join again with another name)
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"remove-name","name":"Some-Name"}'

# ban an install: removes its name, and it can't take a name or report again
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"ban","name":"Some-Name"}'

# undo a ban (by ID, since a banned install has no name)
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"unban","installId":"<id from the ban reply>"}'

# give an entry the Creator badge (a crown and "Creator" next to the name), or take it away
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"badge","name":"Some-Name","badge":"creator"}'
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"badge","name":"Some-Name","badge":null}'

# let an entry keep its whole history (days before the 30-day join window), or take it back;
# the app then re-sends its history once. Taking it back removes those days and their totals.
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"history","name":"Some-Name","allow":true}'
curl -X POST "$API/v1/admin/moderate" -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"action":"history","name":"Some-Name","allow":false}'
```

`"creator"` is the only badge value accepted. Nothing in the code or data names who holds
it; it lives only in that row of the database, so leaving the leaderboard (or joining again
under a new ID) drops it.

### Migrations

`schema.sql` is the full schema for a new database. A database created before a change gets
the matching file from `worker/migrations/`, once:

```sh
npx wrangler d1 execute psyflow-api --remote --file migrations/0002_badge.sql
npx wrangler d1 execute psyflow-api --remote --file migrations/0003_minutes_saved.sql
npx wrangler d1 execute psyflow-api --remote --file migrations/0004_history.sql
```

Each runs once; running one again fails with "duplicate column name" and changes nothing.

## Running it

Free tier, at the time of writing: 100,000 Worker requests a day; D1 allows 5 million row
reads and 100,000 row writes a day. Check Cloudflare's current limits. A leaderboard report
writes one row per day it carries plus two; a usage report about three rows per day it
carries plus two. Public responses are cached for 5 minutes per Worker instance, in
Cloudflare's cache where available, and by browsers.

## Tests

```sh
node community/worker/test.mjs
swift test --filter "LeaderboardClientTests|UsageClientTests|NameFilterTests|SubscriptionParityTests|PlatformStatsTests"
```

The node tests need no packages. On Node versions with `node:sqlite` they also run the
Worker end to end against `schema.sql` in memory.
