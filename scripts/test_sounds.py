"""Tests for the built-in sound effects (scripts/sounds) and the files the app ships."""

import json
import os
import re
import shutil
import sys
import tempfile
import unittest
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SOUNDS_DIR = os.path.join(ROOT, "Crusaders", "Resources", "Sounds")
CATALOGS = [os.path.join(HERE, "sounds", "catalog.py"), os.path.join(HERE, "sounds", "music.py")]
sys.path.insert(0, os.path.join(HERE, "sounds"))

try:
    import numpy as np  # noqa: F401
    import scipy  # noqa: F401
    HAS_SYNTH = True
except ImportError:
    HAS_SYNTH = False

NAME = re.compile(r"^(spell|attack|ability|damage|school|generic|stinger|music)-[a-z0-9]+(-[a-z0-9]+)*$")


def catalog_names():
    names = []
    for path in CATALOGS:
        with open(path) as f:
            names += re.findall(r'@sound\("([^"]+)"', f.read())
    return names


class ShippedSoundsTests(unittest.TestCase):
    """Needs nothing but the repository."""

    def setUp(self):
        with open(os.path.join(SOUNDS_DIR, "sounds.json")) as f:
            self.manifest = json.load(f)

    def test_manifest_matches_the_catalog_and_every_file_is_there(self):
        names = [s["name"] for s in self.manifest["sounds"]]
        self.assertEqual(names, catalog_names(), "Run scripts/sounds/generate.py after changing catalog.py")
        self.assertEqual(len(names), len(set(names)))
        for name in names:
            self.assertRegex(name, NAME)
            path = os.path.join(SOUNDS_DIR, name + ".m4a")
            self.assertTrue(os.path.isfile(path), path)
            limit = 900_000 if name.startswith("music-") else 80_000
            self.assertLess(os.path.getsize(path), limit, f"{name} is too big")
        shipped = {f[:-4] for f in os.listdir(SOUNDS_DIR) if f.endswith(".m4a")}
        self.assertEqual(shipped, set(names), "Leftover sound files")

    def test_every_damage_type_in_the_app_has_its_own_sound(self):
        # Reads the DamageType cases from the app's code, so a damage type added later must come with a sound.
        with open(os.path.join(ROOT, "CrusadersKit", "Sources", "CrusadersKit", "Item.swift")) as f:
            source = f.read()
        enum = source[source.index("public enum DamageType"):]
        enum = enum[:enum.index("public var id")]
        types = [t for line in re.findall(r"^\s*case ([a-z, ]+)$", enum, re.M) for t in line.replace(" ", "").split(",")]
        self.assertIn("aqua", types)
        names = {s["name"] for s in self.manifest["sounds"]}
        for t in types:
            if t != "none":
                self.assertIn(f"damage-{t}", names, t)

    def test_every_effect_is_short_and_titled(self):
        for sound in self.manifest["sounds"]:
            self.assertTrue(sound["title"])
            self.assertTrue(sound["group"])
            if sound.get("loops"):
                continue
            self.assertGreater(sound["seconds"], 0.3, sound["name"])
            self.assertLess(sound["seconds"], 4.0, sound["name"])

    def test_music_beds_loop_and_are_long_enough(self):
        beds = [s for s in self.manifest["sounds"] if s["name"].startswith("music-")]
        self.assertEqual({s["name"] for s in beds}, {"music-tavern", "music-dungeon", "music-forest", "music-battle"})
        for bed in beds:
            self.assertTrue(bed.get("loops"), bed["name"])
            self.assertGreater(bed["seconds"], 30, bed["name"])

    def test_licence_says_the_sounds_are_original(self):
        self.assertIn("Original", self.manifest["licence"])


@unittest.skipUnless(HAS_SYNTH, "numpy and scipy are needed to synthesise sounds")
class SynthesisTests(unittest.TestCase):
    def test_sounds_are_levelled_and_never_clip(self):
        import numpy as np
        from generate import render
        from catalog import CATALOG as SOUNDS
        for sound in SOUNDS:
            if sound.loops:
                continue  # Music beds are levelled quieter; see test_music_beds_are_quieter_than_effects.
            samples = render(sound)
            self.assertFalse(np.isnan(samples).any(), sound.name)
            peak_db = 20 * np.log10(np.max(np.abs(samples)))
            rms_db = 20 * np.log10(np.sqrt(np.mean(samples ** 2)))
            self.assertLessEqual(peak_db, -2.9, f"{sound.name} peaks too high")
            self.assertGreater(rms_db, -25, f"{sound.name} is too quiet next to the others")
            self.assertLess(rms_db, -19, f"{sound.name} is too loud next to the others")

    def test_music_beds_are_quieter_than_effects_and_loop_without_a_jump(self):
        import numpy as np
        from generate import render
        from catalog import CATALOG as SOUNDS
        for sound in SOUNDS:
            if not sound.loops:
                continue
            samples = render(sound)
            rms_db = 20 * np.log10(np.sqrt(np.mean(samples ** 2)))
            self.assertLess(rms_db, -22, sound.name)
            self.assertLess(abs(samples[-1] - samples[0]), 0.05, f"{sound.name} clicks where it loops")

    def test_the_same_sound_comes_out_every_time(self):
        import numpy as np
        from generate import render
        from catalog import CATALOG as SOUNDS
        first = SOUNDS[0]
        self.assertTrue(np.array_equal(render(first), render(first)))

    @unittest.skipUnless(shutil.which("ffmpeg"), "ffmpeg is needed to encode sounds")
    def test_generate_writes_audio_and_a_manifest(self):
        from generate import generate
        with tempfile.TemporaryDirectory() as out:
            manifest = generate(out, only=["attack-dagger"], keep_wav=True)
            self.assertEqual([m["name"] for m in manifest], ["attack-dagger"])
            self.assertTrue(os.path.isfile(os.path.join(out, "attack-dagger.m4a")))
            with wave.open(os.path.join(out, "attack-dagger.wav")) as w:
                self.assertEqual(w.getnchannels(), 1)
                self.assertEqual(w.getframerate(), 44100)


if __name__ == "__main__":
    unittest.main()
