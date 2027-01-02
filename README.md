<p align="center">
  <img src="design/banner.png" alt="Psyflow: zero trust dictation. Beats OpenAI, Deepgram and Apple, on your Mac. Word error rate on 6,485 public test clips: ElevenLabs 3.35%, Psyflow 3.93%, OpenAI 4.23%, Apple 4.75%, Deepgram 5.21%, Apple Dictation 13.46%. Wispr Flow tied with Psyflow on recognition." width="100%">
</p>

<p align="center">
  <a href="https://github.com/sai-vmax/Psyflow/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/sai-vmax/Psyflow?label=release&color=brightgreen"></a>
  <a href="https://sai-vmax.github.io/Psyflow/scorecard/"><img alt="OpenSSF Scorecard" src="https://img.shields.io/endpoint?url=https%3A%2F%2Fapi.psyflow.workers.dev%2Fv1%2Fbadge%2Fscorecard&cacheSeconds=900"></a>
  <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-blue"></a>
</p>

# Psyflow

**Psyflow is zero trust dictation at cloud-grade accuracy, on your Mac.**

**It beats OpenAI, Deepgram and Apple on accuracy, matches Wispr Flow, transcribes in about
130 ms, and your voice never leaves your Mac.**

<sub>Tested December 2026 on 6,485 public speech clips from three standard test sets (105 of them
for Wispr Flow, as many as its free plan allowed), one run per engine on a Mac Studio: over
50,000 transcriptions in all. [Method and every number](BENCHMARKS.md).</sub>

Hold a key, talk, let go, and clean, punctuated text appears in whatever app
you're typing in. Speech recognition and cleanup both run on your Mac's Neural
Engine, so your voice never reaches us, a cloud provider or anyone else. On public
tests across 6,485 clips Psyflow made fewer errors than Deepgram Nova-3 (25% fewer),
Apple's newest on-device engine (17% fewer) and OpenAI's gpt-transcribe (7% fewer), and
less than a third of the errors of Apple's built-in Dictation. Only ElevenLabs' newest
cloud model scored higher, and Wispr Flow's speech recognition tied with Psyflow's on the
clips it could be tested on. And it's about 4× faster than the cloud, because nothing has to
travel. ([Benchmarks](#benchmarks))

**And dictation should be free.** Most dictation and speech-to-text apps run on a
freemium model: a free tier gives you a taste, then word caps and locked features
push you toward $10–15 a month or a pricey "lifetime" license. Psyflow doesn't sell
anything. There's no free tier because there's no paid tier: no word limits, no
Pro features, no trial, no account, no upsell. Every feature is free for everyone,
and the code is open under the GPL so it stays that way.

- **Zero trust by design.** Audio and text stay on your Mac. No account, no server,
  nobody to trust but you. Works offline after a one-time model download.
  ([How](#zero-trust-dictation))
- **Frontier-grade accuracy.** Fewer errors than OpenAI, Deepgram and Apple across 6,485
  public test clips, and level with Wispr Flow. ([Benchmarks](#benchmarks))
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
- **Built for regulated work.** Health care, finance, legal and defense teams can
  dictate without handing anything to a vendor. ([Details](#built-for-regulated-work))
- **Switch in a minute.** Bring your dictionary, corrections and snippets over
  from Superwhisper, Wispr Flow, VoiceInk or Handy, right from setup. Nothing you
  already have is changed.

<p align="center"><img src="docs/screenshots/home.png" width="760" alt="Psyflow's home screen: ready to dictate, with words today, time saved and day streak."></p>

## Contents

- [Zero Trust Dictation](#zero-trust-dictation)
- [Benchmarks](#benchmarks)
- [Built for regulated work](#built-for-regulated-work)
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

## Zero Trust Dictation

Most dictation apps ask you to trust them: your voice goes to their servers, and
their privacy policy decides what happens next. Psyflow is built so the only one
you have to trust is yourself.

- **Nothing you dictate leaves your Mac.** Not the audio, not the text, not your
  dictionary. Not to us, not to a cloud provider, not for training.
- **No account, no API keys, no server.** There's nothing to sign in to and no
  backend that ever sees what you said.
- **Works with the network off.** After the one-time model download it dictates
  with Wi-Fi off, on a plane, or on a Mac with no internet access at all.
- **Every connection is listed.** Psyflow goes online only to download its models,
  to check GitHub for signed updates and, if you turn them on, to send usage counts
  or join the leaderboard. [PRIVACY.md](PRIVACY.md) lists every field.
- **You can prove the build.** The code is open source. Every release is built by
  GitHub Actions with a signed record tying the download to its exact source
  commit, ships with a software bill of materials, and can't be changed after it's
  published. Updates are signed. CodeQL, dependency alerts and the
  [OpenSSF Scorecard](https://sai-vmax.github.io/Psyflow/scorecard/) check every change.
- **What it keeps, it keeps for you.** History, recordings and the log stay in
  `~/Library/Application Support/psyFlow` on your Mac. You can switch off saving
  recordings or logging dictated text in Settings › Stored on this Mac.
- **Secure mode for regulated and defense work.** One switch keeps no copy of what
  you say, never uses the clipboard or the Psyflow server, and only loads models made
  in the US or allied countries. IT can lock it on with a configuration profile
  ([docs/MDM.md](docs/MDM.md)).

<p align="center"><img src="docs/screenshots/stored-and-privacy.png" width="680" alt="Settings: Stored on this Mac (save recordings, include dictated text in the log) and Privacy (usage stats and leaderboard, both off by default)."></p>

**Check it yourself**

1. Turn off Wi-Fi, or block Psyflow in a firewall such as LuLu or Little Snitch,
   and dictate. It keeps working.
2. Watch its network connections live: `nettop -p $(pgrep -x psyFlow)`
3. Check a download was built from this repository:
   `gh attestation verify Psyflow-X.Y.Z.zip -R sai-vmax/Psyflow`

## Benchmarks

6,485 public speech clips from three standard test sets, every engine on the same
files, one run each: 51,985 transcriptions in all (Wispr Flow: 105 clips, see below).

**Across all 6,485 clips: ElevenLabs 3.35%, Psyflow 3.93%, OpenAI 4.23%, Apple 4.75%,
Deepgram 5.21%.** Psyflow's lead over OpenAI, Deepgram and Apple holds in every one of
1,000 statistical resamples.

Word error rate on public test sets (lower is better). Psyflow ran on a Mac Studio
with nothing sent anywhere. The cloud services got the same audio files through
their APIs on December 20, 2026.

| | Real earnings calls | LibriSpeech clean | LibriSpeech other | Time per clip |
|---|---|---|---|---|
| **Psyflow** (on your Mac) | **12.7%** | **1.69%** | **3.36%** | **~130 ms** |
| ElevenLabs Scribe v3 (cloud) | 11.2% | 1.41% | 2.79% | ~500 ms |
| Deepgram Nova-3 (cloud) | 12.7% | 2.58% | 5.43% | ~515 ms |
| OpenAI gpt-transcribe (cloud) | 13.4% | 1.72% | 3.81% | ~545 ms |
| Apple SpeechAnalyzer (on your Mac) | 15.5% | 1.83% | 4.23% | ~140 ms |
| Apple Dictation, built in (on your Mac) | 26.8% | 7.78% | 14.87% | ~250 ms |
| Wispr Flow\* (app, cloud) | 13.8%\* | 1.30%\* | 2.62%\* | ~560 ms\* |

\* Wispr Flow has no file API and its free plan's weekly limit stopped the test at 105 clips
(35 per set), so its numbers come from that subset: its speech recognition before its AI
rewrite. On those same clips Psyflow scored 13.3%, 1.82% and 3.94%, a statistical tie
overall. Wispr Flow's time runs from key release to pasted text, cloud trip included. Details [below](#benchmarks) and in [BENCHMARKS.md](BENCHMARKS.md).

- **Real earnings calls** is Earnings-22: 926 clips of company earnings calls, with
  accents, figures and financial terms. It's the closest of the three to everyday
  work dictation. Psyflow's verbatim mode scores 11.1% here, level with ElevenLabs.
- **LibriSpeech** is read audiobook speech (2,620 and 2,939 clips). It's old and
  public, so cloud models may have been trained on it.
- **Time per clip** runs from handing over the whole clip to getting the final
  text. For the cloud services it includes the internet round trip from the test
  Mac, so yours depends on your connection.
**Against Wispr Flow.** Wispr Flow has no file API, so it was tested as an app: each clip
played into its microphone, push-to-talk held, and its output captured. Its free plan's
weekly word limit allowed 105 clips (35 from each set). On those same clips:

| | All 105 clips | Real earnings calls (35) |
|---|---|---|
| Psyflow | 6.4% | 13.3% |
| Wispr Flow, speech recognition | 6.0% | 13.8% |
| Wispr Flow, final text after its AI rewrite | 9.0% | 19.5% |

Wispr Flow's speech recognition and Psyflow's are level: the gap is inside the margin of
error. Its AI cleanup then rewords sentences and drops phrases that were spoken, so the text
it pastes differed from what was said more often. From key release to pasted text it took
0.56 s (median), including its trip to the cloud.

- Both sides are normalized with OpenAI Whisper's English text normalizer, errors
  are pooled over each set, and every number has a 95% confidence interval.
  [BENCHMARKS.md](BENCHMARKS.md) has the full method and all results.

## Built for regulated work

What you say into Psyflow never reaches Psyflow's developers, a cloud provider or
anyone else. There's no account, no server and no vendor holding your data, which
answers the first question a compliance review asks about a dictation tool.

- **Health care (HIPAA).** A vendor that never creates, receives, keeps or sends
  patient information isn't a business associate, so dictating into your EHR or
  email with Psyflow doesn't add a third party to your HIPAA picture.
- **Finance (FINRA, SEC).** Dictated text goes straight into the app you're using,
  such as email, a CRM or chat, so it's captured by the archiving and supervision
  you already run for those channels. No outside service ever holds customer
  information, so there's no new service provider to vet. Psyflow's own history is
  not a books-and-records system, and firms that don't want local copies can switch
  off saving recordings and history.
- **Legal.** Privileged material stays on the attorney's own machine.
- **Defense and government.** There's no cloud component, so no server to
  accredit and no outside service for controlled unclassified information (CUI) to
  pass through, which matters to contractors working toward CMMC. Once installed it
  runs fully offline, and every network connection is documented in one file.

Psyflow isn't certified under HIPAA, SOC 2, FINRA or SEC rules, FedRAMP or any other
framework, has no DoD authority to operate, and none of this is legal advice. Your
compliance or security team decides how it fits your obligations.

## How Psyflow compares

| | Psyflow | Wispr&nbsp;Flow | Superwhisper | Handy |
|---|---|---|---|---|
| Price | **Free** | Pro&nbsp;$15/mo | Pro&nbsp;from&nbsp;$8.49/mo | Free |
| Free-tier&nbsp;limit | **None** | Weekly&nbsp;word&nbsp;cap | Pro&nbsp;features&nbsp;locked | None |
| Word&nbsp;error&nbsp;rate¹ | **6.4%** | 6.0% | Not&nbsp;tested | Not&nbsp;tested |
| Open&nbsp;source | **✓&nbsp;GPL‑3.0** | ✗ | ✗ | ✓&nbsp;MIT |
| Account&nbsp;needed | **✗** | ✓ | For&nbsp;Pro | ✗ |
| Speech&nbsp;recognition | **On&nbsp;your&nbsp;Mac** | Cloud&nbsp;only | Mac&nbsp;or&nbsp;cloud | On&nbsp;your&nbsp;Mac |
| Audio&nbsp;sent&nbsp;out | **✗** | ✓ | Cloud&nbsp;models | ✗ |
| Trains&nbsp;on&nbsp;your&nbsp;data | **✗** | Unless&nbsp;you&nbsp;opt&nbsp;out | ✗ | ✗ |
| Works&nbsp;offline | **✓** | ✗ | Partly | ✓ |
| Removes&nbsp;fillers | ✓ | ✓ | Pro | ✓ |
| Handles&nbsp;self-corrections | ✓ | ✓ | Not&nbsp;documented | ✗ |
| AI&nbsp;cleanup | **On&nbsp;your&nbsp;Mac,&nbsp;free** | Cloud | Pro,&nbsp;mostly&nbsp;cloud | Your&nbsp;own&nbsp;API&nbsp;key |
| Per-app&nbsp;modes | ✓ | Preset&nbsp;styles | Pro | One&nbsp;global&nbsp;prompt |
| Learns&nbsp;your&nbsp;writing&nbsp;style | **✓** | Presets | Not&nbsp;documented | ✗ |
| Edit&nbsp;text&nbsp;by&nbsp;voice | ✓ | Pro | Pro | ✗ |
| Dictionary | ✓ | ✓ | ✓ | ✓ |
| Snippets | ✓ | ✓ | Replacements&nbsp;only | ✗ |
| Fixes&nbsp;misheard&nbsp;names | ✓ | Not&nbsp;documented | Not&nbsp;documented | ✓ |
| Translate&nbsp;to&nbsp;English | ✓ | Pro | Pro | ✓ |
| History | ✓ | ✓ | ✓ | Last&nbsp;5 |
| Stats | ✓ | ✓ | ✓ | ✗ |
| Leaderboard | Opt-in | ✗ | ✗ | ✗ |
| Import&nbsp;from&nbsp;other&nbsp;apps | **✓** | Not&nbsp;documented | ✓ | ✗ |
| Press&nbsp;Enter&nbsp;after | Voice&nbsp;or&nbsp;auto | Voice&nbsp;(Pro,&nbsp;beta) | Hold&nbsp;Shift | Auto&nbsp;setting |
| Bluetooth-safe&nbsp;mic | Priority&nbsp;list | Built-in&nbsp;mic&nbsp;option | Mic&nbsp;priority | AirPods&nbsp;mode&nbsp;(beta) |

¹ Speech recognition on the same 105 public test clips, a statistical tie; Wispr Flow's
pasted text, after its AI rewrite, scored 9.0%. See [Benchmarks](#benchmarks).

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

<p align="center"><img src="docs/screenshots/activity.png" width="760" alt="Activity: words today, this week and all time, time saved, streak, words per minute and top apps."></p>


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
  saved, speed and streak rank, today, over the last 7 or 30 days, year to date or all
  time. Use it on several Macs and they count as one entry.
- **Activity:** words dictated, time saved, your streak, and a searchable history
  with the original audio.

## Models

Psyflow downloads models the first time it needs them, straight from where their
makers or quantizers publish them on Hugging Face (FluidInference, IBM, bartowski),
and keeps them on your Mac. Every file is pinned to an exact version and checked
against its SHA-256 before it's used; a file that doesn't match is deleted. There's
no Psyflow mirror in between. Setup shows each download and its size first.

| Part | Model | Size | License |
| --- | --- | --- | --- |
| Speech | [Cohere Transcribe 2.0 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml), via [FluidAudio](https://github.com/FluidInference/FluidAudio) | ~0.5 GB | Apache 2.0 |
| AI cleanup, Light (8 GB Macs) | [Granite 4.0 Micro](https://huggingface.co/ibm-granite/granite-4.0-micro-GGUF) (IBM), Q4_K_M | ~2.1 GB | Apache 2.0 |
| AI cleanup, Standard (16 GB+) | [Qwen2.5 7B Instruct](https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF), Q4_K_M | ~4.7 GB | Apache 2.0 |
| AI cleanup, Heavy (32 GB+) | [Qwen2.5 14B Instruct](https://huggingface.co/bartowski/Qwen2.5-14B-Instruct-GGUF), Q4_K_M | ~9 GB | Apache 2.0 |
| AI cleanup, Max (64 GB+) | [Qwen2.5 32B Instruct](https://huggingface.co/bartowski/Qwen2.5-32B-Instruct-GGUF), Q4_K_M | ~20 GB | Apache 2.0 |

In Secure mode the AI cleanup sizes are IBM Granite only, made in the US:

| Part | Model | Size | License |
| --- | --- | --- | --- |
| AI cleanup, Light | [Granite 4.0 Micro](https://huggingface.co/ibm-granite/granite-4.0-micro-GGUF), Q4_K_M | ~2.1 GB | Apache 2.0 |
| AI cleanup, Standard | [Granite 4.0 H-Tiny](https://huggingface.co/ibm-granite/granite-4.0-h-tiny-GGUF), Q4_K_M | ~4.2 GB | Apache 2.0 |
| AI cleanup, Heavy (32 GB+) | [Granite 4.0 H-Small](https://huggingface.co/ibm-granite/granite-4.0-h-small-GGUF), Q4_K_M | ~19.5 GB | Apache 2.0 |

Psyflow picks the AI cleanup size for your Mac and tells you what it picked; you
can choose another in Settings. The cleanup model runs with
[llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT), downloaded from its
GitHub release and checked the same way. If you set up Light before, your Qwen2.5
3B keeps working until you download Granite.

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
- History, recordings and the log are stored in `~/Library/Application Support/psyFlow`
  and never leave your Mac. Settings › Stored on this Mac can switch off saving
  recordings and writing dictated text to the log (both on by default). Protect
  that folder like any other personal files, for example with FileVault.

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

<p align="center"><img src="docs/screenshots/cleanup-and-microphone.png" width="680" alt="Settings: cleanup level (None, Light, Standard, Heavy), behavior switches and the microphone priority list."></p>

**Does it work in every app?**
It types into any app that accepts keyboard input, including browsers, chat apps,
editors and terminals. In remote-desktop windows it copies the text to the
clipboard for you to paste. In Moonlight it pastes for you.

**Can I switch from another dictation app?**
Yes. Setup offers it, or use Import on the Dictionary page. It brings in your
dictionary, corrections and snippets from Superwhisper, Wispr Flow, VoiceInk and
Handy.

**What's on the leaderboard?**
Joining adds your last 30 days of activity; anything older doesn't count. A second Mac
joins your entry with a one-time code and adds its own last 30 days, and the board adds your
Macs together, day by day, never past one person's daily limit. Display names, words dictated, time saved,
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
