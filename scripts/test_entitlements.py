"""The app's entitlements match the capabilities on App ID com.randomedp.Crusaders."""
import plistlib
import unittest
from pathlib import Path

ENTITLEMENTS = Path(__file__).resolve().parent.parent / "Crusaders" / "Crusaders.entitlements"


class EntitlementsTests(unittest.TestCase):
    def setUp(self):
        with ENTITLEMENTS.open("rb") as f:
            self.entitlements = plistlib.load(f)

    def test_homekit_is_on(self):
        # Cut scenes change the room's lights (Services/HomeLights.swift); without this HomeKit crashes the app.
        self.assertIs(self.entitlements.get("com.apple.developer.homekit"), True)

    def test_icloud_is_still_on(self):
        self.assertEqual(self.entitlements.get("com.apple.developer.icloud-services"), ["CloudKit"])
        self.assertEqual(self.entitlements.get("com.apple.developer.icloud-container-identifiers"),
                         ["iCloud.com.randomedp.Crusaders"])


if __name__ == "__main__":
    unittest.main()
