# Architecture

Psyflow is a native macOS app written in Swift (AppKit + SwiftUI), built with
Swift Package Manager. Everything runs locally: speech recognition on the Neural
Engine through Core ML, and the optional language model through a local
llama.cpp server.

## Pipeline

```
shortcut down ─▶ capture context (front app, browser URL, focused field → mode + format hint)
              ─▶ pause media ─▶ choose microphone ─▶ record (16 kHz mono) ─▶ start cue
shortcut up   ─▶ stop cue ─▶ silence check / trim ─▶ speech-to-text (Cohere Transcribe, Core ML)
              ─▶ BasicCleanup: fillers, replacements, dictionary casing, fuzzy dictionary
                 correction, spoken punctuation, numbers, money, times, ordinals
              ─▶ voice snippets: a whole-utterance trigger expands verbatim (or opens a link);
                 short inline triggers expand in place
              ─▶ at most one LLM stage:
                   · command mode: the dictation is an instruction applied to the selection
                   · prompt modes (email, translation), followed by EmailFormatter
                   · "match my voice": light rewrite guided by the person's own past messages
                   · flow pass: resolves spoken self-corrections (on a correction cue, or always
                     at the Heavy cleanup level)
                 every LLM result is checked for changed numbers/times and re-snapped to the
                 dictionary; a rejected result falls back to the deterministic text
              ─▶ StyleEngine: per-context register (casual, team chat, prose, verbatim)
              ─▶ cursor-aware spacing and capitals ─▶ optional mode script
              ─▶ TextInserter (Accessibility, synthesized keys, or clipboard when no field is
                 focused) ─▶ "send it" presses Return ─▶ history + audio saved ─▶ resume media
```

A watchdog returns the app to idle if speech recognition or the LLM hangs, and a
generation counter discards results from cancelled dictations.

## Components

**App shell and input**
- `main.swift`: app entry, plus headless tools (`--selftest`, `--probe`,
  `--sttprobe`, `--abtest`; see docs/DEVELOPMENT.md).
- `AppDelegate`: wires the components together; `SingleInstance` makes a second
  launch activate the first.
- `StatusBarController`: the menu-bar item and menu; the icon shows idle,
  recording, processing and inserted states.
- `HotkeyManager`: push-to-talk / toggle on a configurable modifier key through a
  CGEvent tap; global shortcuts for paste-last and undo-AI-edit.
- `UI/`: main window (Home, Activity, Modes, Dictionary, Snippets, Settings),
  onboarding, recording HUD, model setup, import and community views.
- `Support/Updater`: Sparkle-based update checks against GitHub releases.

**Capture and speech**
- `MicrophoneManager` + `MicrophoneSelection`: device list, priority order with
  fallback, Bluetooth avoidance, binding the capture engine to a device without
  changing the system default input.
- `AudioRecorder`: AVAudioEngine capture converted to 16 kHz mono Float32. `VAD`
  trims silence.
- `CohereTranscriber`: Cohere Transcribe 2.0 Nano via FluidAudio. Uses the
  model's clean transcript mode when the mode has cleanup on, verbatim otherwise.
  Loads lazily and unloads after 30 minutes idle. `ParakeetTranscriber` is a
  fallback backend.

**Cleanup**
- `BasicCleanup`: the deterministic stage. `SpokenNumbers` handles numbers,
  money, percentages, times, years, ordinals and digit strings;
  `FuzzyVocabulary` corrects near-misses of dictionary terms by edit distance and
  a phonetic key, with guards so real words are never rewritten into brands.
- `LlamaServer` + `LlamaCppCleanup`: a managed `llama-server` on localhost
  (keep-warm, idle unload, model switching) and the prompts for each LLM stage.
  `SelfCorrection` detects correction cues.
- `ModelManager`: model tiers by memory, verified downloads of the engine and
  models.
- `EmailFormatter`: deterministic email layout (greeting, paragraphs, closing) as
  a safety net under the email prompt.
- `Style/`: `StyleEngine` (instant register rules), `StyleLearner` and
  `StyleCardStore` (per-context style cards rebuilt from history at word
  milestones).

**Context and configuration**
- `ContextDetector` + `AppCatalog`: front app, browser URL and focused field →
  mode activation and format hint.
- `ModeStore` / `Mode`: modes as JSON files (built-in plus user overrides) with
  per-app and per-site activation.
- `GlobalSettings`: the app-wide dictionary, replacements, snippets and cleanup
  level. `DictionarySuggester` proposes new terms from history.
  `DictationImporter` brings dictionaries in from other dictation apps.
- `Snippets`: triggers and the matcher for whole-utterance and inline expansion.

**Output and records**
- `TextInserter`: Accessibility insertion for native fields, synthesized Unicode
  keystrokes for browsers and web apps, clipboard for remote-desktop windows and
  when no field is focused.
- `StatsStore`: `history.jsonl`, stats and the Activity dashboard.
- `MediaController`: pauses and resumes Music, Spotify and other audible apps.
- `Community/CommunityClient`: the opt-in community stats client; the matching
  Cloudflare Worker is in `community/worker/`.
- `Support/Log`: process-tagged, size-rotated log. `Automation/URLCommands`:
  `psyflow://` URLs (record, stop, toggle, cancel, mode, settings, dashboard).

## Modes

A mode is a JSON file: a name, optional LLM prompt, dictionary terms,
replacements, activation apps and websites, writing style, and flags such as
smart cleanup, command mode and translate-to-English. Built-in modes ship in
`modes/`; files in `~/Library/Application Support/psyFlow/modes/` override them by
key. Missing fields fall back to defaults, so hand-written mode files stay valid.
