"""Builds Crusaders' built-in sound effects from catalog.py.

    python3 scripts/sounds/generate.py            # writes Crusaders/Resources/Sounds
    python3 scripts/sounds/generate.py --out DIR  # somewhere else (tests, previews)

Needs numpy, scipy and ffmpeg. Each sound is written as AAC in an .m4a file, plus sounds.json, the
manifest the app reads (name, title, group, character, seconds).
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
import wave
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from catalog import CATALOG  # noqa: E402
from synth import RATE, master, master_loop  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_OUT = os.path.join(ROOT, "Crusaders", "Resources", "Sounds")
LICENCE = ("Original sound effects synthesised from code in scripts/sounds for the Crusaders app. "
           "No third-party recordings are used.")


def render(sound) -> np.ndarray:
    rng = np.random.default_rng(zlib.crc32(sound.name.encode()))
    samples = np.asarray(sound.make(rng), dtype=float)
    return master_loop(samples) if sound.loops else master(samples)


def write_wav(path: str, samples: np.ndarray) -> None:
    pcm = (np.clip(samples, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(pcm.tobytes())


def encode_m4a(wav: str, out: str) -> None:
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-c:a", "aac", "-b:a", "96k",
                    "-map_metadata", "-1", "-fflags", "+bitexact", "-movflags", "+faststart", out], check=True)


def generate(out_dir: str, only: list[str] | None = None, keep_wav: bool = False) -> list[dict]:
    os.makedirs(out_dir, exist_ok=True)
    manifest = []
    with tempfile.TemporaryDirectory() as tmp:
        for sound in CATALOG:
            if only and sound.name not in only:
                continue
            samples = render(sound)
            wav = os.path.join(out_dir if keep_wav else tmp, sound.name + ".wav")
            write_wav(wav, samples)
            encode_m4a(wav, os.path.join(out_dir, sound.name + ".m4a"))
            entry = {"name": sound.name, "title": sound.title, "group": sound.group,
                     "seconds": round(len(samples) / RATE, 2)}
            if sound.character:
                entry["character"] = sound.character
            if sound.loops:
                entry["loops"] = True
            manifest.append(entry)
            print(f"{sound.name:32s} {entry['seconds']:.2f}s")
    with open(os.path.join(out_dir, "sounds.json"), "w") as f:
        json.dump({"licence": LICENCE, "sounds": manifest}, f, indent=2)
        f.write("\n")
    return manifest


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default=DEFAULT_OUT)
    parser.add_argument("--only", nargs="*")
    parser.add_argument("--wav", action="store_true", help="keep the .wav files too")
    args = parser.parse_args()
    generate(args.out, args.only, args.wav)
