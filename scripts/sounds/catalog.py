"""Every built-in Crusaders sound effect, as code.

Names are the file names in Crusaders/Resources/Sounds and the keys the app matches against
(see CrusadersKit SoundBoard):

- `spell-<srd-id>`     a spell's own sound, e.g. spell-ray-of-frost
- `attack-<slug>`      a weapon or attack's own sound, e.g. attack-dagger
- `ability-<slug>`     a limited-use ability's own sound, e.g. ability-breath-weapon
- `damage-<type>`      fallback by damage type, e.g. damage-cold
- `school-<school>`    fallback for spells without damage, by school
- `generic-<kind>`     last fallback: generic-spell, generic-attack, generic-ability, generic-healing
- `stinger-<outcome>`  layered on top for stinger-critical and stinger-fumble
- `music-<mood>`       built-in background music beds that loop (music.py)
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Callable

import numpy as np

from synth import (RATE, adsr, bandpass, bell, fm, glide, highpass, lowpass, mix, noise, perc, phase_of, pink,
                   place, pluck, reverb, saw, silence, sine, soft_clip, square, swell, sweep_filter, t_axis,
                   tremolo)


@dataclass(frozen=True)
class SoundDef:
    name: str
    title: str
    group: str
    make: Callable[[np.random.Generator], np.ndarray]
    character: str | None = None
    loops: bool = False


CATALOG: list[SoundDef] = []


def sound(name: str, title: str, group: str, character: str | None = None, loops: bool = False):
    def register(fn):
        CATALOG.append(SoundDef(name, title, group, fn, character, loops))
        return fn
    return register


OMINAKNA = "Ominakna Thirke"

# MARK: building blocks shared by several sounds


def whoosh(seconds, rng, f0=400, f1=2500, q=1.4, peak=0.6):
    n = int(seconds * RATE)
    return sweep_filter(pink(seconds, rng), f0, f1, "bandpass", q) * swell(n, peak) * 2.2


def thud(freq=90, seconds=0.35, click=0.3, rng=None):
    n = int(seconds * RATE)
    body = sine(glide(freq * 1.8, freq, seconds), seconds) * perc(n, 0.002, seconds * 0.8)
    out = body
    if rng is not None and click:
        c = lowpass(noise(seconds, rng), 3000) * perc(n, 0.001, 0.03) * click
        out = out + c
    return out


def shimmer(seconds, rng, base=1800, count=14, spread=1.0, decay=0.5):
    track = silence(seconds)
    for _ in range(count):
        f = base * 2 ** rng.uniform(0, 1.5 * spread)
        at = rng.uniform(0, seconds * 0.7)
        track = place(track, bell(f, decay * 1.4, decay=decay, brightness=0.6), at, rng.uniform(0.15, 0.35))
    return track[: int(seconds * RATE)]


def crackle(seconds, rng, density=60, tone=3500):
    n = int(seconds * RATE)
    out = np.zeros(n)
    for _ in range(int(density * seconds)):
        i = rng.integers(0, max(1, n - 400))
        length = rng.integers(40, 300)
        out[i:i + length] += rng.uniform(-1, 1, length) * np.exp(-np.arange(length) / (length / 4)) * rng.uniform(0.3, 1)
    return bandpass(out, tone * 0.4, min(tone * 2.5, 18000))


def fire_roar(seconds, rng, brightness=1.0):
    n = int(seconds * RATE)
    body = lowpass(pink(seconds, rng), 900 * brightness) * 2.5
    flutter = 1 + 0.4 * lowpass(noise(seconds, rng), 12) * 20
    return (body * flutter + crackle(seconds, rng, 50) * 0.5) * swell(n, 0.25, 1.2)


def sizzle(seconds, rng):
    n = int(seconds * RATE)
    hiss = bandpass(noise(seconds, rng), 3000, 8000) * (0.6 + 0.4 * np.abs(lowpass(noise(seconds, rng), 25) * 15))
    return hiss * adsr(n, 0.05, 0.2, 0.6, seconds * 0.5) * 0.5


def bubbles(seconds, rng, count=18, low=300, high=900):
    track = silence(seconds)
    for _ in range(count):
        f0 = rng.uniform(low, high)
        d = rng.uniform(0.04, 0.09)
        b = sine(glide(f0, f0 * 2.2, d), d) * perc(int(d * RATE), 0.004, d)
        track = place(track, b, rng.uniform(0, seconds - d), rng.uniform(0.3, 0.8))
    return track


def chord(freqs, seconds, wave=sine, env=None):
    n = int(seconds * RATE)
    out = sum(wave(f, seconds) for f in freqs) / len(freqs)
    return out * (env if env is not None else adsr(n, 0.05, 0.2, 0.7, seconds * 0.4))


def zap(f0, f1, seconds, rng=None):
    n = int(seconds * RATE)
    return fm(glide(f0, f1, seconds), 1.5, 2.0, seconds) * perc(n, 0.005, seconds)


def swish(seconds, rng, f0=900, f1=5000):
    return whoosh(seconds, rng, f0, f1, 2.5, 0.55)


def metal_tick(freq=3200, seconds=0.25):
    return bell(freq, seconds, decay=0.12, brightness=1.4) * 0.6


def growl(seconds, rng, pitch=70):
    n = int(seconds * RATE)
    wobble = pitch * (1 + 0.15 * np.sin(2 * np.pi * 7 * t_axis(seconds)) + 0.05 * lowpass(noise(seconds, rng), 30) * 20)
    voice = saw(wobble, seconds, 30)
    voice = bandpass(voice, 150, 1400) * (1 + 0.5 * np.sin(2 * np.pi * 23 * t_axis(seconds)))
    breath = bandpass(pink(seconds, rng), 300, 2500)
    return soft_clip((voice * 1.5 + breath) * swell(n, 0.3, 1.3), 2.0)


# MARK: Ominakna Thirke's spells


@sound("spell-acid-splash", "Acid Splash", "Spells", OMINAKNA)
def acid_splash(rng):
    lob = whoosh(0.35, rng, 300, 1200) * 0.6
    splat = lowpass(noise(0.3, rng), 2500) * perc(int(0.3 * RATE), 0.002, 0.15) * 1.2
    track = place(lob, splat, 0.3)
    track = place(track, bubbles(1.0, rng, 22), 0.32, 0.8)
    track = place(track, sizzle(1.1, rng), 0.35, 0.7)
    return reverb(track, 0.2)


@sound("spell-mage-hand", "Mage Hand", "Spells", OMINAKNA)
def mage_hand(rng):
    air = whoosh(1.1, rng, 250, 900, 1.2, 0.4) * 0.8
    tone = chord([523.25, 659.25, 783.99], 1.1, lambda f, s: sine(f * (1 + 0.004 * np.sin(2 * np.pi * 5 * t_axis(s))), s),
                 swell(int(1.1 * RATE), 0.35)) * 0.35
    grab = bell(1046.5, 0.6, 0.4, 0.5) * 0.3
    return reverb(place(mix(air, tone), grab, 0.5), 0.35, 1.1)


@sound("spell-minor-illusion", "Minor Illusion", "Spells", OMINAKNA)
def minor_illusion(rng):
    s = 1.6
    n = int(s * RATE)
    layers = [sine(f * (1 + 0.006 * np.sin(2 * np.pi * (0.7 + i * 0.3) * t_axis(s) + i)), s)
              for i, f in enumerate([440, 554.37, 659.25, 880 * 1.003])]
    pad = tremolo(sum(layers) / 4, 9, 0.6) * swell(n, 0.45)
    return reverb(mix(pad * 0.7, shimmer(s, rng, 2200, 10) * 0.6), 0.45, 1.2, 1.5)


@sound("spell-ray-of-frost", "Ray of Frost", "Spells", OMINAKNA)
def ray_of_frost(rng):
    s = 1.0
    n = int(s * RATE)
    beam = fm(glide(2600, 900, s), 2.01, 1.5, s) * adsr(n, 0.02, 0.2, 0.6, 0.4) * 0.5
    hiss = bandpass(noise(s, rng), 4000, 9000) * swell(n, 0.2) * 0.3
    frost = shimmer(1.4, rng, 2500, 16, 0.8, 0.35)
    return reverb(place(mix(beam, hiss), frost, 0.35, 0.9), 0.3, 0.9)


@sound("spell-elementalism", "Elementalism", "Spells", OMINAKNA)
def elementalism(rng):
    air = whoosh(0.35, rng, 600, 3000) * 0.7
    fire = crackle(0.35, rng, 120) * swell(int(0.35 * RATE), 0.3) * 0.9
    drop = sine(glide(500, 1400, 0.12), 0.12) * perc(int(0.12 * RATE), 0.003, 0.1)
    earth = thud(55, 0.4, 0.2, rng) * 1.2
    track = silence(1.4)
    for i, part in enumerate([air, fire, drop, earth]):
        track = place(track, part, i * 0.27)
    return reverb(track, 0.25)


@sound("spell-sleep", "Sleep", "Spells", OMINAKNA)
def sleep(rng):
    notes = [783.99, 659.25, 587.33, 523.25, 392.0]
    track = silence(2.2)
    for i, f in enumerate(notes):
        d = 0.9
        tone = sine(f * (1 + 0.005 * np.sin(2 * np.pi * 4.5 * t_axis(d))), d) * adsr(int(d * RATE), 0.08, 0.3, 0.4, 0.5)
        track = place(track, tone, i * 0.28, 0.5 - i * 0.05)
    hush = lowpass(pink(2.2, rng), 700) * swell(int(2.2 * RATE), 0.6) * 0.25
    return reverb(mix(track, hush), 0.45, 1.3, 1.6)


@sound("spell-charm-person", "Charm Person", "Spells", OMINAKNA)
def charm_person(rng):
    notes = [523.25, 659.25, 783.99, 1046.5, 1318.5]
    track = silence(1.8)
    for i, f in enumerate(notes):
        track = place(track, pluck(f, 1.2, rng, 0.997, 0.4), i * 0.09, 0.6)
    glow = chord([1046.5, 1318.5], 1.5, sine, swell(int(1.5 * RATE), 0.5)) * 0.15
    return reverb(place(track, glow, 0.3), 0.35, 1.0, 1.4)


@sound("spell-ice-knife", "Ice Knife", "Spells", OMINAKNA)
def ice_knife(rng):
    throw = swish(0.3, rng, 1500, 7000) * 0.7
    crack = bandpass(noise(0.15, rng), 2000, 8000) * perc(int(0.15 * RATE), 0.001, 0.05) * 1.5
    shatter = shimmer(1.2, rng, 3000, 30, 1.0, 0.25)
    body = thud(180, 0.3, 0, None) * 0.4
    track = place(throw, crack, 0.25)
    track = place(track, body, 0.25)
    return reverb(place(track, shatter, 0.27, 1.0), 0.25)


@sound("spell-magic-missile", "Magic Missile", "Spells", OMINAKNA)
def magic_missile(rng):
    track = silence(1.3)
    for i, pitch in enumerate([880, 988, 1108.7]):
        dart = fm(glide(pitch * 0.6, pitch * 1.6, 0.22), 1.0, 3.0, 0.22) * adsr(int(0.22 * RATE), 0.01, 0.05, 0.8, 0.06) * 0.5
        hit = mix(bell(pitch * 2, 0.4, 0.2, 0.8) * 0.4, thud(140, 0.2, 0.2, rng) * 0.5)
        track = place(track, dart, i * 0.17)
        track = place(track, hit, i * 0.17 + 0.2)
    return reverb(track, 0.25)


@sound("spell-ray-of-sickness", "Ray of Sickness", "Spells", OMINAKNA)
def ray_of_sickness(rng):
    s = 1.4
    n = int(s * RATE)
    bend = 160 * (1 + 0.12 * np.sin(2 * np.pi * 3.3 * t_axis(s))) * np.linspace(1.2, 0.8, n)
    sick = sweep_filter(saw(bend, s) + saw(bend * 1.013, s), 1800, 300, "lowpass", 3.0) * swell(n, 0.4) * 0.8
    gurgle = bubbles(s, rng, 14, 120, 300) * 0.6
    return reverb(mix(sick, gurgle), 0.3)


@sound("spell-false-life", "False Life", "Spells", OMINAKNA)
def false_life(rng):
    track = silence(1.8)
    for i in range(3):
        track = place(track, thud(60, 0.25, 0.1, rng), i * 0.5, 1.0)
        track = place(track, thud(55, 0.25, 0.1, rng), i * 0.5 + 0.16, 0.7)
    s = 1.8
    pad = chord([110, 164.8, 220], s, lambda f, d: saw(glide(f * 0.9, f, d), d, 10),
                swell(int(s * RATE), 0.8, 2)) * 0.35
    return reverb(mix(track, lowpass(pad, 900)), 0.3, 1.1)


@sound("spell-chromatic-orb", "Chromatic Orb", "Spells", OMINAKNA)
def chromatic_orb(rng):
    s = 0.8
    n = int(s * RATE)
    orb = sum(sine(glide(f, f * 1.5, s), s) / (k + 1) for k, f in enumerate([220, 330, 495, 742]))
    orb = tremolo(orb, 14, 0.4) * swell(n, 0.9, 1.5) * 0.6
    launch = whoosh(0.35, rng, 500, 4000) * 0.6
    burst = mix(thud(80, 0.6, 0.4, rng), shimmer(0.9, rng, 1500, 12) * 0.7)
    track = place(orb, launch, 0.75)
    return reverb(place(track, burst, 1.05), 0.28)


@sound("spell-command", "Command", "Spells", OMINAKNA)
def command(rng):
    s = 1.0
    n = int(s * RATE)
    voice = saw(glide(98, 92, s), s, 40)
    formant = bandpass(voice, 500, 900) * 1.4 + bandpass(voice, 1000, 1300)
    stab = (formant + chord([98, 146.8, 196], s, lambda f, d: saw(f, d, 12)) * 0.6) * adsr(n, 0.02, 0.25, 0.5, 0.5)
    return reverb(mix(soft_clip(stab * 0.8, 1.6), thud(50, 0.5, 0.3, rng) * 0.8), 0.35, 1.3, 1.5)


@sound("spell-dragons-breath", "Dragon's Breath", "Spells", OMINAKNA)
def dragons_breath(rng):
    roar = growl(0.9, rng, 65) * 0.9
    blast = fire_roar(1.4, rng, 1.6)
    return reverb(place(roar, blast, 0.45, 1.0), 0.25)


@sound("spell-alter-self", "Alter Self", "Spells", OMINAKNA)
def alter_self(rng):
    s = 1.5
    n = int(s * RATE)
    morph = saw(glide(110, 220, s) * (1 + 0.03 * np.sin(2 * np.pi * 5 * t_axis(s))), s, 20)
    morph = sweep_filter(morph, 300, 3000, "bandpass", 4.0) * swell(n, 0.6) * 0.7
    bones = crackle(s, rng, 25, 1200) * 0.5
    return reverb(mix(morph, bones), 0.3)


# MARK: Ominakna Thirke's attacks


@sound("attack-dagger", "Dagger", "Attacks", OMINAKNA)
def dagger(rng):
    return reverb(place(swish(0.22, rng, 1500, 7000), metal_tick(3500, 0.3), 0.15, 0.7), 0.15, 0.7, 0.6)


@sound("attack-spear", "Spear", "Attacks", OMINAKNA)
def spear(rng):
    thrust = whoosh(0.4, rng, 300, 2500, 1.8, 0.75)
    return reverb(place(thrust, thud(120, 0.3, 0.6, rng) * 0.9, 0.33), 0.15, 0.8, 0.6)


@sound("attack-whip", "Whip", "Attacks", OMINAKNA)
def whip(rng):
    swing = whoosh(0.45, rng, 300, 4000, 2, 0.85) * 0.8
    snap = bandpass(noise(0.08, rng), 1500, 7000) * perc(int(0.08 * RATE), 0.0005, 0.02) * 2.5
    return reverb(place(swing, snap, 0.42), 0.2, 0.8, 0.7)


@sound("attack-unarmed-strike", "Unarmed Strike", "Attacks", OMINAKNA)
def unarmed(rng):
    return reverb(place(swish(0.18, rng, 500, 2500) * 0.6, thud(85, 0.3, 0.8, rng) * 1.2, 0.14), 0.12, 0.7, 0.5)


# MARK: Ominakna Thirke's abilities


@sound("ability-breath-weapon-acid", "Breath Weapon (acid)", "Abilities", OMINAKNA)
def breath_weapon(rng):
    inhale = whoosh(0.5, rng, 2500, 400, 1.2, 0.85) * 0.6
    roar = growl(1.0, rng, 60)
    spray = mix(sizzle(1.4, rng) * 1.4, bubbles(1.4, rng, 25) * 0.6,
                lowpass(pink(1.4, rng), 2500) * swell(int(1.4 * RATE), 0.15) * 1.2)
    track = place(inhale, roar, 0.45, 0.9)
    return reverb(place(track, spray, 0.65), 0.25)


@sound("ability-sorcery-points", "Sorcery Points", "Abilities", OMINAKNA)
def sorcery_points(rng):
    track = silence(1.3)
    for i, f in enumerate([659.25, 783.99, 987.77, 1174.66, 1318.5, 1567.98]):
        track = place(track, bell(f, 0.8, 0.5, 0.7), i * 0.07, 0.5)
    return reverb(mix(track, shimmer(1.3, rng, 2500, 8) * 0.5), 0.35, 1.0, 1.2)


@sound("ability-innate-sorcery", "Innate Sorcery", "Abilities", OMINAKNA)
def innate_sorcery(rng):
    s = 1.6
    n = int(s * RATE)
    surge = chord([130.8, 196, 261.6, 392], s, lambda f, d: saw(glide(f * 0.5, f, d), d, 16), swell(n, 0.75, 1.8))
    surge = sweep_filter(surge, 200, 5000, "lowpass", 1.5) * 0.6
    return reverb(mix(surge, place(silence(s), shimmer(0.9, rng, 2000, 14), 0.8, 0.7)), 0.3)


@sound("ability-draconic-flight", "Draconic Flight", "Abilities", OMINAKNA)
def draconic_flight(rng):
    track = silence(1.8)
    for i in range(4):
        flap = lowpass(pink(0.35, rng), 700) * swell(int(0.35 * RATE), 0.3) * 2.0
        track = place(track, flap, i * 0.38, 1.0 - i * 0.1)
    lift = whoosh(1.8, rng, 200, 1500, 1.0, 0.7) * 0.5
    return reverb(mix(track, lift), 0.2)


# MARK: outcomes, layered on top


@sound("stinger-critical", "Critical hit", "Outcomes")
def critical(rng):
    hit = chord([523.25, 659.25, 783.99, 1046.5], 1.2, lambda f, d: bell(f, d, 0.9, 0.8))
    return reverb(mix(hit * 0.8, shimmer(1.2, rng, 2000, 12) * 0.6), 0.35)


@sound("stinger-fumble", "Natural 1", "Outcomes")
def fumble(rng):
    track = silence(1.2)
    for i, f in enumerate([392, 369.99, 349.23, 329.63]):
        track = place(track, pluck(f, 0.6, rng, 0.993, 0.3), i * 0.16, 0.6)
    return reverb(track, 0.25)


# MARK: fallbacks by damage type


@sound("damage-acid", "Acid", "Damage types")
def d_acid(rng):
    return reverb(mix(sizzle(1.0, rng) * 1.2, bubbles(1.0, rng, 16)), 0.2)


@sound("damage-bludgeoning", "Bludgeoning", "Damage types")
def d_bludgeoning(rng):
    return reverb(place(whoosh(0.3, rng, 200, 900) * 0.6, thud(70, 0.45, 0.9, rng) * 1.3, 0.25), 0.15)


@sound("damage-cold", "Cold", "Damage types")
def d_cold(rng):
    s = 1.0
    wind = bandpass(pink(s, rng), 2500, 7000) * swell(int(s * RATE), 0.3) * 0.8
    return reverb(mix(wind, shimmer(s, rng, 2600, 12, 0.8, 0.3)), 0.3)


@sound("damage-fire", "Fire", "Damage types")
def d_fire(rng):
    return reverb(fire_roar(1.1, rng, 1.3), 0.2)


@sound("damage-force", "Force", "Damage types")
def d_force(rng):
    s = 0.7
    pulse = sine(glide(300, 60, s), s) * perc(int(s * RATE), 0.005, 0.5)
    ring = fm(220, 1.41, 3, s) * perc(int(s * RATE), 0.005, 0.4) * 0.4
    return reverb(mix(pulse, ring), 0.3)


@sound("damage-lightning", "Lightning", "Damage types")
def d_lightning(rng):
    s = 0.9
    n = int(s * RATE)
    buzz = square(glide(60, 45, s), s) * (lowpass(noise(s, rng), 40) * 15 > 0.0) * perc(n, 0.002, 0.6) * 0.5
    zapp = crackle(s, rng, 200, 4000) * perc(n, 0.001, 0.5) * 1.5
    boom = thud(45, 0.6, 0.2, rng)
    return reverb(place(mix(buzz, zapp), boom, 0.08, 0.8), 0.3)


@sound("damage-necrotic", "Necrotic", "Damage types")
def d_necrotic(rng):
    s = 1.3
    n = int(s * RATE)
    low = saw(glide(70, 50, s), s, 12) * swell(n, 0.5)
    whisper = bandpass(pink(s, rng), 1500, 4000) * tremolo(np.ones(n), 11, 0.8) * swell(n, 0.4) * 0.6
    return reverb(mix(lowpass(low, 400), whisper), 0.4, 1.2)


@sound("damage-piercing", "Piercing", "Damage types")
def d_piercing(rng):
    return reverb(place(swish(0.25, rng, 1200, 6000), thud(160, 0.2, 0.7, rng) * 0.8, 0.2), 0.12)


@sound("damage-poison", "Poison", "Damage types")
def d_poison(rng):
    s = 1.0
    gas = bandpass(pink(s, rng), 600, 2000) * swell(int(s * RATE), 0.3) * 1.2
    return reverb(mix(gas, bubbles(s, rng, 10, 150, 350)), 0.25)


@sound("damage-psychic", "Psychic", "Damage types")
def d_psychic(rng):
    s = 1.2
    n = int(s * RATE)
    warble = fm(glide(400, 600, s), 1.5 + 0.5 * np.sin(2 * np.pi * 2 * t_axis(s)), 4 * swell(n, 0.5), s)
    return reverb(warble * swell(n, 0.4) * 0.6, 0.45, 1.2)


@sound("damage-radiant", "Radiant", "Damage types")
def d_radiant(rng):
    s = 1.3
    choir = chord([523.25, 659.25, 783.99, 1046.5], s,
                  lambda f, d: bandpass(saw(f * (1 + 0.004 * np.sin(2 * np.pi * 5 * t_axis(d))), d, 10), 400, 3000),
                  swell(int(s * RATE), 0.35))
    return reverb(mix(choir * 1.2, shimmer(s, rng, 2500, 8) * 0.4), 0.45, 1.2)


@sound("damage-slashing", "Slashing", "Damage types")
def d_slashing(rng):
    return reverb(place(swish(0.3, rng, 800, 6000), mix(metal_tick(2800, 0.35) * 0.8, thud(200, 0.15, 0.5, rng) * 0.4), 0.22), 0.15)


@sound("damage-thunder", "Thunder", "Damage types")
def d_thunder(rng):
    s = 1.6
    n = int(s * RATE)
    rumble = lowpass(pink(s, rng), 250) * perc(n, 0.01, 1.4) * 3.0
    return reverb(mix(rumble, thud(40, 0.8, 0.6, rng)), 0.3, 1.3)


# Crusaders' own damage types (Spino's house rules). Each has its own sound, not a borrowed 5e one.


@sound("damage-aqua", "Aqua", "Damage types")
def d_aqua(rng):
    """A wave: a rising rush of surf that crashes, then drips and bubbles."""
    s = 1.3
    n = int(s * RATE)
    surf = sweep_filter(pink(s, rng), 300, 2200, "lowpass", 0.8) * swell(n, 0.35, 1.6) * 2.0
    crash = bandpass(noise(0.6, rng), 800, 5000) * perc(int(0.6 * RATE), 0.01, 0.5) * 0.6
    track = place(surf, crash, 0.42)
    track = place(track, bubbles(0.8, rng, 14, 400, 1100) * 0.7, 0.5)
    return reverb(track, 0.3)


@sound("damage-botanic", "Botanic", "Damage types")
def d_botanic(rng):
    """Vines: creaking wood, a rustle of leaves and a whip-crack of a lashing tendril."""
    s = 1.1
    n = int(s * RATE)
    creak = saw(glide(95, 140, s) * (1 + 0.04 * np.sin(2 * np.pi * 9 * t_axis(s))), s, 18)
    creak = bandpass(creak, 300, 1800) * swell(n, 0.5) * 0.5
    leaves = crackle(s, rng, 140, 2500) * swell(n, 0.3) * 0.9
    lash = swish(0.22, rng, 1500, 7000)
    track = place(mix(creak, leaves), lash, 0.55, 1.1)
    track = place(track, thud(180, 0.15, 0.8, rng) * 0.5, 0.74)
    return reverb(track, 0.2)


@sound("damage-demonic", "Demonic", "Damage types")
def d_demonic(rng):
    """Hellish: a low snarl over a dissonant tritone drone and a burst of flame."""
    s = 1.4
    n = int(s * RATE)
    drone = (saw(glide(55, 49, s), s, 16) + saw(glide(77.78, 69.3, s), s, 16)) * 0.5
    drone = lowpass(drone, 700) * swell(n, 0.45)
    snarl = growl(0.9, rng, 58) * 0.7
    flare = fire_roar(0.6, rng, 0.8) * 0.6
    return reverb(soft_clip(place(place(drone, snarl, 0.15), flare, 0.35), 1.6), 0.35, 1.2)


@sound("damage-divine", "Divine", "Damage types")
def d_divine(rng):
    """Holy: a struck temple bell over a bright open fifth, with a high halo."""
    s = 1.6
    n = int(s * RATE)
    toll = bell(392, s, decay=1.4, brightness=0.8) * 1.2
    fifth = chord([392, 587.33, 783.99], s, lambda f, d: sine(f * (1 + 0.003 * np.sin(2 * np.pi * 4 * t_axis(d))), d),
                  swell(n, 0.25)) * 0.6
    halo = sine(1567.98, s) * swell(n, 0.5) * 0.12
    return reverb(mix(toll, fifth, halo, shimmer(s, rng, 3000, 6, 0.6, 0.4) * 0.3), 0.45, 1.3)


@sound("damage-rock", "Rock", "Damage types")
def d_rock(rng):
    """Stone: a heavy impact followed by tumbling rubble and grit."""
    s = 1.0
    impact = thud(55, 0.6, 1.0, rng) * 1.4
    track = place(silence(s), impact, 0.0)
    for _ in range(9):
        f = rng.uniform(120, 340)
        track = place(track, thud(f, 0.12, 0.9, rng) * rng.uniform(0.2, 0.5), rng.uniform(0.12, 0.75))
    grit = bandpass(pink(s, rng), 400, 2500) * perc(int(s * RATE), 0.01, 0.8) * 0.6
    return reverb(mix(track, grit), 0.15)


@sound("damage-wind", "Wind", "Damage types")
def d_wind(rng):
    """A gale: a howling gust that swoops up and away, with a whistle on top."""
    s = 1.3
    n = int(s * RATE)
    gust = sweep_filter(pink(s, rng), 250, 1400, "bandpass", 2.0) * swell(n, 0.45, 1.3) * 3.0
    whistle = sine(glide(700, 1300, s) * (1 + 0.02 * np.sin(2 * np.pi * 3 * t_axis(s))), s) * swell(n, 0.55) * 0.12
    return reverb(mix(gust, whistle, whoosh(0.7, rng, 500, 3500) * 0.5), 0.3)


@sound("generic-healing", "Healing", "General")
def g_healing(rng):
    s = 1.4
    pad = chord([392, 493.88, 587.33, 783.99], s, sine, swell(int(s * RATE), 0.4)) * 0.6
    return reverb(mix(pad, shimmer(s, rng, 1500, 10) * 0.5), 0.4, 1.2)


# MARK: fallbacks for spells without damage, by school


@sound("school-abjuration", "Abjuration", "Spell schools")
def s_abjuration(rng):
    s = 1.0
    shield = fm(330, 2.0, 1.5 * swell(int(s * RATE), 0.2), s) * adsr(int(s * RATE), 0.01, 0.3, 0.3, 0.5)
    return reverb(mix(shield * 0.6, thud(100, 0.3, 0.2, rng) * 0.6), 0.35)


@sound("school-conjuration", "Conjuration", "Spell schools")
def s_conjuration(rng):
    return reverb(mix(whoosh(1.1, rng, 300, 2500, 1.4, 0.7) * 0.8, place(silence(1.1), bell(784, 0.8, 0.6), 0.6, 0.4)), 0.35)


@sound("school-divination", "Divination", "Spell schools")
def s_divination(rng):
    s = 1.5
    return reverb(tremolo(chord([587.33, 880, 1174.66], s, sine, swell(int(s * RATE), 0.5)), 3, 0.5) * 0.7, 0.5, 1.3)


@sound("school-enchantment", "Enchantment", "Spell schools")
def s_enchantment(rng):
    track = silence(1.3)
    for i, f in enumerate([587.33, 739.99, 880, 1174.66]):
        track = place(track, pluck(f, 1.0, rng, 0.997, 0.35), i * 0.1, 0.5)
    return reverb(track, 0.4)


@sound("school-evocation", "Evocation", "Spell schools")
def s_evocation(rng):
    return reverb(place(whoosh(0.45, rng, 400, 3500) * 0.7, thud(70, 0.5, 0.6, rng), 0.4), 0.25)


@sound("school-illusion", "Illusion", "Spell schools")
def s_illusion(rng):
    return minor_illusion(rng) * 0.9


@sound("school-necromancy", "Necromancy", "Spell schools")
def s_necromancy(rng):
    return d_necrotic(rng)


@sound("school-transmutation", "Transmutation", "Spell schools")
def s_transmutation(rng):
    return alter_self(rng)


# MARK: last fallbacks


@sound("generic-spell", "Any spell", "General")
def g_spell(rng):
    return reverb(mix(whoosh(0.9, rng, 400, 2500, 1.4, 0.5) * 0.7, shimmer(1.0, rng, 1800, 10) * 0.6), 0.35)


@sound("generic-attack", "Any attack", "General")
def g_attack(rng):
    return reverb(place(swish(0.3, rng, 700, 4500), thud(110, 0.3, 0.6, rng), 0.24), 0.15)


@sound("generic-ability", "Any ability", "General")
def g_ability(rng):
    s = 1.0
    rise = chord([261.6, 392, 523.25], s, lambda f, d: saw(glide(f * 0.7, f, d), d, 10), swell(int(s * RATE), 0.7))
    return reverb(lowpass(rise, 2500) * 0.6, 0.3)


# Music beds live in their own file; importing it registers them after the effects.
import music  # noqa: E402,F401
