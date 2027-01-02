# Changelog

Each release has a `## [X.Y.Z]` section. The release workflow copies the section for the tagged
version into the GitHub release and the in-app update window, so write it for users.

## [1.0.11]

- New start and stop sounds: a short, quiet tap instead of the old sliding beep.
- Prefer your own sounds? Put `record-start.wav` and `record-stop.wav` in
  `~/Library/Application Support/psyFlow/sounds/` and Psyflow plays those instead.

## [1.0.10]

- The Leaderboard page's ⋯ menu (Add Another Mac, Show my chip, Leave) could end up outside a
  normal-size window, so it couldn't be clicked. In a narrow window the controls now wrap onto
  two rows.

## [1.0.9]

- Year to date on the Activity page and the leaderboard: words and time saved since
  January 1, next to today, the last 7 days and all time.

- Use Psyflow on more than one Mac and count as one person on the leaderboard. On the Mac
  that's on the board, choose ⋯ › Add Another Mac to get a one-time code, then type it on the
  other Mac under Leaderboard › Join › "On the leaderboard on another Mac?". Your words and
  time saved add up day by day, your streak counts a day you dictated on either Mac, and the
  Activity page can show This Mac or All my Macs. Up to 5 Macs; the daily limits apply to the
  total, so more Macs never count for more than one person could dictate. Removing a Mac
  takes its counts off and leaves the others on the board.

## [1.0.8]

- Activity shows the last 7 days instead of the calendar week, which on a Sunday held only
  today and so matched "today". The leaderboard's week range is labeled "Last 7 days", which is
  what it always counted.

- The leaderboard keeps up with you: your numbers go out a couple of minutes after you stop
  dictating (and before the Leaderboard or Activity page loads) instead of at most once an hour.
  The 7- and 30-day ranges follow your own calendar, so evenings in the Americas no longer drop
  the oldest day, and "This month" is labeled "Last 30 days", which is what it counts. Time saved
  on Activity adds up day by day, so it matches the leaderboard exactly.

- Every model download is pinned to an exact upstream version and checked against its SHA-256
  before it's used, straight from where its maker publishes it, with no mirror in between. A
  damaged model file is found and fetched again instead of failing to load.

- The Light AI cleanup size is now IBM Granite 4.0 Micro, which cleaned up our test dictations
  better than Qwen2.5 3B. If you use Light, Qwen2.5 3B keeps working until you download Granite
  in Settings › AI cleanup. Standard, Heavy and Max are unchanged.

- Secure mode offers IBM Granite (made in the US) for every AI cleanup size: Granite 4.0 Micro,
  H-Tiny, or H-Small on Macs with 32 GB or more. Turning Secure mode on offers the matching
  download right under the switch.

- Version numbers come out as written: "one point oh point eight" and "1.0 point eight" → 1.0.8,
  "two point oh" → 2.0, "version three" → version 3, "V three" → V3.

- "Scratch that", "never mind", "forget that" and "cancel that" now drop the sentence they cancel
  without AI cleanup, so it works on every Mac. AI cleanup can no longer delete words when no
  correction was spoken, or drop a lone "actually", and stray quotes around its reply are removed.
  When no correction is spoken it may not change your words at all: only fillers, stutters,
  capitals, punctuation and number notation.

## [1.0.7]

- Secure mode (Settings › Secure mode): one switch that keeps no copy of what you say, never
  uses the clipboard, never contacts the Psyflow server, skips automatic update checks and only
  loads models made in the US or allied countries. Organizations can lock it on with a
  configuration profile (docs/MDM.md).
- Faster on long or chatty dictations. The AI cleanup model starts loading as soon as you
  press the key, so it's ready when you let go, and each AI pass has a time budget: if it runs
  over, Psyflow types the instant text instead of making you wait.
- Code mode knows your code: identifiers visible in the editor come out as written ("get user
  by id" → getUserById), file names said aloud are joined ("index dot ts" → index.ts), and "tag"
  makes an @-mention for AI chat panels ("tag index dot ts" → @index.ts). VS Code-based editors
  share their text only with "Screen Reader Optimized" turned on. Nothing read is stored.
- AI cleanup leaves web addresses, email addresses and file names exactly as you said them,
  never adds contractions in the chat tone pass, and handles "never mind", "forget that" and
  "cancel that". A word like "actually" on its own is no longer treated as a correction.
- New switches under Stored on this Mac: keep dictation text in History, and use the clipboard
  when text can't be typed. Both stay on by default.

## [1.0.6]

- New in Settings › Stored on this Mac: switches for saving recordings and for writing
  dictated text to the log. Both stay on by default, and everything they keep stays on
  your Mac.
- Each release now comes with a software bill of materials (Psyflow-X.Y.Z.spdx.json),
  signed against the download like the build provenance.
- Published benchmarks: across 6,485 public test clips Psyflow made fewer errors than
  OpenAI, Deepgram and Apple, and its speech recognition is level with Wispr Flow's on the
  clips Wispr Flow could be tested on. See BENCHMARKS.md.

## [1.0.5]

- In Messages and Slack, names and acronyms keep their capitals (Chris, PTO), and
  separate sentences stay separate instead of running together.

## [1.0.4]

- Dictations longer than 35 seconds are now transcribed in full. Before, anything
  you said after the 35-second mark was silently left out.
- The speech model now starts without an internet connection. Before, it checked
  for model updates every time it loaded and failed when it couldn't reach the
  server, even with every file already on your Mac.
- Psyflow now downloads the newest speech model files, which transcribe correctly
  on every Apple chip. The earlier files could produce garbled text on some Macs
  (for example M2 Pro). If you already have Psyflow, it fetches the missing files
  once, about 585 MB.

## [1.0.3]

- Releases are now signed and come with build provenance, so you can check that
  a download was built from this repository (see SECURITY.md).
- The app now includes the license texts of the open-source code it's built on
  (About Psyflow shows the copyright, and the README credits each project).

## [1.0.2]

- Fixed Psyflow quitting by itself a few minutes after dictating, which could
  happen after a previous session ended unexpectedly.

## [1.0.1]

- Activity shows a Total saved figure next to cloud and subscription cost avoided.

## [1.0.0]

First public release. Free, with every feature included.

- Dictation in any app: hold Right ⌘, talk, let go. Speech recognition and AI
  cleanup run on your Mac and work offline.
- Cleans up as you speak: filler words, stutters and spoken corrections ("6 PM,
  wait, no, 9:30 PM").
- Numbers, money, times and ordinals written the way you'd type them.
- Modes for email, chat, notes, code and documents that switch by app, and learn
  your writing style.
- Personal dictionary, corrections and snippets; import them from Superwhisper,
  Wispr Flow, VoiceInk or Handy.
- Command mode, paste last dictation (⌃⌥V) and undo AI edit (⌃⌥Z).
- Press Enter by saying "send it", or automatically after each dictation (in chat
  apps or everywhere).
- Picks the right AI cleanup model for your Mac and downloads it in one click.
- Activity stats, an optional leaderboard, and optional anonymous usage stats.
