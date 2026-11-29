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
CATALOG = os.path.join(HERE, "sounds", "catalog.py")
sys.path.insert(0, os.path.join(HERE, "sounds"))

try:
    import numpy as np  # noqa: F401
    import scipy  # noqa: F401
    HAS_SYNTH = True
except ImportError:
    HAS_SYNTH = False

NAME = re.compile(r"^(spell|attack|ability|damage|school|generic|stinger)-[a-z0-9]+(-[a-z0-9]+)*$")


def catalog_names():
    with open(CATALOG) as f:
        return re.findall(r'@sound\("([^"]+)"', f.read())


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
            self.assertLess(os.path.getsize(path), 80_000, f"{name} is too big for a short effect")
        shipped = {f[:-4] for f in os.listdir(SOUNDS_DIR) if f.endswith(".m4a")}
        self.assertEqual(shipped, set(names), "Leftover sound files")

    def test_every_sound_is_short_and_titled(self):
        for sound in self.manifest["sounds"]:
            self.assertTrue(sound["title"])
            self.assertTrue(sound["group"])
            self.assertGreater(sound["seconds"], 0.3, sound["name"])
            self.assertLess(sound["seconds"], 4.0, sound["name"])

    def test_licence_says_the_sounds_are_original(self):
        self.assertIn("Original", self.manifest["licence"])


@unittest.skipUnless(HAS_SYNTH, "numpy and scipy are needed to synthesise sounds")
class SynthesisTests(unittest.TestCase):
    def test_sounds_are_levelled_and_never_clip(self):
        import numpy as np
        from generate import render
        from catalog import CATALOG as SOUNDS
        for sound in SOUNDS:
            samples = render(sound)
            self.assertFalse(np.isnan(samples).any(), sound.name)
            peak_db = 20 * np.log10(np.max(np.abs(samples)))
            rms_db = 20 * np.log10(np.sqrt(np.mean(samples ** 2)))
            self.assertLessEqual(peak_db, -2.9, f"{sound.name} peaks too high")
            self.assertGreater(rms_db, -25, f"{sound.name} is too quiet next to the others")
            self.assertLess(rms_db, -19, f"{sound.name} is too loud next to the others")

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
