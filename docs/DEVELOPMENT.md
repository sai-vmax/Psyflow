# Development

## Layout

```
Sources/psyFlow/
  Audio/        microphone selection, recording, silence trimming, sound cues
  STT/          speech-to-text backends (Cohere Transcribe via FluidAudio; Parakeet fallback)
  LLM/          deterministic cleanup, numbers, fuzzy dictionary, llama.cpp server, models, prompts
  Pipeline/     DictationController: record → transcribe → clean up → insert
  Style/        per-app writing register and learned style cards
  Insert/       typing into other apps (Accessibility / synthesized keys / clipboard)
  Context/      front app, URL and focused-field detection
  Config/       modes, global dictionary, snippets, importers
  Community/    opt-in community stats client
  UI/           SwiftUI windows and views
Tests/psyFlowTests/   unit tests
modes/                built-in modes (JSON)
community/worker/     optional Cloudflare Worker for community stats
scripts/              build_app.sh (assemble + sign the .app), make_icon.sh, make_cues.py (start/stop sounds,
                      synthesized; `python3 scripts/make_cues.py tap Resources/cues`)
design/               banner and icon sources
```

[ARCHITECTURE.md](../ARCHITECTURE.md) describes the pipeline in more detail.

## Build and test

```sh
swift build
swift test
bash scripts/build_app.sh debug     # → build/Psyflow.app
```

`build_app.sh` signs with an identity named "psyFlow Dev" if your keychain has
one, otherwise ad hoc. A stable identity keeps the Accessibility and Microphone
grants across rebuilds; with ad-hoc signing macOS asks again after each build. To
make one: Keychain Access › Certificate Assistant › Create a Certificate, name
"psyFlow Dev", type Code Signing.

## Command-line tools

The same binary has a few headless modes for working on the pipeline without the
UI. A bare `.build/debug/psyFlow` has no bundled resources, so point it at the
repo's modes:

```sh
export PSYFLOW_MODES_DIR=$PWD/modes

# Run text through a mode's full text pipeline (cleanup, snippets, LLM, style):
.build/debug/psyFlow --probe email "hi jordan quick question about the invoice"

# Run audio files through speech recognition and the pipeline:
say -o /tmp/clip.wav --data-format=LEF32@16000 "Meet Monday at six PM, wait, no, at nine thirty."
.build/debug/psyFlow --sttprobe default /tmp/clip.wav

# Compare Cohere's verbatim and clean transcript modes over your saved recordings:
.build/debug/psyFlow --abtest 50 /tmp/ab.jsonl

# Integration self-test against the real models:
.build/debug/psyFlow --selftest
```

`--sttprobe` prints the raw transcript, the text after deterministic cleanup, and
the final text, tab-separated, with line breaks shown as ⏎.

## Runtime data

Everything lives in `~/Library/Application Support/psyFlow/`:

| Path | Contents |
| --- | --- |
| `settings.json` | global dictionary, replacements, snippets |
| `modes/` | your own modes; they override built-in ones with the same key |
| `history.jsonl` | one line per dictation |
| `recordings/` | audio for each dictation |
| `stylecards.json` | learned writing style per context |
| `engines/` | llama.cpp server and cleanup models |
| `psyflow.log` | log, tagged with the process id; rotates at 2 MB |

The speech model is cached by FluidAudio in
`~/Library/Application Support/FluidAudio/Models/`.

Preferences (shortcut, cleanup level, microphone order and so on) are in the
`com.psyflow.app` defaults domain.

## Conventions

- Everything runs on the Mac. No feature may need a server or an account, except
  the opt-in community stats.
- Keep the deterministic path fast; the LLM only runs when it adds something.
- Never let an LLM pass change what was said: numbers and times are checked
  (`LlamaCppCleanup.inventsNumbers`), and dictionary spellings are re-applied
  after every pass.
- New behavior comes with unit tests. Pure functions where possible.
