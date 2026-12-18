<p align="center">
  <img src="design/banner.png" alt="Psyflow: dictation should be free. On-device speech-to-text for Macs with Apple silicon. No subscription, no word limits, no upsell." width="100%">
</p>

<p align="center">
  <a href="https://github.com/sai-vmax/Psyflow/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/sai-vmax/Psyflow?label=release&color=brightgreen"></a>
  <a href="https://sai-vmax.github.io/Psyflow/scorecard/"><img alt="OpenSSF Scorecard" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fapi.psyflow.workers.dev%2Fv1%2Fbadge%2Fscorecard&cacheSeconds=900"></a>
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue"></a>
</p>

# Psyflow

**Dictation should be free.**

Most dictation and speech-to-text apps run on a freemium model: a free tier
gives you a taste, then word caps and locked features push you toward $10–15 a
month or a pricey "lifetime" license. Meanwhile the models doing the work can
run on the Mac you already own, at no cost to anyone.

Psyflow doesn't sell anything. There's no free tier because there's no paid
tier: no word limits, no Pro features, no trial, no account, no upsell. Every
feature is free for everyone, and the code is open under the GPL so it stays
that way.

Psyflow is dictation for Macs with Apple silicon. Hold a key, talk, let go, and
clean, punctuated text appears in whatever app you're typing in. Speech
recognition and cleanup both run on your Mac. Your voice never leaves it.

- **Private by design.** Audio and text stay on your Mac. Works offline after a
  one-time model download.
- **Cleans up as you speak.** Removes "um" and "uh", stutters and false starts,
  and resolves corrections: *"Monday at 6, wait, no, at 9:30 PM"* becomes
  *"Monday at 9:30 PM"*.
- **Writes numbers the way you'd type them.** *"fifteen million dollars"* →
  $15 million, *"forty five percent"* → 45%, *"at eight thirty"* → at 8:30,
  *"the twenty first"* → the 21st.
- **Fits the app you're in.** Modes switch automatically for email, chat, notes,
  code and documents, and can learn how you write in each.
- **Knows your words.** A personal dictionary fixes names and jargon even when
  they're misheard, and voice snippets expand a short phrase into a full template.
- **Switch in a minute.** Bring your dictionary, corrections and snippets over
  from Superwhisper, Wispr Flow, VoiceInk or Handy, right from setup. Nothing you
  already have is changed.

## Contents

- [How Psyflow compares](#how-psyflow-compares)
- [Requirements](#requirements)
- [Recommended microphones](#recommended-microphones)
- [Install](#install)
- [How it works](#how-it-works)
- [Using Psyflow](#using-psyflow)
- [Models](#models)
- [Privacy](#privacy)
- [FAQ](#faq)
- [Building from source](#building-from-source)
- [Contributing](#contributing)
- [Acknowledgements](#acknowledgements)
- [License](#license)

## How Psyflow compares

| | Psyflow | Wispr Flow | Superwhisper | Handy |
|---|---|---|---|---|
| Price | **Free** | Free tier; Pro $15/mo or $144/yr | Free tier; Pro $8.49/mo, $84.99/yr or $249.99 lifetime | Free |
| Free-tier limit | **None** | Weekly word limit | AI modes and Pro models locked | None |
| Open source | ✓ GPL-3.0 | ✗ | ✗ | ✓ MIT |
| Account required | **✗** | ✓ | License key for Pro | ✗ |
| Speech recognition runs | **On your Mac** | Cloud only | On-device or cloud (best models Pro) | On your Mac |
| Audio sent to the company | **✗** | ✓ | Only with cloud models | ✗ |
| Data used for training | **✗** | On by default (opt-out) | ✗ | ✗ |
| Works offline | **✓** | ✗ | Partly | ✓ |
| Filler removal / self-corrections | ✓ / ✓ | ✓ / ✓ | Pro / not documented | ✓ / ✗ |
| AI cleanup | **On your Mac, free** | Cloud | Pro (mostly cloud) | Optional, your own API key |
| Per-app modes with custom prompts | ✓ | Preset styles | ✓ (AI modes Pro) | One global prompt |
| Learns your writing style from your history | **✓** | Presets you pick | Not documented | ✗ |
| Edit selected text by voice | ✓ | Pro | Pro | ✗ |
| Dictionary / snippets | ✓ / ✓ | ✓ / ✓ | ✓ / replacements | ✓ / ✗ |
| Corrects misheard names (fuzzy + phonetic) | ✓ | Not documented | Not documented | ✓ |
| Translate to English | ✓ | Pro | Pro | ✓ |
| History, stats, leaderboard | ✓ (leaderboard opt-in) | History, stats | History, stats | History (last 5) |
| Import from other dictation apps | **✓** | Not documented | ✓ | ✗ |
| Press Enter after dictating | Say "send it", or automatically (in chat apps or always) | By voice, Pro, experimental | Hold Shift | Automatically (setting) |
| Bluetooth-safe microphone choice | ✓ priority list | Built-in mic option | Mic priority | Experimental AirPods mode |

Checked December 18, 2026 against each app's own pricing page, docs or source code
([sources](#comparison-sources)). Spotted something out of date? Please open an issue.

What they do that Psyflow doesn't (yet): apps for Windows, Linux, iPhone and Android;
Intel Macs; 100+ languages (Psyflow's speech model covers 14); meeting notes;
audio and video file transcription; live text while you speak; team and enterprise
plans; cloud models and bring-your-own API keys.

<a id="comparison-sources"></a>
<details>
<summary>Where each competitor cell comes from (checked December 18, 2026)</summary>

**Wispr Flow:** [pricing](https://wisprflow.ai/pricing) ·
[plans](https://docs.wisprflow.ai/articles/9559327591-flow-plans-and-what-s-included) ·
[free-tier limit](https://docs.wisprflow.ai/articles/4760791189) ·
[data controls](https://wisprflow.ai/data-controls) ·
[privacy mode](https://docs.wisprflow.ai/articles/4709791908-understanding-privacy-mode-and-cloud-sync) ·
[what is Flow](https://docs.wisprflow.ai/articles/2772472373-what-is-flow) ·
[features](https://wisprflow.ai/features) ·
[Backtrack](https://docs.wisprflow.ai/articles/5373093536-how-do-i-use-smart-formatting-backtrack) ·
[styles](https://wisprflow.ai/post/personalized-style) ·
[Command Mode](https://docs.wisprflow.ai/articles/4816967992-how-to-use-command-mode) ·
[usage stats](https://docs.wisprflow.ai/articles/8760230576-your-usage-tab-track-your-dictation-stats-in-wispr-flow) ·
[AirPods](https://docs.wisprflow.ai/articles/8533503284-knwon-audio-playback-airpod-issues-ios-macos)

**Superwhisper:** [plans](https://superwhisper.com/docs/billing/plans.md) ·
[Pro](https://superwhisper.com/docs/get-started/sw-pro.md) ·
[pricing](https://superwhisper.com/pricing) ·
[voice models](https://superwhisper.com/docs/models/voice.md) ·
[language models](https://superwhisper.com/docs/models/language.md) ·
[privacy](https://superwhisper.com/privacy) ·
[modes](https://superwhisper.com/docs/modes/built-in.md) ·
[vocabulary and import](https://superwhisper.com/docs/get-started/interface-vocabulary.md) ·
[history](https://superwhisper.com/docs/get-started/history.md) ·
[advanced settings](https://superwhisper.com/docs/get-started/settings-advanced.md) ·
[microphones](https://superwhisper.com/docs/common-issues/microphone-and-system-audio.md)

**Handy (v0.10.3):** [README](https://github.com/cjpais/Handy) ·
[v0.10.0 notes](https://github.com/cjpais/Handy/releases/tag/v0.10.0) ·
[settings source](https://github.com/cjpais/Handy/blob/main/src-tauri/src/settings.rs) ·
[word matching source](https://github.com/cjpais/Handy/blob/main/src-tauri/src/audio_toolkit/text.rs)

</details>

## Requirements

- A Mac with Apple silicon (M1 or later) on macOS 14 or later.
- About 1 GB of disk for the speech model, plus 2–20 GB for the optional AI
  cleanup model depending on the size you pick.
- Memory: 8 GB works; 16 GB or more is recommended for the AI cleanup model
  Psyflow picks by default.
- Permissions: Microphone, to hear you; Accessibility, to type into other apps.
  System Audio Recording is optional and only used to pause music or video while
  you dictate.

## Recommended microphones

Your microphone matters more than anything else for accuracy.

- **Avoid AirPods and other Bluetooth headphones**, earbuds and over-ear alike.
  When a Bluetooth headset's microphone is in use, macOS switches it to a
  low-quality call mode: your voice reaches Psyflow at phone-call quality,
  accuracy drops, and your music sounds worse until you stop. Psyflow uses your
  Mac's own microphone instead by default.
- **On the go:** a DJI Mic wireless microphone with its USB-C receiver plugged
  into your Mac. The DJI Mic 3 is the best; the DJI Mic Mini is the most
  affordable.
- **At a desk:** a condenser or podcast microphone. USB models plug straight in;
  XLR models need an audio interface.
- **Built-in and webcam microphones work too**, especially in a quiet room.
  For the best accuracy, use a dedicated external microphone like the ones
  above.

**What I use:** a DJI Mic Mini on the go, and at the desk a Boya XLR
gooseneck microphone plugged into a Universal Audio Apollo Solo audio interface.

## Install

Download the zip from the [latest release](../../releases/latest), unzip it, and
move Psyflow to Applications.

Psyflow isn't notarized by Apple (that needs a paid developer account), so macOS
asks once before the first launch:

- **macOS 15 or later:** open Psyflow, click **Done** on the warning, then go to
  System Settings › Privacy & Security, scroll down and click **Open Anyway**.
- **macOS 14:** right-click Psyflow in Applications, choose **Open**, then **Open**
  again.

After that it opens normally, and updates install from inside the app.

On first launch Psyflow walks you through the permissions and downloads its
models. Dictation works as soon as the speech model is ready; the AI cleanup
model is optional.

### Set up with an AI agent

If you use an AI coding agent that can run commands on your Mac, paste this into it.
It downloads Psyflow, checks the download was built from this repository, and leaves
the macOS permission clicks to you.

```text
Install Psyflow (https://github.com/sai-vmax/Psyflow) on this Mac for me.

1. Check this Mac has Apple silicon and macOS 14 or later. If not, stop and tell me.
2. Download the Psyflow-<version>.zip file from the latest release:
   https://github.com/sai-vmax/Psyflow/releases/latest
3. If the GitHub CLI (gh) is installed, check the download was built by Psyflow's
   release workflow: gh attestation verify Psyflow-<version>.zip -R sai-vmax/Psyflow
   If the check fails, stop and tell me.
4. Unzip it and move Psyflow.app to /Applications. Ask me before replacing an existing copy.
5. Open it: open /Applications/Psyflow.app
6. Psyflow isn't notarized, so macOS blocks the first launch. Don't bypass Gatekeeper or
   remove the quarantine flag. Tell me to open System Settings > Privacy & Security and
   click Open Anyway (on macOS 14: right-click Psyflow in Applications and choose Open).
7. Then tell me to follow Psyflow's setup: allow Microphone and Accessibility, and let it
   download its models.

Don't change anything else on this Mac.
```

## How it works

1. **You hold the shortcut and speak.** Psyflow records from your microphone
   (by default the Mac's own mic, so Bluetooth headphones keep their full audio
   quality) and shows a small recording pill.
2. **Speech becomes text on the Neural Engine.** Cohere Transcribe 2.0 Nano runs
   through Core ML. It detects the language and drops filler words and false
   starts as it transcribes.
3. **Instant cleanup.** Fixed rules handle punctuation, numbers, money, times,
   ordinals, spoken symbols, your dictionary and replacements, and the style of
   the app you're in. This takes milliseconds.
4. **AI cleanup when it helps.** If you correct yourself mid-sentence, or a mode
   asks for it (email layout, translation, matching your writing voice), a local
   language model runs through llama.cpp. A safety check rejects any rewrite that
   changes a number or time you said.
5. **The text is typed where your cursor is.** If no text field is focused, it's
   copied to the clipboard instead, and every dictation is kept in History.

## Using Psyflow

- **Dictate:** hold Right ⌘, speak, release. Tap it once to start hands-free and
  tap again to stop. Press Esc to cancel. The shortcut can be changed.
- **Corrections:** just say them. "Send the report to Mike, actually no, to
  Sarah" types "Send the report to Sarah".
- **Send it:** end a message with "send it" and Psyflow presses Enter (the Return
  key) for you. Or have it press Enter after every dictation, or only in chat
  apps, in Settings.
- **Paste last dictation:** ⌃⌥V types your last dictation again.
- **Undo AI edit:** ⌃⌥Z swaps the AI-cleaned text back to what you said.
- **Cleanup level:** None (exactly as spoken), Light, Standard or Heavy, in Settings.
- **Modes:** Default, Email, Messages, Slack, Notes, Documents, Code and
  Transcript (raw, nothing changed). Modes switch by app or website, and you can
  make your own, each with its own prompt, dictionary and style.
- **Command mode:** select text, dictate an instruction ("make this friendlier"),
  and the selection is rewritten in place.
- **Dictionary and snippets:** add names and terms once and they're spelled right
  everywhere. Snippets turn a phrase like "my address" into a full block of text or
  open a link.
- **Import:** bring your dictionary and snippets over from Superwhisper, Wispr
  Flow, VoiceInk or Handy, during setup or from the Dictionary page.
- **Leaderboard:** optional. Pick a display name and see how your words, time
  saved, speed and streak rank, today, this week, this month or all time.
- **Activity:** words dictated, time saved, your streak, and a searchable history
  with the original audio.

## Models

Psyflow downloads models from Hugging Face the first time it needs them and keeps
them in `~/Library/Application Support/psyFlow`. Setup shows each download and its
size first.

| Part | Model | Size | License |
| --- | --- | --- | --- |
| Speech | [Cohere Transcribe 2.0 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml), via [FluidAudio](https://github.com/FluidInference/FluidAudio) | ~0.5 GB | Apache 2.0 |
| AI cleanup, Light (8 GB Macs) | [Qwen2.5 3B Instruct](https://huggingface.co/Qwen/Qwen2.5-3B-Instruct), Q4_K_M | ~2 GB | Qwen Research (non-commercial) |
| AI cleanup, Standard (16 GB+) | [Qwen2.5 7B Instruct](https://huggingface.co/Qwen/Qwen2.5-7B-Instruct), Q4_K_M | ~4.7 GB | Apache 2.0 |
| AI cleanup, Heavy (32 GB+) | [Qwen2.5 14B Instruct](https://huggingface.co/Qwen/Qwen2.5-14B-Instruct), Q4_K_M | ~9 GB | Apache 2.0 |
| AI cleanup, Max (64 GB+) | [Qwen2.5 32B Instruct](https://huggingface.co/Qwen/Qwen2.5-32B-Instruct), Q4_K_M | ~20 GB | Apache 2.0 |

Psyflow picks the AI cleanup size for your Mac and tells you what it picked; you
can choose another in Settings. The cleanup model runs with
[llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT).

## Privacy

**Psyflow does not collect what you say, and nothing you dictate is ever used to
train anything.** [PRIVACY.md](PRIVACY.md) lists every field the optional
sharing switches send.

- What you say, the audio, the text and your dictionary stay on your Mac.
- Psyflow goes online only to download models, to check GitHub for updates, and
  for the two sharing switches below if you turn them on.
- Two optional switches, both **off** unless you turn them on, each with its own
  random ID so they can't be linked:
  - **Share anonymous usage stats** helps the project count users and find what
    to improve: totals such as words, time saved, which features get used,
    speed and error rates, plus your Mac's setup. Sent at most once an hour.
  - **Join the leaderboard** shows your chosen display name with your words,
    speed and streak.

  Neither ever sends what you said, audio, app names or timestamps. You can see
  the exact data before it's sent, and turning a switch off deletes what was sent.
- History and recordings are stored in `~/Library/Application Support/psyFlow`.

## FAQ

**Is it really free? What's the catch?**
There isn't one. Psyflow isn't a free tier of something else: there's no paid
plan, no word limit, no feature held back, no ads and nothing to buy later. It
can be free because everything runs on your Mac, so there are no servers to pay
for. The GPL license keeps it that way: anyone who shares a modified version has
to share its source too.

**Does it work offline?**
Yes. After the models are downloaded, dictation and AI cleanup work with no
internet connection.

**Which Macs does it run on?**
Any Mac with Apple silicon on macOS 14 or later. On an 8 GB Mac Psyflow uses the
Light cleanup model; with 16 GB or more it uses Standard. Intel Macs aren't
supported because the speech model runs on the Neural Engine.

**Which languages does it understand?**
The speech model detects 14 languages automatically. Cleanup rules for numbers,
money and times are tuned for English. Any mode can translate to English.

**Do I need the AI cleanup model?**
No. Without it you still get filler removal, punctuation, numbers, your
dictionary, snippets and modes, instantly. The model adds self-correction
handling, email formatting, command mode and matching your writing style.

**Will it slow my Mac down?**
The speech model is small and runs on the Neural Engine. The cleanup model only
runs for a second or two when needed, and both unload from memory after a period
of inactivity.

**My AirPods sound worse when I dictate with other apps. Does Psyflow fix that?**
By default Psyflow records from your Mac's built-in or wired microphone, so
Bluetooth headphones stay in their high-quality mode. You can pick a different
mic, or an order of preference, in Settings.

**Does it work in every app?**
It types into any app that accepts keyboard input, including browsers, chat apps,
editors and terminals. In remote-desktop windows it copies the text to the
clipboard for you to paste.

**Can I switch from another dictation app?**
Yes. Setup offers it, or use Import on the Dictionary page. It brings in your
dictionary, corrections and snippets from Superwhisper, Wispr Flow, VoiceInk and
Handy.

**What's on the leaderboard?**
Joining adds your last 30 days of activity; anything older doesn't count. Display names, words dictated, time saved,
speed and day streak from people who chose to join, plus their Mac's chip if they leave that on. It's for fun: the numbers are
self-reported by each Mac.

**How do updates work?**
Psyflow checks GitHub for new releases and shows you what changed, with Install,
Skip This Version and Remind Me Later.

## Building from source

You need Xcode 16 or later (or the matching Swift toolchain) on an Apple silicon
Mac.

```sh
git clone https://github.com/sai-vmax/Psyflow.git
cd Psyflow
swift test                          # unit tests
bash scripts/build_app.sh release   # builds build/Psyflow.app
open build/Psyflow.app
```

The build is signed ad hoc unless you have a signing identity named "psyFlow Dev";
with ad-hoc signing macOS asks for Accessibility again after each rebuild.
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) covers the command-line tools, tests
and project layout, and [docs/RELEASING.md](docs/RELEASING.md) the release
process.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for how
to report bugs, propose changes and send a pull request, and
[SECURITY.md](SECURITY.md) for reporting security problems privately.

## Acknowledgements

Psyflow is built on other people's open-source work:

- [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) runs speech
  recognition on the Neural Engine.
- [Cohere Transcribe](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml)
  (Apache 2.0) is the speech model.
- [llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT) runs the AI cleanup model.
- [Qwen2.5](https://huggingface.co/Qwen) models do the AI cleanup.
- [Sparkle](https://sparkle-project.org) (MIT) handles updates.
- The leaderboard's name filter uses
  [this word list](https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words)
  (CC BY 4.0).

The license texts of the code compiled into Psyflow ship inside the app, in
`Psyflow.app/Contents/Resources/THIRD-PARTY-NOTICES.txt`.

## License

Copyright © 2026 Sai Veeravalli

Psyflow's code is free software, licensed under the
[GNU General Public License v3.0](LICENSE). The models it downloads have their own
licenses, listed under [Models](#models).

The Psyflow name, logo, icon and other brand assets are not covered by that license.
Forks are welcome; please give yours a different name and icon so people can tell it
apart from Psyflow.
