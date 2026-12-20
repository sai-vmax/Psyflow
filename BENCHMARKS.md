# Benchmarks

How accurately and how fast Psyflow turns speech into text, next to Apple's built-in
speech recognition and three cloud services. Run December 19–20, 2026.

## Summary

**Scale:** 6,485 public clips, 8 engine setups on every clip plus Wispr Flow on 105 of
them: 51,985 transcriptions, one run each, December 19–20, 2026.

- **Across all 6,485 clips, Psyflow made fewer errors than OpenAI, Deepgram and Apple:**
  ElevenLabs 3.35%, Psyflow 3.93%, OpenAI 4.23%, Apple 4.75%, Deepgram 5.21%. Psyflow's
  lead over each of those three held in all 1,000 statistical resamples.
- **Against Wispr Flow, on the same 105 clips, speech recognition is level** (Psyflow 6.4%,
  Wispr Flow 6.0%; the gap is inside the margin of error). After Wispr Flow's AI cleanup
  rewords the text, what it pastes scores 9.0%.
- Apple's built-in Dictation made 13.46% errors across all 6,485 clips, more than three times
  Psyflow's 3.93%.
- ElevenLabs Scribe v3 is the one engine clearly ahead.
- Psyflow transcribes a clip in about 130 ms on the Mac. The cloud services took about
  500 ms, including the trip over the internet, and Wispr Flow took 560 ms from key
  release to pasted text.
- Psyflow sent nothing anywhere. Every cloud number required uploading the audio.

## Results

Word error rate is the share of words a transcript gets wrong (substituted, missing or
extra), pooled over every clip in the set. Lower is better. The 95% interval comes from
resampling the clips 1,000 times. Time per clip runs from handing over the whole clip to
receiving the final text.

### Earnings-22 (926 clips of real earnings calls)

| Engine | Word error rate | 95% interval | Time per clip, median | 90th percentile | Failed |
|---|---|---|---|---|---|
| Psyflow, verbatim mode | 11.13% | 10.02–12.32% | 141 ms | 220 ms | 0 |
| ElevenLabs Scribe v3 (cloud) | 11.17% | 10.11–12.41% | 517 ms | 729 ms | 0 |
| Deepgram Nova-3 (cloud) | 12.69% | 11.67–13.83% | 558 ms | 859 ms | 0 |
| Psyflow, default (Cohere Transcribe 2.0 Nano) | 12.70% | 11.58–13.90% | 133 ms | 203 ms | 0 |
| OpenAI gpt-transcribe (cloud) | 13.40% | 12.28–14.58% | 549 ms | 732 ms | 0 |
| Psyflow, Parakeet TDT 0.6B v3 | 13.76% | 12.65–14.93% | 55 ms | 85 ms | 0 |
| Apple SpeechAnalyzer, SpeechTranscriber | 15.47% | 14.32–16.66% | 157 ms | 310 ms | 0 |
| Apple SpeechAnalyzer, DictationTranscriber | 26.80% | 25.43–28.19% | 366 ms | 966 ms | 0 |

### LibriSpeech test-clean (2,620 clips)

| Engine | Word error rate | 95% interval | Time per clip, median | 90th percentile | Failed |
|---|---|---|---|---|---|
| ElevenLabs Scribe v3 (cloud) | 1.41% | 1.28–1.55% | 497 ms | 730 ms | 0 |
| Psyflow, verbatim mode | 1.64% | 1.50–1.80% | 135 ms | 231 ms | 0 |
| Psyflow, default (Cohere Transcribe 2.0 Nano) | 1.69% | 1.54–1.84% | 135 ms | 229 ms | 0 |
| OpenAI gpt-transcribe (cloud) | 1.72% | 1.55–1.88% | 555 ms | 786 ms | 0 |
| Apple SpeechAnalyzer, SpeechTranscriber | 1.83% | 1.67–1.99% | 142 ms | 333 ms | 0 |
| Psyflow, Parakeet TDT 0.6B v3 | 1.99% | 1.83–2.15% | 53 ms | 86 ms | 0 |
| Deepgram Nova-3 (cloud) | 2.58% | 2.39–2.76% | 532 ms | 815 ms | 0 |
| Apple SpeechAnalyzer, DictationTranscriber | 7.78% | 7.49–8.11% | 179 ms | 473 ms | 0 |

### LibriSpeech test-other (2,939 clips)

| Engine | Word error rate | 95% interval | Time per clip, median | 90th percentile | Failed |
|---|---|---|---|---|---|
| ElevenLabs Scribe v3 (cloud) | 2.79% | 2.60–2.99% | 478 ms | 695 ms | 0 |
| Psyflow, verbatim mode | 3.30% | 3.08–3.52% | 127 ms | 207 ms | 0 |
| Psyflow, default (Cohere Transcribe 2.0 Nano) | 3.36% | 3.14–3.58% | 127 ms | 208 ms | 0 |
| OpenAI gpt-transcribe (cloud) | 3.81% | 3.57–4.06% | 533 ms | 735 ms | 0 |
| Psyflow, Parakeet TDT 0.6B v3 | 3.84% | 3.61–4.07% | 50 ms | 74 ms | 0 |
| Apple SpeechAnalyzer, SpeechTranscriber | 4.23% | 3.98–4.50% | 127 ms | 275 ms | 0 |
| Deepgram Nova-3 (cloud) | 5.43% | 5.15–5.73% | 452 ms | 738 ms | 0 |
| Apple SpeechAnalyzer, DictationTranscriber | 14.87% | 14.40–15.36% | 208 ms | 625 ms | 0 |

## Wispr Flow

Wispr Flow has no public file API, so it was tested as people use it: each clip played
into its microphone through a virtual audio device while its push-to-talk was held,
and the text it pasted into TextEdit was captured. Its settings were left at their
defaults (light cleanup, formal style). Its free plan's weekly word limit allowed 105
clips, 35 from each set, taken in turn; the other engines are scored on exactly the
same 105 clips here.

| Engine | All 105 clips | Earnings-22 (35) | LibriSpeech clean (35) | LibriSpeech other (35) |
|---|---|---|---|---|
| ElevenLabs Scribe v3 (cloud) | 5.66% | 12.11% | 1.30% | 3.35% |
| Wispr Flow, speech recognition | 6.02% | 13.80% | 1.30% | 2.62% |
| **Psyflow, default** | **6.43%** | **13.28%** | **1.82%** | **3.94%** |
| OpenAI gpt-transcribe (cloud) | 6.70% | 13.80% | 1.69% | 4.37% |
| Deepgram Nova-3 (cloud) | 7.46% | 14.58% | 3.24% | 4.23% |
| Apple SpeechTranscriber | 8.13% | 18.23% | 1.30% | 4.52% |
| Wispr Flow, final text after its AI rewrite | 8.99% | 19.53% | 2.33% | 4.66% |
| Apple DictationTranscriber (built-in Dictation) | 18.11% | 33.20% | 6.87% | 13.85% |

Wispr Flow keeps the raw recognition of every dictation in its local history next to the
text it pasted, so both were read back after the run and matched to the clips by the pasted
text (all 105 matched).

**Speech recognition:** Wispr Flow and Psyflow are level. Psyflow had fewer errors in only
13% of 2,000 paired resamples, so neither is reliably ahead; Psyflow is slightly ahead on the
earnings calls and Wispr Flow on the audiobook sets.

**Final text:** Wispr Flow's AI cleanup rewords sentences and drops phrases that were spoken,
so the text it pasted differed from what was said more often (8.99%). Psyflow's figures are
its speech recognition; its own AI cleanup was not part of this test. Wispr Flow's time from
key release to pasted text was 561 ms median and 726 ms at the 90th percentile.

## What was tested

**Sets**

- **Earnings-22:** real company earnings calls with accents, figures and financial
  terms. 926 segments of 1 to 30 seconds, drawn with a fixed random seed from the
  chunked test split published as `distil-whisper/earnings22`.
- **LibriSpeech test-clean and test-other:** every utterance of both standard test sets
  (read audiobook speech; "other" is the harder half). These sets are old and public,
  so cloud models may have been trained on them. Earnings-22 is the better guide to
  everyday dictation.

All audio was converted once to 16 kHz mono and every engine got the same files.

**Engines**

| Engine | How it ran |
|---|---|
| Psyflow, default | Cohere Transcribe 2.0 Nano on the Neural Engine (FluidAudio 0.18.7), the model and settings Psyflow uses out of the box |
| Psyflow, verbatim mode | Same model, verbatim transcript; what Psyflow uses when filler cleanup is off |
| Psyflow, Parakeet | Parakeet TDT 0.6B v3, Psyflow's alternative speech model |
| Apple SpeechTranscriber | macOS 26.5 SpeechAnalyzer, `SpeechTranscriber` with the transcription preset, on device |
| Apple DictationTranscriber | macOS 26.5 SpeechAnalyzer, `DictationTranscriber` with the long-dictation preset, on device |
| OpenAI | `gpt-transcribe` through the transcriptions API, language set to English |
| Deepgram | `nova-3` through the pre-recorded API, language English, smart formatting on, model-improvement program opted out |
| ElevenLabs | `scribe_v3` through the speech-to-text API, language English, audio-event tags off |

Psyflow's AI cleanup and number formatting were not used, so every engine is measured on
speech recognition alone. Local engines ran one clip at a time on a Mac Studio (M3 Ultra,
96 GB) after one warm-up clip. Cloud services were called four requests at a time from
the same Mac over a home internet connection, with each request timed on its own.

**Scoring**

Reference and transcript are both normalized with OpenAI Whisper's English text
normalizer (case, punctuation, numbers written as digits or words, filler words and
spelling variants made equal), then compared word by word. A clip that fails counts as
every word wrong; no clip failed on any engine.

## Limits

- Cloud timing depends on your connection and the provider's load that day.
- Wispr Flow was measured on 105 clips, not 6,485, because its free plan's weekly word
  limit stopped the run, so its comparison has a wider margin of error.
- Each engine ran once. Cloud models change without notice, so a rerun next month may
  differ.
- One Mac, one run. Psyflow's speed scales with the chip; the M3 Ultra is near the top.
- Word error rate doesn't capture formatting quality, such as punctuation, casing and
  numbers, which is what Psyflow's cleanup handles after recognition.
