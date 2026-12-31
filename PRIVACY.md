# Privacy

**Psyflow does not collect what you say, and nothing you dictate is ever used to
train anything.** Speech recognition and cleanup run on your Mac. Your audio,
your text, your dictionary, your corrections and your snippets never leave it.

Psyflow has two optional sharing switches. Both are **off** until you turn them
on, each uses its own random ID, and the two IDs are never sent together, so
they can't be linked to each other or to you. Turning a switch off stops sending
and deletes what was sent. You can see the exact data before it goes out, in
Settings › Privacy and on the Leaderboard page.

## What Psyflow never sends

What you say or type, audio, dictionary words, corrections, snippet contents,
app names, websites, window titles, file names, your name, email, IP address
(the server does not store it), serial numbers, and timestamps finer than a
day.

## Secure mode (Settings › Secure mode)

One switch for regulated and defense work. While it's on Psyflow saves no recordings, writes no
dictated text to History or the log, never uses the clipboard, never contacts the Psyflow server
(usage stats and the leaderboard are off), doesn't check for updates on its own, and only loads
models made in the US or an allied country. Organizations can lock it on with a configuration
profile: see [docs/MDM.md](docs/MDM.md).

## Anonymous usage stats (Settings › Privacy)

Used only to count how many people use Psyflow and to find what to improve.
Sent at most once an hour while something changed, as totals and counts for the
current day (each send replaces that day's numbers, so nothing is counted twice):

| Group | Fields |
| --- | --- |
| Setup | app version, macOS version, chip family (for example "M3 Pro"), memory size class, system language code, cleanup level, AI model size, speech model, which settings are on (overlay, sounds, "send it", launch at login, custom shortcut, avoid Bluetooth mics), rough sizes of your lists ("0", "1–9", "10–49", "50+") for custom modes, dictionary, snippets and corrections, and roughly how long Psyflow has been installed ("1–6 days" and so on) |
| Usage | number of dictations, words, audio seconds, minutes saved, tokens processed, estimated cloud cost avoided, words per minute, uses per built-in mode (custom modes count as "custom") |
| Features | how many times each feature was used: command mode, snippets, corrections, self-correction, writing-style matching, email formatting, translation, undo AI edit, paste last dictation, "send it", and imports by source app |
| Quality | how many dictations were typed, copied because no text field was focused, cancelled, empty, silent or too short; AI rewrites rejected by the number check or fallen back; errors by type (speech, AI cleanup, typing, model download); how text was inserted; microphone type (built-in, USB, wired, Bluetooth); speed of speech recognition and cleanup (typical and slowest); model downloads started, completed, failed or cancelled; whether the previous session ended in a crash |

The project uses these to answer questions like "is the AI cleanup too slow on
8 GB Macs?", "do people use snippets?" and "how many people use Psyflow each
week?". Totals from these reports are shown publicly as "Across Psyflow" on the
Leaderboard, and only once at least 10 people share; nothing about any one
person is.

## Leaderboard (Leaderboard page)

If you join, Psyflow sends your chosen display name and, per day, your word
count and time saved, plus your current words per minute and day streak, so the
board can rank you. Unless you untick "Show my Mac's chip" when joining, it also sends your
chip family (for example "M3 Pro"), shown as a badge next to your name; you can
hide it later from the Leaderboard page's menu. Leaving the leaderboard deletes
your entry.

To put another Mac on the same entry, the Mac that's on the board shows a one-time code
(Leaderboard › ⋯ › Add Another Mac) that you type on the other one. That Mac then sends the
same daily counts, under the entry's name, and the board adds your Macs together. The server
keeps only a SHA-256 of each code and deletes it within an hour. Removing a Mac deletes its
counts; your other Macs stay on the board.

## Downloads and updates

Psyflow downloads its models from Hugging Face (the speech model from
FluidInference, AI cleanup models from IBM and bartowski) and its AI engine from
the llama.cpp releases on GitHub, once, when you ask. Every file is pinned to an
exact version and checked against its SHA-256 before it's used, so a changed or
tampered file is never loaded. It checks this repository's GitHub releases for
updates, except in Secure mode. Those requests reach Hugging Face and GitHub like
any download does; Psyflow sends them nothing else.

## The code

Everything above is in this repository: the app's sharing code in
`Sources/psyFlow/Sharing/` and `Sources/psyFlow/Stats/UsageCounters.swift`, and the
server in `community/worker/`. If you find Psyflow sending anything not listed
here, please report it as a security issue (see SECURITY.md).
