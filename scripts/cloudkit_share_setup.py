#!/usr/bin/env python3
"""Creates CloudKit's built-in `cloudkit.share` record type in the Development environment.

Why: private chats share a zone from the DM's private database. CloudKit only adds the `cloudkit.share`
type to a schema the first time a share is saved in Development, and it can't be added by hand in the
CloudKit Console. Without it, Production refuses every share ("Cannot create new type cloudkit.share in
production schema"). Nobody on the team can run a Development build from Xcode, so this does the same
thing through CloudKit Web Services, signed in as a real iCloud user.

Run by .github/workflows/cloudkit-share-setup.yml in two steps:
1. CLOUDKIT_SIGNED_IN_URL not set: prints an Apple sign-in link.
2. After signing in, the browser lands on the API token's callback URL with `?ckWebAuthToken=...` in it.
   Save that whole URL as the secret CLOUDKIT_SIGNED_IN_URL and run again: makes a throwaway zone, a record and a share for it, then deletes the
   zone. The `cloudkit.share` type stays in the Development schema, ready for Deploy Schema Changes.

Needs CLOUDKIT_DEV_API_TOKEN: an API token for the container's Development environment, with
Sign In Callback set to "URL Redirect".
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

CONTAINER = "iCloud.com.randomedp.Crusaders"
BASE = f"https://api.apple-cloudkit.com/database/1/{CONTAINER}/development/private"
RECORD_TYPE = "WhisperMessage"  # an existing app type, so no new types are added besides cloudkit.share


def web_auth_token_from_url(url: str) -> str:
    """The ckWebAuthToken from the callback URL the browser landed on (or the bare token itself)."""
    url = url.strip()
    if "ckWebAuthToken=" not in url:
        if url and "://" not in url and " " not in url:
            return url
        raise ValueError("That URL has no ckWebAuthToken in it. Copy the whole address after signing in.")
    query = urllib.parse.urlsplit(url).query or url.split("?", 1)[-1]
    values = urllib.parse.parse_qs(query, keep_blank_values=False).get("ckWebAuthToken")
    if not values or not values[0]:
        raise ValueError("The ckWebAuthToken in that URL is empty.")
    return values[0]


def endpoint(path: str, api_token: str, web_token: str | None) -> str:
    """A Web Services URL. The tokens are encoded the way Apple asks ('+', '/', '=' escaped)."""
    query = "ckAPIToken=" + urllib.parse.quote(api_token, safe="")
    if web_token:
        query += "&ckWebAuthToken=" + urllib.parse.quote(web_token, safe="")
    return f"{BASE}/{path}?{query}"


def create_zone_body(zone: str) -> dict:
    return {"operations": [{"operationType": "create", "zone": {"zoneID": {"zoneName": zone}}}]}


def delete_zone_body(zone: str) -> dict:
    return {"operations": [{"operationType": "delete", "zone": {"zoneID": {"zoneName": zone}}}]}


def create_record_body(zone: str, record_name: str) -> dict:
    return {
        "zoneID": {"zoneName": zone},
        "operations": [{
            "operationType": "create",
            "createShortGUID": True,  # Apple: shared records must have a short GUID
            "record": {
                "recordName": record_name,
                "recordType": RECORD_TYPE,
                "fields": {"text": {"value": "Schema setup. Safe to delete."}},
            },
        }],
    }


def share_operation(zone: str, record_name: str, change_tag: str | None, record_type: str = "cloudkit.share",
                    short_guid: str | None = None) -> dict:
    """One `create` operation for a private share (no public access, no participants) of `record_name`."""
    for_record: dict = {"recordName": record_name, "zoneID": {"zoneName": zone}}
    if change_tag:
        for_record["recordChangeTag"] = change_tag
    if short_guid:
        for_record["shortGUID"] = short_guid
    return {
        "operationType": "create",
        "record": {
            "recordType": record_type,
            "fields": {},
            "forRecord": for_record,
            "publicPermission": "NONE",
            "participants": [],
        },
    }


def create_share_body(zone: str, record_name: str, change_tag: str | None, record_type: str = "cloudkit.share",
                      short_guid: str | None = None) -> dict:
    return {"zoneID": {"zoneName": zone},
            "operations": [share_operation(zone, record_name, change_tag, record_type, short_guid)]}


def record_and_share_body(zone: str, record_name: str) -> dict:
    """The root record and its share in one atomic request, the way the iOS SDK saves them."""
    body = create_record_body(zone, record_name)
    body["atomic"] = True
    body["operations"].append(share_operation(zone, record_name, None))
    return body


def share_attempts(zone: str) -> list[tuple[str, str]]:
    """Different ways to save the share, tried in order until one works, so one sign-in is enough.
    Each uses its own root record. Returns (label, root record name)."""
    return [("record and share in one request", "schema-setup-a"),
            ("share after the record", "schema-setup-b"),
            ("share after the record (cloudKit.share spelling)", "schema-setup-c")]


def first_error(response: dict) -> str | None:
    """The first per-item error in a records/zones response, if any."""
    for key in ("records", "zones"):
        for item in response.get(key, []):
            if "serverErrorCode" in item:
                return f"{item['serverErrorCode']}: {item.get('reason', '')}"
    if "serverErrorCode" in response:
        return f"{response['serverErrorCode']}: {response.get('reason', '')}"
    return None


class Session:
    def __init__(self, api_token: str, web_token: str | None):
        self.api_token = api_token
        self.web_token = web_token

    def call(self, path: str, body: dict | None = None) -> dict:
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(endpoint(path, self.api_token, self.web_token), data=data,
                                         method="POST" if data else "GET",
                                         headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                payload = json.loads(response.read() or b"{}")
                headers = response.headers
        except urllib.error.HTTPError as error:
            payload = json.loads(error.read() or b"{}")
            headers = error.headers
        # Each web auth token is good for one round trip; the server hands back the next one.
        next_token = payload.pop("ckWebAuthToken", None) or headers.get("X-Apple-CloudKit-Web-Auth-Token")
        if next_token:
            print(f"::add-mask::{next_token}")  # keep every token out of the GitHub log
            self.web_token = next_token
        return payload


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.parse_args()
    # The signed-in URL holds the user's web auth token, so it comes from a secret, never a command-line argument.
    signed_in_url = os.environ.get("CLOUDKIT_SIGNED_IN_URL", "").strip()
    api_token = os.environ.get("CLOUDKIT_DEV_API_TOKEN", "").strip()
    if not api_token:
        print("CLOUDKIT_DEV_API_TOKEN isn't set. Add it as a repository secret first.")
        return 1

    if not signed_in_url:
        reply = Session(api_token, None).call("users/current")
        link = reply.get("redirectURL")
        if not link:
            print("CloudKit didn't return a sign-in link:", json.dumps(reply))
            return 1
        print("\n1. Open this link and sign in with your Apple ID:\n\n" + link)
        print("\n2. Copy the whole address of the page you land on, save it as the repository secret"
              " CLOUDKIT_SIGNED_IN_URL, and run this workflow again within 30 minutes.")
        return 0

    first_token = web_auth_token_from_url(signed_in_url)
    print(f"::add-mask::{first_token}")
    session = Session(api_token, first_token)
    me = session.call("users/current")
    if "userRecordName" not in me:
        print("Sign-in didn't work (it lasts 30 minutes and works once). Start again without a URL.", json.dumps(me))
        return 1

    zone = f"schema-setup-{int(time.time())}"
    try:
        result = session.call("zones/modify", create_zone_body(zone))
        if error := first_error(result):
            print("Couldn't make the zone:", error)
            return 1
        saved = False
        for label, record_name in share_attempts(zone):
            if record_name == "schema-setup-a":
                result = session.call("records/modify", record_and_share_body(zone, record_name))
            else:
                created = session.call("records/modify", create_record_body(zone, record_name))
                if error := first_error(created):
                    print(f"Attempt '{label}': couldn't save the record: {error}")
                    continue
                root = created["records"][0]
                print(f"Attempt '{label}': saved record {root.get('recordName')} "
                      f"(zone {root.get('zoneID', {}).get('zoneName')}, shortGUID {root.get('shortGUID')})")
                record_type = "cloudKit.share" if "spelling" in label else "cloudkit.share"
                result = session.call("records/modify", create_share_body(
                    zone, root.get("recordName", record_name), root.get("recordChangeTag"), record_type,
                    root.get("shortGUID")))
            if error := first_error(result):
                print(f"Attempt '{label}': couldn't save the share: {error}")
                continue
            print(f"Attempt '{label}' worked.")
            saved = True
            break
        if not saved:
            print("No way of saving the share worked. Send Claude this log.")
            return 1
        print("Done. A share was saved in Development, so cloudkit.share is now in the Development schema.")
        print("Next: CloudKit Console > Schema > Deploy Schema Changes to Production.")
        return 0
    finally:
        cleanup = session.call("zones/modify", delete_zone_body(zone))
        if error := first_error(cleanup):
            print("(The throwaway zone wasn't deleted; it's harmless in Development:", error + ")")
        print("Now delete the CLOUDKIT_SIGNED_IN_URL secret. Its sign-in has been used up either way.")


if __name__ == "__main__":
    sys.exit(main())
