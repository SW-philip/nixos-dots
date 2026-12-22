#!/usr/bin/env python3
"""Set or clear Jellyfin's Custom CSS (Dashboard → Branding), keeping the other branding settings.

    jellyfin-css.py FILE     use FILE as the custom CSS
    jellyfin-css.py --clear  remove it
    jellyfin-css.py --show   print what's there now

Runs on desktop: reads the API key from /run/secrets/jellyfin_api_key.
A url("./name") in FILE is inlined as a data: URI of the file next to it: clients
fetch CSS assets themselves, and nothing serves the repo to them.
"""
import base64
import json
import mimetypes
import re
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


def inline_assets(css_path):
    def data_uri(m):
        asset = css_path.parent / m.group(1)
        mime = mimetypes.guess_type(asset.name)[0] or "application/octet-stream"
        return f'url("data:{mime};base64,{base64.b64encode(asset.read_bytes()).decode()}")'
    return re.sub(r"""url\(["']?\./([^"')]+)["']?\)""", data_uri, css_path.read_text())


def main(arg):
    branding = call("GET")
    if arg == "--show":
        print(branding.get("CustomCss") or "(none)")
        return
    branding["CustomCss"] = "" if arg == "--clear" else inline_assets(Path(arg))
    call("POST", branding)
    print("cleared" if arg == "--clear" else f"set from {arg}; reload the page to see it")


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] in ("-h", "--help"):
        sys.exit(__doc__)
    main(sys.argv[1])
