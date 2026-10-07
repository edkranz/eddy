#!/usr/bin/env python3
"""Synthesises Eddy's sound effects into ios/Eddy/Resources/Sounds/*.wav.

    python3 -m venv .venv && .venv/bin/pip install numpy scipy
    .venv/bin/python ios/scripts/sounds/generate_sounds.py                 # write the six final sounds
    .venv/bin/python ios/scripts/sounds/generate_sounds.py --variants DIR  # also write every candidate to DIR
    .venv/bin/python ios/scripts/sounds/generate_sounds.py --check         # analyse only, write nothing

The file names are a contract with `EddySound` (ios/Eddy/Core/Feedback/SoundEffects.swift); `rest_done`,
`workout_done`, `gtg_prompt` and `pr_hit` are also notification sounds, so they must stay under 30 s (they are under
1.5 s).

Aesthetic: the monochrome, fine-line redesign (docs/superpowers/specs/2026-10-06-redesign-design.md). Every sound is a
short struck "instrument" tone: a glassy FM or modal partial set, a filtered noise tick for the transient, no reverb and
no long tails. Energy sits between ~400 Hz and ~6 kHz so a phone speaker reproduces all of it: every sound is
high-passed at HPF_HZ (which also removes DC) and low-passed at LPF_HZ (keeps clicks from turning harsh).

Each sound has two or three candidate recipes (a, b, c). FINAL picks the one that ships; change it, or a recipe's
parameters, and re-run. Output is deterministic: the noise and the dither use fixed seeds.

Levels:
  - in-app pops (set_logged, gtg_logged) are normalised to POP_PEAK_DBFS sample peak;
  - notification sounds are normalised to their NOTIFY_LUFS max momentary loudness (BS.1770 K-weighting, 400 ms
    windows), then pulled down if their 4x-oversampled peak would exceed PEAK_CEILING_DBFS. rest_done is the
    loudest (it has to be heard across a gym), gtg_prompt the quietest (it interrupts the day).
Output format: 16-bit linear PCM, mono, 44.1 kHz, TPDF-dithered.
"""
from __future__ import annotations

import argparse
import os
import sys
import wave

import numpy as np
from scipy import signal

SR = 44_100
HPF_HZ = 380.0          # 2nd-order Butterworth high-pass: no sub-bass a phone cannot play, no DC
LPF_HZ = 7_500.0        # 2nd-order Butterworth low-pass: softens the noise transients
FADE_IN_S = 0.0008      # raised-cosine fade so the first sample is exactly 0 (no click)
FADE_OUT_S = 0.012      # raised-cosine fade over the tail
POP_PEAK_DBFS = -3.0
NOTIFY_LUFS = {'rest_done': -14.0, 'workout_done': -15.0, 'gtg_prompt': -16.0, 'pr_hit': -15.0}
PEAK_CEILING_DBFS = -1.0
SEED = 0xEDD1

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.normpath(os.path.join(HERE, '../../Eddy/Resources/Sounds'))

# Which candidate ships for each sound.
FINAL = {
    'set_logged': 'a',
    'gtg_logged': 'a',
    'rest_done': 'a',
    'workout_done': 'a',
    'gtg_prompt': 'a',
    'pr_hit': 'a',
}
NOTIFICATION_SOUNDS = set(NOTIFY_LUFS)
MAX_DURATION_S = {'set_logged': 0.15, 'gtg_logged': 0.15, 'rest_done': 1.5, 'workout_done': 1.5, 'gtg_prompt': 1.0,
                  'pr_hit': 1.0}


# ---------------------------------------------------------------------------------------------------------------------
# Building blocks. Times in seconds, frequencies in Hz, `tau` is an exponential decay time constant.

def timeline(dur: float) -> np.ndarray:
    return np.arange(int(round(dur * SR))) / SR


def note_hz(name: str) -> float:
    """'A5' -> 880.0. Sharps only (C#6)."""
    names = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B']
    pitch, octave = name[:-1], int(name[-1])
    midi = names.index(pitch) + 12 * (octave + 1)
    return 440.0 * 2 ** ((midi - 69) / 12)


def strike_env(t: np.ndarray, attack: float, tau: float) -> np.ndarray:
    """Raised-cosine attack, then exponential decay."""
    env = np.exp(-np.maximum(t - attack, 0.0) / tau)
    if attack > 0:
        rise = t < attack
        env[rise] = 0.5 - 0.5 * np.cos(np.pi * t[rise] / attack)
    return env


def modal(t: np.ndarray, f0: float, partials: list[tuple[float, float, float]], attack: float = 0.0006) -> np.ndarray:
    """A struck object: a sum of (ratio, amp, tau) sine partials, each with its own decay."""
    y = np.zeros_like(t)
    for ratio, amp, tau in partials:
        f = f0 * ratio
        if f >= SR / 2.2:
            continue
        y += amp * np.sin(2 * np.pi * f * t) * strike_env(t, attack, tau)
    return y


def fm_bell(t: np.ndarray, fc: float, ratio: float, index: float, tau_index: float, tau_amp: float,
            attack: float = 0.0008) -> np.ndarray:
    """Two-operator FM: the modulation index decays faster than the amplitude, so the strike is bright and the tail
    turns into a pure sine (the 'glass' quality)."""
    mod = index * np.exp(-t / tau_index) * np.sin(2 * np.pi * fc * ratio * t)
    return np.sin(2 * np.pi * fc * t + mod) * strike_env(t, attack, tau_amp)


def glide_blip(t: np.ndarray, f_start: float, f_end: float, tau_glide: float, tau_amp: float,
               harmonic2: float = 0.0, attack: float = 0.0006) -> np.ndarray:
    """A sine whose pitch falls exponentially from f_start to f_end: the 'pop' of a bubble or a key cap."""
    f = f_end + (f_start - f_end) * np.exp(-t / tau_glide)
    phase = 2 * np.pi * np.cumsum(f) / SR
    y = np.sin(phase) + harmonic2 * np.sin(2 * phase)
    return y * strike_env(t, attack, tau_amp)


def tick(t: np.ndarray, center: float, q: float, tau: float, rng: np.random.Generator) -> np.ndarray:
    """A band-passed noise burst: the mechanical 'tk' at the front of a strike."""
    n = rng.standard_normal(len(t)) * strike_env(t, 0.0002, tau)
    b, a = signal.iirpeak(center, q, fs=SR)
    y = signal.lfilter(b, a, n)
    return y / (np.max(np.abs(y)) + 1e-12)


def place(buf: np.ndarray, sound: np.ndarray, at: float, gain: float = 1.0) -> None:
    """Mixes `sound` into `buf` at time `at`, fading its last FADE_OUT_S out so a note cut short never clicks."""
    i = int(round(at * SR))
    n = min(len(sound), len(buf) - i)
    part = gain * sound[:n].copy()
    k = min(n, int(FADE_OUT_S * SR))
    part[n - k:] *= 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, k))
    buf[i:i + n] += part


# Timbres shared by several sounds (so the set reads as one instrument).

def glass_note(f: float, dur: float, tau: float, brightness: float = 1.0) -> np.ndarray:
    """A small glass/metal bar: FM strike plus an inharmonic modal shimmer."""
    t = timeline(dur)
    body = fm_bell(t, f, ratio=1.4, index=1.6 * brightness, tau_index=0.018, tau_amp=tau)
    shimmer = modal(t, f, [(2.76, 0.10 * brightness, tau * 0.25), (5.40, 0.035 * brightness, tau * 0.12)])
    return body + shimmer


def soft_note(f: float, dur: float, tau: float, attack: float = 0.006) -> np.ndarray:
    """A rounder sine 'tap' with a hint of 2nd and 3rd harmonic (heard as warmth on a small speaker)."""
    t = timeline(dur)
    return modal(t, f, [(1.0, 1.0, tau), (2.0, 0.18, tau * 0.5), (3.0, 0.05, tau * 0.3)], attack=attack)


# ---------------------------------------------------------------------------------------------------------------------
# Recipes. Each returns {variant: samples}. A short description of each candidate is in DESCRIPTIONS.

def set_logged(rng: np.random.Generator, pitch: float = 1.0, weight: float = 1.0) -> dict[str, np.ndarray]:
    """`pitch` scales every frequency, `weight` scales decay times (gtg_logged reuses these with lighter values)."""
    out = {}
    # a: glassy pop. A sine dropping 1720 -> 980 Hz in ~7 ms, a small FM glint, a faint key tick.
    dur = 0.130
    t = timeline(dur)
    y = glide_blip(t, 1720 * pitch, 980 * pitch, tau_glide=0.007, tau_amp=0.022 * weight, harmonic2=0.12)
    y += 0.28 * fm_bell(t, 2940 * pitch, ratio=1.41, index=1.2, tau_index=0.006, tau_amp=0.010 * weight)
    y += 0.16 * tick(t, 4200 * pitch, 2.5, 0.0018, rng)
    out['a'] = y
    # b: precision tick. A bright FM blip, like a watch crown click, with a crisper noise transient.
    dur = 0.110
    t = timeline(dur)
    y = fm_bell(t, 1760 * pitch, ratio=1.5, index=2.2, tau_index=0.008, tau_amp=0.017 * weight)
    y += 0.30 * tick(t, 5200 * pitch, 3.0, 0.0012, rng)
    out['b'] = y
    # c: wood key. An inharmonic wood-block partial set at 940 Hz with a typewriter-like tick.
    dur = 0.140
    t = timeline(dur)
    y = modal(t, 940 * pitch, [(1.0, 1.0, 0.024 * weight), (2.57, 0.42, 0.014 * weight),
                               (4.90, 0.16, 0.007 * weight)])
    y += 0.30 * tick(t, 3300 * pitch, 2.0, 0.0015, rng)
    out['c'] = y
    return out


def gtg_logged(rng: np.random.Generator) -> dict[str, np.ndarray]:
    """The same pop, four semitones higher and shorter, so it reads as the lighter sibling."""
    return set_logged(rng, pitch=2 ** (4 / 12), weight=0.78)


def rest_done(rng: np.random.Generator) -> dict[str, np.ndarray]:
    out = {}
    # a: two glass tones a fifth apart (E6 -> B6), rising: a clear "time" without being an alarm.
    buf = np.zeros(int(0.95 * SR))
    place(buf, glass_note(note_hz('E6'), 0.80, 0.150), 0.000)
    place(buf, glass_note(note_hz('B6'), 0.80, 0.200), 0.150)
    t = timeline(0.01)
    place(buf, tick(t, 5000, 3.0, 0.0010, rng), 0.000, 0.10)
    place(buf, tick(t, 5000, 3.0, 0.0010, rng), 0.150, 0.10)
    out['a'] = buf
    # b: three instrument ticks, G6 G6 C7, the last one rings slightly: a stopwatch's "done".
    buf = np.zeros(int(0.80 * SR))
    for at, note, tau in [(0.000, 'G6', 0.045), (0.110, 'G6', 0.045), (0.220, 'C7', 0.150)]:
        place(buf, glass_note(note_hz(note), 0.55, tau, brightness=0.8), at)
    out['b'] = buf
    # c: a chime: C6 and G6 struck 45 ms apart with a longer ring.
    buf = np.zeros(int(1.30 * SR))
    place(buf, glass_note(note_hz('C6'), 1.25, 0.300), 0.000)
    place(buf, glass_note(note_hz('G6'), 1.20, 0.280), 0.045, 0.85)
    out['c'] = buf
    return out


def workout_done(rng: np.random.Generator) -> dict[str, np.ndarray]:
    out = {}
    # a: a rising open arpeggio G5 C6 G6 that settles on a fifth-plus-octave dyad: a small "resolve".
    buf = np.zeros(int(1.40 * SR))
    place(buf, glass_note(note_hz('G5'), 0.50, 0.090), 0.000, 0.80)
    place(buf, glass_note(note_hz('C6'), 0.60, 0.110), 0.095, 0.85)
    place(buf, glass_note(note_hz('G6'), 1.15, 0.330), 0.190, 0.90)
    place(buf, soft_note(note_hz('C6'), 1.15, 0.300, attack=0.004), 0.190, 0.55)
    out['a'] = buf
    # b: a two-strike cadence: D6, then a C6 + G6 dyad a beat later.
    buf = np.zeros(int(1.30 * SR))
    place(buf, glass_note(note_hz('D6'), 0.50, 0.090), 0.000, 0.85)
    place(buf, glass_note(note_hz('C6'), 1.10, 0.320), 0.140, 0.80)
    place(buf, glass_note(note_hz('G6'), 1.10, 0.280), 0.152, 0.65)
    out['b'] = buf
    # c: a strummed C6 / G6 / C7 chord: one gesture, quick to land.
    buf = np.zeros(int(1.20 * SR))
    for i, (note, gain) in enumerate([('C6', 0.8), ('G6', 0.7), ('C7', 0.55)]):
        place(buf, glass_note(note_hz(note), 1.10, 0.280 - 0.04 * i), 0.030 * i, gain)
    out['c'] = buf
    return out


def gtg_prompt(rng: np.random.Generator) -> dict[str, np.ndarray]:
    out = {}
    # a: two soft taps rising a fourth (A5 -> D6): a polite nudge, softer attack than rest_done.
    buf = np.zeros(int(0.75 * SR))
    place(buf, soft_note(note_hz('A5'), 0.45, 0.090), 0.000, 0.9)
    place(buf, soft_note(note_hz('D6'), 0.62, 0.140), 0.130)
    place(buf, 0.18 * glass_note(note_hz('D7'), 0.30, 0.040, brightness=0.5), 0.130)
    out['a'] = buf
    # b: a double knock on one glass note (C6), the second quieter.
    buf = np.zeros(int(0.60 * SR))
    place(buf, glass_note(note_hz('C6'), 0.40, 0.070, brightness=0.6), 0.000)
    place(buf, glass_note(note_hz('C6'), 0.45, 0.110, brightness=0.6), 0.115, 0.7)
    out['b'] = buf
    # c: one soft swelled B5 with an octave shimmer: a breath, not a knock.
    buf = np.zeros(int(0.80 * SR))
    place(buf, soft_note(note_hz('B5'), 0.78, 0.190, attack=0.025), 0.000)
    place(buf, soft_note(note_hz('B6'), 0.78, 0.120, attack=0.030), 0.004, 0.25)
    out['c'] = buf
    return out


def pr_hit(rng: np.random.Generator) -> dict[str, np.ndarray]:
    """A personal record (the live workout's PR toast, and its lock-screen notification). Brighter and quicker than
    workout_done: a small sparkle that lands on top of the set_logged pop it follows."""
    out = {}
    # a: a quick rising C6 E6 G6 run that rings out on C7 over a soft C6/G6 bed, with a high glint on the landing.
    buf = np.zeros(int(0.95 * SR))
    for at, note, tau, gain in [(0.000, 'C6', 0.060, 0.65), (0.055, 'E6', 0.060, 0.70), (0.110, 'G6', 0.070, 0.75)]:
        place(buf, glass_note(note_hz(note), 0.35, tau), at, gain)
    place(buf, glass_note(note_hz('C7'), 0.80, 0.230, brightness=1.1), 0.165, 0.90)
    place(buf, soft_note(note_hz('G6'), 0.78, 0.190, attack=0.004), 0.165, 0.35)
    place(buf, soft_note(note_hz('C6'), 0.78, 0.200, attack=0.004), 0.165, 0.30)
    t = timeline(0.01)
    place(buf, tick(t, 6000, 3.0, 0.0008, rng), 0.165, 0.08)
    out['a'] = buf
    # b: a coin: a short B6 strike, then a long E7 (a fourth up).
    buf = np.zeros(int(0.80 * SR))
    place(buf, glass_note(note_hz('B6'), 0.20, 0.040), 0.000, 0.80)
    place(buf, glass_note(note_hz('E7'), 0.70, 0.220), 0.075)
    out['b'] = buf
    # c: one bright C7 + G7 strike with an octave-down body: a single "ting".
    buf = np.zeros(int(0.90 * SR))
    place(buf, glass_note(note_hz('C7'), 0.85, 0.280, brightness=1.2), 0.000)
    place(buf, glass_note(note_hz('G7'), 0.70, 0.180, brightness=0.8), 0.006, 0.45)
    place(buf, soft_note(note_hz('C6'), 0.85, 0.250, attack=0.003), 0.000, 0.40)
    out['c'] = buf
    return out


RECIPES = {
    'set_logged': set_logged,
    'gtg_logged': gtg_logged,
    'rest_done': rest_done,
    'workout_done': workout_done,
    'gtg_prompt': gtg_prompt,
    'pr_hit': pr_hit,
}

DESCRIPTIONS = {
    ('set_logged', 'a'): 'Glassy pop: a sine dropping 1720 to 980 Hz with an FM glint and a faint key tick.',
    ('set_logged', 'b'): 'Precision tick: a bright FM blip with a crisp transient, like a watch crown.',
    ('set_logged', 'c'): 'Wood key: an inharmonic wood-block strike with a typewriter tick.',
    ('gtg_logged', 'a'): 'The glassy pop, four semitones up and shorter.',
    ('gtg_logged', 'b'): 'The precision tick, four semitones up and shorter.',
    ('gtg_logged', 'c'): 'The wood key, four semitones up and shorter.',
    ('rest_done', 'a'): 'Two glass tones rising a fifth (E6, B6).',
    ('rest_done', 'b'): 'Three instrument ticks (G6 G6 C7), the last one rings.',
    ('rest_done', 'c'): 'A C6 and G6 glass chime with a longer ring.',
    ('workout_done', 'a'): 'A rising G5 C6 G6 arpeggio settling on an open dyad.',
    ('workout_done', 'b'): 'A two-strike cadence: D6, then a C6 and G6 dyad.',
    ('workout_done', 'c'): 'A strummed C6 G6 C7 chord.',
    ('gtg_prompt', 'a'): 'Two soft taps rising a fourth (A5, D6).',
    ('gtg_prompt', 'b'): 'A double knock on one glass note (C6).',
    ('gtg_prompt', 'c'): 'One soft swelled B5 with an octave shimmer.',
    ('pr_hit', 'a'): 'A quick rising C6 E6 G6 run ringing out on C7 over a soft bed.',
    ('pr_hit', 'b'): 'A coin: a short B6, then a long E7.',
    ('pr_hit', 'c'): 'One bright C7 and G7 strike with an octave-down body.',
}


# ---------------------------------------------------------------------------------------------------------------------
# Mastering and analysis.

def _biquad(kind: str, f0: float, q: float, gain_db: float = 0.0) -> tuple[np.ndarray, np.ndarray]:
    """RBJ cookbook biquads, used for the BS.1770 K-weighting filters at 44.1 kHz."""
    a_ = 10 ** (gain_db / 40)
    w0 = 2 * np.pi * f0 / SR
    alpha = np.sin(w0) / (2 * q)
    cw = np.cos(w0)
    if kind == 'high_shelf':
        sa = 2 * np.sqrt(a_) * alpha
        b = [a_ * ((a_ + 1) + (a_ - 1) * cw + sa), -2 * a_ * ((a_ - 1) + (a_ + 1) * cw),
             a_ * ((a_ + 1) + (a_ - 1) * cw - sa)]
        a = [(a_ + 1) - (a_ - 1) * cw + sa, 2 * ((a_ - 1) - (a_ + 1) * cw), (a_ + 1) - (a_ - 1) * cw - sa]
    elif kind == 'high_pass':
        b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
        a = [1 + alpha, -2 * cw, 1 - alpha]
    else:
        raise ValueError(kind)
    return np.array(b) / a[0], np.array(a) / a[0]


def k_weight(x: np.ndarray) -> np.ndarray:
    b, a = _biquad('high_shelf', 1500.0, 1 / np.sqrt(2), 4.0)
    y = signal.lfilter(b, a, x)
    b, a = _biquad('high_pass', 38.0, 0.5)
    return signal.lfilter(b, a, y)


def max_momentary_lufs(x: np.ndarray) -> float:
    """Loudest 400 ms window (100 ms hop). A sound shorter than 400 ms is measured over a 400 ms window, so very
    short sounds read quieter, which matches how they are heard."""
    w = int(0.4 * SR)
    padded = np.concatenate([x, np.zeros(w)])
    kw = k_weight(padded) ** 2
    hop = int(0.1 * SR)
    best = max(np.mean(kw[i:i + w]) for i in range(0, max(1, len(x) - w // 4), hop))
    return -0.691 + 10 * np.log10(best + 1e-20)


def true_peak_dbfs(x: np.ndarray) -> float:
    return 20 * np.log10(np.max(np.abs(signal.resample_poly(x, 4, 1))) + 1e-12)


def master(name: str, x: np.ndarray) -> np.ndarray:
    sos = signal.butter(2, HPF_HZ, 'highpass', fs=SR, output='sos')
    x = signal.sosfilt(sos, x)
    sos = signal.butter(2, LPF_HZ, 'lowpass', fs=SR, output='sos')
    x = signal.sosfilt(sos, x)
    x = x - np.mean(x)
    n_in, n_out = max(2, int(FADE_IN_S * SR)), int(FADE_OUT_S * SR)
    x[:n_in] *= 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, n_in))
    x[-n_out:] *= 0.5 + 0.5 * np.cos(np.linspace(0, np.pi, n_out))
    x[0] = x[-1] = 0.0
    if name in NOTIFICATION_SOUNDS:
        x = x * 10 ** ((NOTIFY_LUFS[name] - max_momentary_lufs(x)) / 20)
        over = true_peak_dbfs(x) - PEAK_CEILING_DBFS
        if over > 0:
            x = x * 10 ** (-over / 20)
    else:
        x = x * 10 ** (POP_PEAK_DBFS / 20) / np.max(np.abs(x))
    return x


def to_pcm16(x: np.ndarray, rng: np.random.Generator) -> np.ndarray:
    dither = (rng.random(len(x)) - rng.random(len(x))) / 32768.0
    dither[0] = dither[-1] = 0.0
    return np.clip(np.round((x + dither) * 32767), -32768, 32767).astype('<i2')


def write_wav(path: str, pcm: np.ndarray) -> None:
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def analyse(name: str, pcm: np.ndarray) -> tuple[dict, list[str]]:
    x = pcm.astype(np.float64) / 32768.0
    spec = np.abs(np.fft.rfft(x * np.hanning(len(x)))) ** 2
    freqs = np.fft.rfftfreq(len(x), 1 / SR)
    total = spec.sum() + 1e-20
    env = np.abs(signal.hilbert(x))
    above = np.nonzero(env > np.max(env) * 10 ** (-40 / 20))[0]
    pre_fade = env[-int(FADE_OUT_S * SR) - int(0.02 * SR):-int(FADE_OUT_S * SR)]
    stats = {
        'dur_ms': 1000 * len(x) / SR,
        'peak_dbfs': 20 * np.log10(np.max(np.abs(x)) + 1e-12),
        'true_peak_dbfs': true_peak_dbfs(x),
        'rms_dbfs': 10 * np.log10(np.mean(x ** 2) + 1e-20),
        'lufs_m_max': max_momentary_lufs(x),
        'centroid_hz': float((freqs * spec).sum() / total),
        'below_400': float(spec[freqs < 400].sum() / total),
        'above_6k': float(spec[freqs > 6000].sum() / total),
        'dc': float(np.mean(x)),
        'first_last': float(max(abs(x[0]), abs(x[-1]))),
        't40_ms': 1000 * above[-1] / SR,
        'tail_db': 20 * np.log10(np.max(pre_fade) / np.max(env) + 1e-12),
    }
    problems = []
    if stats['dur_ms'] > 1000 * MAX_DURATION_S[name] + 0.5:
        problems.append(f'too long ({stats["dur_ms"]:.0f} ms)')
    if stats['true_peak_dbfs'] > -0.5:
        problems.append('true peak above -0.5 dBFS')
    if stats['first_last'] > 0.001:
        problems.append('first or last sample is not silent (click)')
    if stats['tail_db'] > -30:
        problems.append(f'tail cut off at {stats["tail_db"]:.0f} dB')
    if abs(stats['dc']) > 1e-3:
        problems.append('DC offset')
    if stats['below_400'] > 0.05:
        problems.append('energy below 400 Hz')
    return stats, problems


def fmt(label: str, s: dict) -> str:
    return (f'{label:<18} {s["dur_ms"]:6.0f} ms  peak {s["peak_dbfs"]:6.1f}  tp {s["true_peak_dbfs"]:6.1f}  '
            f'rms {s["rms_dbfs"]:6.1f}  LUFS-M {s["lufs_m_max"]:6.1f}  centroid {s["centroid_hz"]:5.0f} Hz  '
            f'<400 {100 * s["below_400"]:4.1f}%  >6k {100 * s["above_6k"]:4.1f}%  '
            f'-40dB at {s["t40_ms"]:4.0f} ms  tail {s["tail_db"]:5.1f} dB')


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--variants', metavar='DIR', help='also write every candidate as DIR/<name>__<variant>.wav')
    ap.add_argument('--check', action='store_true', help='analyse only; write nothing')
    args = ap.parse_args()

    failed = False
    if not args.check:
        os.makedirs(OUT_DIR, exist_ok=True)
    if args.variants:
        os.makedirs(args.variants, exist_ok=True)
    for name, recipe in RECIPES.items():
        # One generator per sound, so editing one recipe never changes another sound's noise.
        rng = np.random.default_rng([SEED, list(RECIPES).index(name)])
        variants = recipe(rng)
        for key, raw in variants.items():
            pcm = to_pcm16(master(name, raw), rng)
            stats, problems = analyse(name, pcm)
            chosen = key == FINAL[name]
            print(fmt(f'{name}{"*" if chosen else " "}{key}', stats) + ('  !! ' + '; '.join(problems) if problems else ''))
            if chosen and problems:
                failed = True
            if args.check:
                continue
            if args.variants:
                write_wav(os.path.join(args.variants, f'{name}__{key}.wav'), pcm)
            if chosen:
                write_wav(os.path.join(OUT_DIR, f'{name}.wav'), pcm)
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
