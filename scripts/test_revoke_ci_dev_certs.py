import base64
import json
import os
import subprocess
import tempfile
import unittest

import revoke_ci_dev_certs as rc


def cert(cid, ctype, name, display=None):
    return {"id": cid, "attributes": {"certificateType": ctype, "name": name, "displayName": display or name}}


class SelectionTests(unittest.TestCase):
    def test_only_api_made_development_certificates_are_revoked(self):
        certs = [
            cert("1", "DEVELOPMENT", "Apple Development: Created via API"),
            cert("2", "IOS_DEVELOPMENT", "iOS Development: Ethan", "Created via API"),
            cert("3", "DEVELOPMENT", "Apple Development: Ethan's Mac"),
            cert("4", "DISTRIBUTION", "Apple Distribution: Created via API"),
            cert("5", "IOS_DISTRIBUTION", "iOS Distribution"),
        ]
        revoke, keep = rc.certificates_to_revoke(certs)
        self.assertEqual([c["id"] for c in revoke], ["1", "2"])
        self.assertEqual([c["id"] for c in keep], ["3", "4", "5"])

    def test_missing_attributes_are_kept(self):
        revoke, keep = rc.certificates_to_revoke([{"id": "x"}])
        self.assertEqual(revoke, [])
        self.assertEqual(len(keep), 1)


class SignatureTests(unittest.TestCase):
    def test_der_to_raw_pads_and_strips(self):
        r = b"\x00" + b"\x81" * 32   # leading zero from DER sign bit
        s = b"\x05" * 31             # short number gets padded
        der = b"\x30" + bytes([4 + len(r) + len(s)]) + b"\x02" + bytes([len(r)]) + r + b"\x02" + bytes([len(s)]) + s
        raw = rc.der_to_raw_signature(der)
        self.assertEqual(len(raw), 64)
        self.assertEqual(raw[:32], b"\x81" * 32)
        self.assertEqual(raw[32:], b"\x00" + b"\x05" * 31)

    def test_rejects_junk(self):
        with self.assertRaises(ValueError):
            rc.der_to_raw_signature(b"\x01\x02\x03\x04\x05\x06\x07\x08")

    def test_token_is_a_signed_es256_jwt(self):
        with tempfile.TemporaryDirectory() as folder:
            key = os.path.join(folder, "AuthKey.p8")
            subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                            "-out", key], check=True, capture_output=True)
            token = rc.make_token("KEY123", "issuer-1", key, now=1000)
        header, claims, signature = token.split(".")
        pad = lambda text: text + "=" * (-len(text) % 4)
        self.assertEqual(json.loads(base64.urlsafe_b64decode(pad(header)))["kid"], "KEY123")
        body = json.loads(base64.urlsafe_b64decode(pad(claims)))
        self.assertEqual((body["iss"], body["exp"], body["aud"]), ("issuer-1", 1600, "appstoreconnect-v1"))
        self.assertEqual(len(base64.urlsafe_b64decode(pad(signature))), 64)


if __name__ == "__main__":
    unittest.main()
