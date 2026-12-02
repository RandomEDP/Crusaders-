"""Tests for cloudkit_share_setup.py. Run: python3 -m unittest discover -s scripts -p 'test_*.py'"""
import unittest

import cloudkit_share_setup as setup


class CloudKitShareSetupTests(unittest.TestCase):
    def test_reads_the_token_from_the_callback_url(self):
        url = "https://github.com/RandomEDP/Crusaders-?ckWebAuthToken=ab%2Bc%2Fd%3D%3D&other=1"
        self.assertEqual(setup.web_auth_token_from_url(url), "ab+c/d==")
        self.assertEqual(setup.web_auth_token_from_url("  bare-token  "), "bare-token")

    def test_rejects_a_url_without_a_token(self):
        with self.assertRaises(ValueError):
            setup.web_auth_token_from_url("https://github.com/RandomEDP/Crusaders-")
        with self.assertRaises(ValueError):
            setup.web_auth_token_from_url("https://x.example/?ckWebAuthToken=")

    def test_endpoint_escapes_tokens_and_targets_development_private(self):
        url = setup.endpoint("records/modify", "api", "ab+c/d==")
        self.assertTrue(url.startswith(
            "https://api.apple-cloudkit.com/database/1/iCloud.com.randomedp.Crusaders/development/private/records/modify?"))
        self.assertIn("ckAPIToken=api", url)
        self.assertIn("ckWebAuthToken=ab%2Bc%2Fd%3D%3D", url)
        self.assertNotIn("ckWebAuthToken", setup.endpoint("users/current", "api", None))

    def test_short_guid_is_requested_in_the_record_dictionary(self):
        operation = setup.create_record_body("z", "r")["operations"][0]
        self.assertNotIn("createShortGUID", operation)
        self.assertTrue(operation["record"]["createShortGUID"])
        self.assertEqual(operation["record"]["recordType"], "WhisperMessage")

    def test_share_is_private_and_points_at_the_record(self):
        share = setup.create_share_body("z", "r", "tag2", short_guid="abc")["operations"][0]["record"]
        self.assertEqual(share["recordType"], "cloudkit.share")
        self.assertEqual(share["forRecord"], {"recordName": "r", "zoneID": {"zoneName": "z"},
                                              "recordChangeTag": "tag2", "shortGUID": "abc"})
        self.assertEqual(share["publicPermission"], "NONE")
        self.assertEqual(share["participants"], [])

    def test_first_attempt_matches_apples_documented_example(self):
        first = setup.share_attempts()[0]
        body = setup.create_share_body("z", "r", "2", first["record_type"], None, first["with_zone"])
        self.assertEqual(body["zoneID"], {"zoneName": "z"})
        record = body["operations"][0]["record"]
        self.assertEqual(record["recordType"], "cloudKit.share")
        self.assertEqual(record["forRecord"], {"recordName": "r", "recordChangeTag": "2"})

    def test_attempts_use_separate_records(self):
        names = [attempt["record"] for attempt in setup.share_attempts()]
        self.assertEqual(len(names), len(set(names)))

    def test_finds_item_errors(self):
        self.assertIsNone(setup.first_error({"records": [{"recordName": "r"}]}))
        self.assertEqual(setup.first_error({"records": [{"serverErrorCode": "BAD_REQUEST", "reason": "no"}]}),
                         "BAD_REQUEST: no")
        self.assertEqual(setup.first_error({"serverErrorCode": "AUTHENTICATION_REQUIRED"}), "AUTHENTICATION_REQUIRED: ")


if __name__ == "__main__":
    unittest.main()
