"""Tiny additive / subtractive synthesizer used to make Crusaders' built-in sound effects.

Every sound is generated from code in this folder, so they are original works of the project with no
third-party samples. Nothing here is random at run time: each sound seeds its own generator, so running
the script twice gives the same files.
"""

from __future__ import annotations

import numpy as np
from scipy import signal

RATE = 44100


def t_axis(seconds: float) -> np.ndarray:
    return np.arange(int(seconds * RATE)) / RATE


def silence(seconds: float) -> np.ndarray:
    return np.zeros(int(seconds * RATE))


# MARK: envelopes

def adsr(n: int, attack=0.01, decay=0.1, sustain=0.6, release=0.2) -> np.ndarray:
    a, d, r = (max(1, int(x * RATE)) for x in (attack, decay, release))
    s = max(0, n - a - d - r)
    env = np.concatenate([
        np.linspace(0, 1, a, endpoint=False),
        np.linspace(1, sustain, d, endpoint=False),
        np.full(s, sustain),
        np.linspace(sustain, 0, r),
    ])
    return _fit(env, n)


def perc(n: int, attack=0.003, decay=0.3) -> np.ndarray:
    """A hit: quick rise, exponential fall (decay = time to about -60 dB)."""
    a = max(1, int(attack * RATE))
    t = np.arange(n - a) / RATE if n > a else np.zeros(0)
    tail = np.exp(-6.9 * t / max(decay, 1e-3))
    return _fit(np.concatenate([np.linspace(0, 1, a, endpoint=False), tail]), n)


def swell(n: int, peak=0.7, attack_curve=2.0) -> np.ndarray:
    """Rises to `peak` of the way through, then falls away smoothly."""
    p = max(1, int(n * peak))
    up = np.linspace(0, 1, p) ** attack_curve
    down = np.linspace(1, 0, n - p) ** 1.5
    return np.concatenate([up, down])


def _fit(env: np.ndarray, n: int) -> np.ndarray:
    if len(env) >= n:
        return env[:n]
    return np.concatenate([env, np.zeros(n - len(env))])


# MARK: oscillators

def phase_of(freq, n: int) -> np.ndarray:
    freq = np.broadcast_to(np.asarray(freq, dtype=float), (n,))
    return 2 * np.pi * np.cumsum(freq) / RATE


def sine(freq, seconds: float) -> np.ndarray:
    n = int(seconds * RATE)
    return np.sin(phase_of(freq, n))


def saw(freq, seconds: float, harmonics=24) -> np.ndarray:
    """Band-limited-ish saw built from harmonics (keeps the highs soft)."""
    n = int(seconds * RATE)
    ph = phase_of(freq, n)
    f = np.broadcast_to(np.asarray(freq, dtype=float), (n,))
    out = np.zeros(n)
    for k in range(1, harmonics + 1):
        mask = (f * k) < RATE / 2.5
        out += mask * np.sin(k * ph) / k
    return out * 0.6


def square(freq, seconds: float, harmonics=15) -> np.ndarray:
    n = int(seconds * RATE)
    ph = phase_of(freq, n)
    out = np.zeros(n)
    for k in range(1, harmonics * 2, 2):
        out += np.sin(k * ph) / k
    return out * 0.8


def fm(carrier, ratio: float, index, seconds: float) -> np.ndarray:
    n = int(seconds * RATE)
    c = np.broadcast_to(np.asarray(carrier, dtype=float), (n,))
    mod = np.sin(phase_of(c * ratio, n))
    idx = np.broadcast_to(np.asarray(index, dtype=float), (n,))
    return np.sin(phase_of(c, n) + idx * mod)


def glide(f0: float, f1: float, seconds: float, curve="exp") -> np.ndarray:
    n = int(seconds * RATE)
    if curve == "exp":
        return f0 * (f1 / f0) ** np.linspace(0, 1, n)
    return np.linspace(f0, f1, n)


def noise(seconds: float, rng: np.random.Generator) -> np.ndarray:
    return rng.uniform(-1, 1, int(seconds * RATE))


def pink(seconds: float, rng: np.random.Generator) -> np.ndarray:
    white = noise(seconds, rng)
    b, a = [0.049922035, -0.095993537, 0.050612699, -0.004408786], [1, -2.494956002, 2.017265875, -0.522189400]
    return signal.lfilter(b, a, white) * 3.5


def bell(freq: float, seconds: float, decay=1.2, brightness=1.0) -> np.ndarray:
    """Inharmonic struck-metal partials."""
    n = int(seconds * RATE)
    out = np.zeros(n)
    for ratio, amp, d in [(1, 1, 1), (2.76, 0.5 * brightness, 0.6), (5.4, 0.25 * brightness, 0.35),
                          (8.93, 0.12 * brightness, 0.2)]:
        if freq * ratio < RATE / 2.2:
            out += amp * np.sin(phase_of(freq * ratio, n)) * perc(n, 0.002, decay * d)
    return out / 1.8


def pluck(freq: float, seconds: float, rng: np.random.Generator, damping=0.996, brightness=0.5) -> np.ndarray:
    """Karplus-Strong string."""
    n = int(seconds * RATE)
    period = max(2, int(RATE / freq))
    buf = rng.uniform(-1, 1, period)
    buf = lowpass(buf, 1000 + 9000 * brightness) if period > 20 else buf
    out = np.zeros(n)
    for i in range(n):
        v = buf[i % period]
        out[i] = v
        buf[i % period] = damping * 0.5 * (v + buf[(i + 1) % period])
    return out


# MARK: filters

def _sos(kind: str, cutoff, order=2):
    nyq = RATE / 2
    if isinstance(cutoff, (list, tuple)):
        wn = [min(max(c / nyq, 1e-4), 0.999) for c in cutoff]
    else:
        wn = min(max(cutoff / nyq, 1e-4), 0.999)
    return signal.butter(order, wn, btype=kind, output="sos")


def lowpass(x, cutoff, order=2):
    return signal.sosfilt(_sos("lowpass", cutoff, order), x)


def highpass(x, cutoff, order=2):
    return signal.sosfilt(_sos("highpass", cutoff, order), x)


def bandpass(x, low, high, order=2):
    return signal.sosfilt(_sos("bandpass", [low, high], order), x)


def sweep_filter(x, f0: float, f1: float, kind="lowpass", q=0.9, blocks=64):
    """A filter whose cutoff moves from f0 to f1 over the sound (state-variable, block-wise)."""
    out = np.zeros_like(x)
    n = len(x)
    size = max(1, n // blocks)
    low = band = 0.0
    for start in range(0, n, size):
        frac = start / max(1, n - 1)
        fc = f0 * (f1 / f0) ** frac
        f = 2 * np.sin(np.pi * min(fc, RATE / 6) / RATE)
        damp = 1 / max(q, 0.5)
        for i in range(start, min(n, start + size)):
            high = x[i] - low - damp * band
            band += f * high
            low += f * band
            out[i] = low if kind == "lowpass" else (band if kind == "bandpass" else high)
    return out


# MARK: effects

def reverb(x, wet=0.25, size=1.0, tail=1.2):
    """Small Schroeder hall: soft tails help effects sit inside background music instead of on top of it."""
    pad = np.concatenate([x, np.zeros(int(tail * RATE))])
    combs = [int(d * size) for d in (1557, 1617, 1491, 1422, 1277, 1356)]
    feedback = 0.80
    wet_sig = np.zeros_like(pad)
    for d in combs:
        y = np.zeros_like(pad)
        b = np.zeros(d + 1)
        b[0] = 1
        a = np.zeros(d + 1)
        a[0] = 1
        a[d] = -feedback
        y = signal.lfilter(b, a, pad)
        wet_sig += y
    wet_sig /= len(combs)
    for d, g in ((225, 0.5), (556, 0.5), (441, 0.5)):
        b = np.zeros(d + 1)
        b[0] = -g
        b[d] = 1
        a = np.zeros(d + 1)
        a[0] = 1
        a[d] = -g
        wet_sig = signal.lfilter(b, a, wet_sig)
    wet_sig = lowpass(wet_sig, 6000)
    return (1 - wet) * pad + wet * wet_sig * 1.4


def tremolo(x, rate=6.0, depth=0.5):
    t = np.arange(len(x)) / RATE
    return x * (1 - depth / 2 + depth / 2 * np.sin(2 * np.pi * rate * t))


def soft_clip(x, drive=1.5):
    return np.tanh(x * drive) / np.tanh(drive)


def place(track: np.ndarray, sound: np.ndarray, at: float, gain=1.0) -> np.ndarray:
    """Mixes `sound` into `track` starting at `at` seconds, growing the track when needed."""
    start = int(at * RATE)
    end = start + len(sound)
    if end > len(track):
        track = np.concatenate([track, np.zeros(end - len(track))])
    track[start:end] += sound * gain
    return track


def mix(*layers) -> np.ndarray:
    n = max(len(l) for l in layers)
    out = np.zeros(n)
    for l in layers:
        out[:len(l)] += l
    return out


# MARK: mastering

TARGET_RMS_DB = -21.0   # Gentle: effects sit with background music, not over it.
PEAK_CEILING_DB = -3.0
FADE_OUT = 0.04


def loop_wrap(x: np.ndarray, seconds: float) -> np.ndarray:
    """Folds everything past `seconds` back onto the start, so the loop joins without a gap or a click."""
    n = int(seconds * RATE)
    out = np.zeros(n)
    for start in range(0, len(x), n):
        part = x[start:start + n]
        out[:len(part)] += part
    return out


def master_loop(x: np.ndarray, rms_db: float = -24.0) -> np.ndarray:
    """Levels a music bed. Quieter than effects, no trimming or fades, so it loops seamlessly."""
    x = lowpass(highpass(x, 35), 11000, 1)
    x = x - np.mean(x)
    rms = np.sqrt(np.mean(x ** 2)) or 1e-9
    x = x * (10 ** (rms_db / 20) / rms)
    ceiling = 10 ** (PEAK_CEILING_DB / 20)
    if np.max(np.abs(x)) > ceiling:
        x = np.tanh(x / ceiling) * ceiling
    return x


def master(x: np.ndarray, rms_db: float = TARGET_RMS_DB) -> np.ndarray:
    """Removes DC and rumble, levels every effect to the same loudness, keeps peaks under the ceiling,
    trims trailing silence and fades the ends so nothing clicks."""
    x = highpass(x, 35)
    # A gentle top-end roll-off keeps effects warm, so they sit inside music rather than hissing over it.
    x = lowpass(x, 11000, 1)
    x = x - np.mean(x)
    # Trim trailing near-silence.
    above = np.nonzero(np.abs(x) > 10 ** (-60 / 20) * max(1e-9, np.max(np.abs(x))))[0]
    if len(above):
        x = x[: min(len(x), above[-1] + int(0.05 * RATE))]
    rms = np.sqrt(np.mean(x ** 2)) or 1e-9
    x = x * (10 ** (rms_db / 20) / rms)
    ceiling = 10 ** (PEAK_CEILING_DB / 20)
    peak = np.max(np.abs(x))
    if peak > ceiling:
        # Soft-knee limit rather than turning the whole sound down.
        x = np.tanh(x / ceiling) * ceiling
    fade = int(FADE_OUT * RATE)
    x[-fade:] *= np.linspace(1, 0, fade)
    x[: int(0.002 * RATE)] *= np.linspace(0, 1, int(0.002 * RATE))
    return x
