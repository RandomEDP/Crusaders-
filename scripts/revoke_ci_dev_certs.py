#!/usr/bin/env python3
"""Revokes the Apple Development certificates that earlier TestFlight runs made.

Why: the TestFlight workflow archives with automatic signing on a fresh GitHub runner. Each run has an
empty keychain, so Xcode makes a new Apple Development certificate through the App Store Connect API key
("Created via API"). Apple allows only a few, and once the limit is hit every archive fails with
"Your account has reached the maximum number of certificates". These certificates are throwaway: only
the run that made them ever had the private key, and revoking them doesn't affect builds already on
TestFlight (those are signed with the cloud-managed Apple Distribution certificate).

Only development certificates whose name says they were created through the API are revoked. Anything
made by hand in Xcode or the developer portal is left alone and listed.

Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the .p8 file). Signs the API token with the system's
openssl, so nothing has to be installed.
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1"
DEVELOPMENT_TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT"}
API_MARKER = "created via api"


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw_signature(der: bytes, size: int = 32) -> bytes:
    """openssl writes ECDSA signatures as DER (SEQUENCE of two INTEGERs); JWT's ES256 wants r || s."""
    if len(der) < 8 or der[0] != 0x30:
        raise ValueError("not a DER ECDSA signature")
    index = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        if der[index] != 0x02:
            raise ValueError("not a DER ECDSA signature")
        length = der[index + 1]
        value = der[index + 2:index + 2 + length].lstrip(b"\x00")
        if len(value) > size:
            raise ValueError("signature number too long")
        parts.append(value.rjust(size, b"\x00"))
        index += 2 + length
    return parts[0] + parts[1]


def make_token(key_id: str, issuer_id: str, key_path: str, now: int) -> str:
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = b64url(json.dumps({"iss": issuer_id, "iat": now, "exp": now + 600,
                                "aud": "appstoreconnect-v1"}).encode())
    signing_input = f"{header}.{claims}".encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=signing_input,
                         capture_output=True, check=True).stdout
    return f"{header}.{claims}.{b64url(der_to_raw_signature(der))}"


def certificates_to_revoke(certificates: list) -> tuple:
    """(to revoke, kept) from the API's certificate list: API-made development certificates are revoked."""
    revoke, keep = [], []
    for cert in certificates:
        attributes = cert.get("attributes", {})
        names = f"{attributes.get('name', '')} {attributes.get('displayName', '')}".lower()
        if attributes.get("certificateType") in DEVELOPMENT_TYPES and API_MARKER in names:
            revoke.append(cert)
        else:
            keep.append(cert)
    return revoke, keep


def describe(cert: dict) -> str:
    a = cert.get("attributes", {})
    return f"{a.get('certificateType')} '{a.get('displayName') or a.get('name')}' (expires {a.get('expirationDate')})"


def request(method: str, url: str, token: str):
    req = urllib.request.Request(url, method=method, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=30) as response:
        body = response.read()
        return json.loads(body) if body else None


def main() -> int:
    key_id, issuer_id, key_path = (os.environ.get(n, "") for n in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_PATH"))
    if not (key_id and issuer_id and key_path):
        print("::error::ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH are needed.")
        return 1
    token = make_token(key_id, issuer_id, key_path, int(time.time()))
    listing = request("GET", f"{API}/certificates?limit=200&fields[certificates]=name,displayName,certificateType,expirationDate", token)
    revoke, keep = certificates_to_revoke(listing.get("data", []))
    for cert in keep:
        print(f"Keeping {describe(cert)}")
    failed = 0
    for cert in revoke:
        try:
            request("DELETE", f"{API}/certificates/{cert['id']}", token)
            print(f"Revoked {describe(cert)}")
        except urllib.error.HTTPError as error:
            failed += 1
            print(f"::warning::Couldn't revoke {describe(cert)}: HTTP {error.code}")
    print(f"Revoked {len(revoke) - failed} CI development certificate(s); kept {len(keep)}.")
    if not revoke:
        print("::notice::No API-made development certificates to revoke.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
