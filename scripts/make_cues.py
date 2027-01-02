#!/usr/bin/env python3
"""Synthesizes Psyflow's start/stop cues from scratch (no samples), so they're ours to ship.

    python3 scripts/make_cues.py <style> <out_dir>      style: tap | click | soft | wood | pop | felt

Writes record-start.wav and record-stop.wav: short, quiet taps, higher for start than for stop.
"""
import math
import random
import struct
import sys
import wave

SR = 44_100
PEAK = 0.22  # the app plays cues at 35% volume on top of this


def render(samples, path):
    top = max(abs(s) for s in samples) or 1.0
    frames = b"".join(struct.pack("<h", int(max(-1, min(1, s / top * PEAK)) * 32767)) for s in samples)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(frames)


def fade(samples, ms_in=1.5, ms_out=6):
    n_in, n_out = int(SR * ms_in / 1000), int(SR * ms_out / 1000)
    for i in range(min(n_in, len(samples))):
        samples[i] *= 0.5 - 0.5 * math.cos(math.pi * i / n_in)
    for i in range(min(n_out, len(samples))):
        samples[-1 - i] *= i / n_out
    return samples


def wood(f, dur=0.09):
    """A small wooden bar: inharmonic partials (1, 2.76, 5.40) that die away fast, highs first."""
    partials = [(1.0, 1.0, 38), (2.76, 0.35, 70), (5.40, 0.12, 120)]
    out = []
    for i in range(int(SR * dur)):
        t = i / SR
        out.append(sum(a * math.exp(-d * t) * math.sin(2 * math.pi * f * r * t) for r, a, d in partials))
    return fade(out)


def pop(f0, f1, dur=0.07):
    """A soft bubble pop: a sine whose pitch drops quickly from f0 to f1."""
    out, phase = [], 0.0
    for i in range(int(SR * dur)):
        t = i / SR
        f = f1 + (f0 - f1) * math.exp(-t * 60)
        phase += 2 * math.pi * f / SR
        out.append(math.exp(-t * 45) * math.sin(phase))
    return fade(out)


def felt(f, dur=0.1):
    """A felt-hammer key: fundamental plus a little second harmonic and a short, dull thump."""
    rng = random.Random(7)
    out, lp = [], 0.0
    for i in range(int(SR * dur)):
        t = i / SR
        lp += 0.08 * (rng.uniform(-1, 1) - lp)  # low-passed noise for the hammer
        tone = math.sin(2 * math.pi * f * t) + 0.18 * math.sin(4 * math.pi * f * t)
        out.append(math.exp(-t * 32) * tone + 2.5 * math.exp(-t * 400) * lp)
    return fade(out)


def tap(f, decay=110, click=0.0, drop=0.0, dur=0.08):
    """A short, plain tap: a sine (pitch falling by `drop` of itself) that's gone in about 40 ms,
    with an optional bright click on the front."""
    rng = random.Random(3)
    out, phase, hp, prev = [], 0.0, 0.0, 0.0
    for i in range(int(SR * dur)):
        t = i / SR
        phase += 2 * math.pi * f * (1 - drop * (1 - math.exp(-t * 80))) / SR
        n = rng.uniform(-1, 1)
        hp = 0.6 * (hp + n - prev)  # high-passed noise for the click
        prev = n
        out.append(math.exp(-t * decay) * (math.sin(phase) + 0.1 * math.sin(2 * phase))
                   + click * math.exp(-t * 900) * hp)
    return fade(out, ms_in=1.0)


STYLES = {
    "tap": (lambda: tap(460), lambda: tap(300)),
    "click": (lambda: tap(480, click=0.5), lambda: tap(310, click=0.5)),
    "soft": (lambda: tap(420, decay=80, drop=0.08), lambda: tap(280, decay=80, drop=0.08)),
    "wood": (lambda: wood(520), lambda: wood(350)),
    "pop": (lambda: pop(760, 470), lambda: pop(430, 270)),
    "felt": (lambda: felt(660), lambda: felt(440)),
}

if __name__ == "__main__":
    style, out_dir = sys.argv[1], sys.argv[2]
    start, stop = STYLES[style]
    render(start(), f"{out_dir}/record-start.wav")
    render(stop(), f"{out_dir}/record-stop.wav")
