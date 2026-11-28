#!/usr/bin/env python3
"""Check whether the configured App Store Connect API key can see the app record."""

import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt


def set_output(visible: bool) -> None:
    output_path = os.environ.get("GITHUB_OUTPUT")
    if output_path:
        with open(output_path, "a", encoding="utf-8") as output:
            output.write(f"visible={'true' if visible else 'false'}\n")


def main() -> int:
    key_id = os.environ["ASC_API_KEY_ID"]
    issuer_id = os.environ["ASC_API_ISSUER_ID"]
    private_key = os.environ["ASC_API_PRIVATE_KEY"]
    bundle_id = os.environ.get("APP_BUNDLE_IDENTIFIER", "jp.personal.nojimawork")
    now = int(time.time())
    token = jwt.encode(
        {"iss": issuer_id, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )
    query = urllib.parse.urlencode(
        {
            "filter[bundleId]": bundle_id,
            "fields[apps]": "bundleId,name",
            "limit": "10",
        }
    )
    request = urllib.request.Request(
        f"https://api.appstoreconnect.apple.com/v1/apps?{query}",
        headers={"Authorization": f"Bearer {token}", "Accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = json.loads(response.read())
    except urllib.error.HTTPError as error:
        try:
            body = json.loads(error.read())
            codes = [item.get("code", "unknown") for item in body.get("errors", [])]
        except Exception:
            codes = []
        set_output(False)
        print(f"ASC_DIAGNOSTIC=HTTP_{error.code}; error_codes={','.join(codes) or 'unavailable'}")
        return 0
    except Exception as error:
        set_output(False)
        print(f"ASC_DIAGNOSTIC=REQUEST_ERROR; type={type(error).__name__}")
        return 0

    records = payload.get("data", [])
    if not records:
        set_output(False)
        print(f"ASC_DIAGNOSTIC=NO_RECORD_VISIBLE; bundle_id={bundle_id}")
        return 0
    set_output(True)
    print(f"ASC_DIAGNOSTIC=RECORD_VISIBLE; bundle_id={bundle_id}; count={len(records)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
