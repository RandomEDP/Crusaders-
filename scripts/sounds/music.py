"""Built-in background music beds: seamless loops the DM can use before importing their own music.

Each one is written note by note here, so they are original works of the project.
"""

from __future__ import annotations

import numpy as np

from catalog import sound
from synth import (RATE, adsr, bandpass, bell, fm, glide, highpass, loop_wrap, lowpass, noise, perc, pink, place,
                   mix, pluck, reverb, saw, sine, swell, t_axis, tremolo)

LENGTH = 48.0


def note(name: str) -> float:
    names = {"C": -9, "C#": -8, "D": -7, "D#": -6, "E": -5, "F": -4, "F#": -3, "G": -2, "G#": -1, "A": 0, "A#": 1, "B": 2}
    pitch, octave = name[:-1], int(name[-1])
    return 440.0 * 2 ** ((names[pitch] + 12 * (octave - 4)) / 12)


def pad(freqs, seconds, rng, cutoff=900, detune=0.004):
    n = int(seconds * RATE)
    out = np.zeros(n)
    for f in freqs:
        for d in (-detune, detune):
            wobble = f * (1 + d) * (1 + 0.002 * np.sin(2 * np.pi * rng.uniform(0.05, 0.2) * t_axis(seconds)))
            out += saw(wobble, seconds, 10)
    return lowpass(out / (2 * len(freqs)), cutoff)


def drone_track(chords, bar_seconds, rng, cutoff=800):
    track = np.zeros(int(LENGTH * RATE))
    for i, chord in enumerate(chords):
        seg = pad([note(c) for c in chord], bar_seconds * 1.3, rng, cutoff)
        seg *= adsr(len(seg), bar_seconds * 0.3, 0.1, 1.0, bar_seconds * 0.35)
        track = place(track, seg, i * bar_seconds)
    return track


@sound("music-tavern", "Tavern", "Music beds", loops=True)
def tavern(rng):
    beat = 60 / 96
    bar = beat * 4
    progression = [["D3", "A3", "F4"], ["C3", "G3", "E4"], ["A#2", "F3", "D4"], ["C3", "G3", "E4"]]
    chords = [progression[i % 4] for i in range(int(LENGTH / bar))]
    track = drone_track(chords, bar, rng, 700) * 0.6
    scale = ["D4", "E4", "F4", "G4", "A4", "C5", "D5"]
    for b, chord in enumerate(chords):
        root = note(chord[0]) * 2
        pattern = [root, note(chord[1]) * 2, note(chord[2]), note(chord[1]) * 2]
        for k in range(8):
            f = pattern[k % 4]
            track = place(track, pluck(f, 1.0, rng, 0.995, 0.35), b * bar + k * beat / 2, 0.45 if k % 2 == 0 else 0.3)
        # A little tune on top every other bar.
        if b % 2 == 1:
            for k in range(3):
                f = note(scale[rng.integers(0, len(scale))])
                track = place(track, pluck(f, 1.2, rng, 0.996, 0.5), b * bar + (k * 1.5 + 0.5) * beat, 0.35)
    murmur = bandpass(pink(LENGTH, rng), 200, 1200) * 0.06
    return loop_wrap(reverb(track, 0.3, 1.1, 2.0), LENGTH) + murmur


@sound("music-dungeon", "Dungeon", "Music beds", loops=True)
def dungeon(rng):
    bar = 6.0
    chords = [["D2", "A2", "D3"], ["D2", "A2", "D#3"], ["C2", "G2", "D3"], ["D2", "A2", "D3"]] * 2
    track = drone_track(chords, bar, rng, 400) * 0.9
    wind = lowpass(pink(LENGTH, rng), 500) * (0.5 + 0.5 * np.sin(2 * np.pi * t_axis(LENGTH) / 12)) * 0.4
    track = mix(track, wind)
    for _ in range(14):
        f = rng.uniform(1200, 2400)
        drip = sine(glide(f, f * 1.6, 0.05), 0.05) * perc(int(0.05 * RATE), 0.002, 0.05)
        track = place(track, drip, rng.uniform(0, LENGTH - 1), rng.uniform(0.15, 0.3))
    for t in range(0, int(LENGTH), 12):
        track = place(track, bell(note("D3"), 6.0, 3.0, 0.4) * 0.25, t + 3)
    return loop_wrap(reverb(track, 0.45, 1.3, 3.0), LENGTH)


@sound("music-forest", "Forest", "Music beds", loops=True)
def forest(rng):
    bar = 8.0
    chords = [["G2", "D3", "B3"], ["E2", "B2", "G3"], ["C3", "G3", "E4"], ["D3", "A3", "F#4"]] * 2
    track = drone_track(chords, bar, rng, 900) * 0.45
    breeze = bandpass(pink(LENGTH, rng), 400, 3000) * (0.6 + 0.4 * np.sin(2 * np.pi * t_axis(LENGTH) / 16)) * 0.25
    track = mix(track, breeze)
    for _ in range(26):
        f = rng.uniform(2500, 4200)
        length = rng.uniform(0.08, 0.16)
        chirp = fm(glide(f, f * rng.uniform(1.1, 1.4), length), 2.0, 0.6, length) * perc(int(length * RATE), 0.005, length)
        at = rng.uniform(0, LENGTH - 1)
        for k in range(rng.integers(1, 4)):
            track = place(track, chirp, at + k * length * 1.3, rng.uniform(0.06, 0.14))
    return loop_wrap(reverb(track, 0.35, 1.2, 2.5), LENGTH)


@sound("music-battle", "Battle", "Music beds", loops=True)
def battle(rng):
    beat = 60 / 132
    bar = beat * 4
    bars = int(round(LENGTH / bar))
    length = bars * bar
    track = np.zeros(int(length * RATE))

    def drum(freq, decay, gain, at):
        n = int((decay + 0.05) * RATE)
        body = sine(glide(freq * 2.2, freq, decay + 0.05), decay + 0.05) * perc(n, 0.002, decay)
        hit = lowpass(noise(decay + 0.05, rng), 1800) * perc(n, 0.001, 0.04) * 0.5
        return place(track, (body + hit) * gain, at)

    pattern = [(0, 1.0), (1.5, 0.6), (2, 0.85), (3, 0.6), (3.5, 0.5)]
    for b in range(bars):
        for pos, gain in pattern:
            track = drum(55, 0.5, gain, b * bar + pos * beat)
        for k in range(8):
            track = drum(180, 0.12, 0.25, b * bar + k * beat / 2)
    stabs = [["D2", "A2", "D3"], ["D2", "A2", "D3"], ["A#1", "F2", "A#2"], ["C2", "G2", "C3"]]
    for b in range(bars):
        chord = stabs[b % 4]
        seg = pad([note(c) for c in chord], bar, rng, 1100, 0.006) * adsr(int(bar * RATE), 0.05, 0.4, 0.55, 0.4)
        track = place(track, seg * 1.1, b * bar)
    return loop_wrap(reverb(track, 0.2, 1.0, 1.5), length)
