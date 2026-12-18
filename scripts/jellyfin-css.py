#!/usr/bin/env python3
"""Set or clear Jellyfin's Custom CSS (Dashboard → Branding), keeping the other branding settings.

    jellyfin-css.py FILE     use FILE as the custom CSS
    jellyfin-css.py --clear  remove it
    jellyfin-css.py --show   print what's there now

Runs on desktop: reads the API key from /run/secrets/jellyfin_api_key.
"""
import json
import sys
import urllib.request
from pathlib import Path

URL = "http://127.0.0.1:8096/System/Configuration/branding"
KEY = Path("/run/secrets/jellyfin_api_key").read_text().strip()
AUTH = {"Authorization": f'MediaBrowser Token="{KEY}"'}


def call(method, body=None):
    req = urllib.request.Request(URL, method=method, headers=AUTH | {"Content-Type": "application/json"},
                                 data=None if body is None else json.dumps(body).encode())
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read() or b"null")


def main(arg):
    branding = call("GET")
    if arg == "--show":
        print(branding.get("CustomCss") or "(none)")
        return
    branding["CustomCss"] = "" if arg == "--clear" else Path(arg).read_text()
    call("POST", branding)
    print("cleared" if arg == "--clear" else f"set from {arg}; reload the page to see it")


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] in ("-h", "--help"):
        sys.exit(__doc__)
    main(sys.argv[1])
