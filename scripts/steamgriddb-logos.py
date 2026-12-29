#!/usr/bin/env python3
"""Fill in missing game logos from SteamGridDB for `scrape` (skyscraper-scrape.sh).

  steamgriddb-logos.py TOKEN ROMFILE...

IGDB carries no logos, so each game without one gets its top SteamGridDB logo
saved as ~/.skyscraper/import/TOKEN/wheels/<rom basename>.png, which the import
pass then picks up. A logo already in import/ or in Skyscraper's cache is kept.
Only an exact title match counts: a missing logo beats another game's.
The API key is the sops secret steamgriddb_api_key.
"""

import json
import os
import re
import sys
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

API = "https://www.steamgriddb.com/api/v2"
KEY_FILE = Path(os.environ.get("STEAMGRIDDB_KEY_FILE", "/run/secrets/steamgriddb_api_key"))
SKYSCRAPER = Path(os.environ.get("SKYSCRAPER_HOME", Path.home() / ".skyscraper"))
# Cloudflare in front of the site rejects urllib's default agent.
AGENT = "logo-fetch/1.0"
STYLES = ["official", "custom", "white", "black"]
PNG = b"\x89PNG\r\n\x1a\n"


def fetch(url, key=None):
    headers = {"User-Agent": AGENT}
    if key:
        headers["Authorization"] = f"Bearer {key}"
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as r:
        return r.read()


def api(path, key):
    return json.loads(fetch(API + path, key)).get("data") or []


def normalize(name):
    name = unicodedata.normalize("NFKD", name).casefold()
    return re.sub(r"[^a-z0-9]+", "", name)


def cached(token):
    """{rom path: {"title", "year", "wheel"}} from Skyscraper's cache, igdb's values first."""
    base = SKYSCRAPER / "cache" / token
    try:
        ids = {q.get("filepath"): q.get("id") for q in ET.parse(base / "quickid.xml").getroot()}
        resources = list(ET.parse(base / "db.xml").getroot())
    except FileNotFoundError:
        return {}
    games = {}
    for r in sorted(resources, key=lambda r: r.get("source") != "igdb"):
        game = games.setdefault(r.get("id"), {})
        kind = r.get("type")
        if kind == "title":
            game.setdefault("title", r.text or "")
        elif kind == "releasedate":
            game.setdefault("year", (r.text or "")[:4])
        elif kind == "wheel":
            game["wheel"] = True
    return {path: games.get(i, {}) for path, i in ids.items()}


def pick_game(results, title, year):
    """The one result with this exact title; same-named games are told apart by year."""
    exact = [g for g in results if normalize(g["name"]) == normalize(title)]
    if len(exact) > 1 and year:
        # release_date (epoch seconds) is returned but undocumented, so it may be absent
        exact = [g for g in exact if g.get("release_date") and
                 abs(1970 + g["release_date"] / 31556952 - int(year) - 0.5) < 1]
    return exact[0] if len(exact) == 1 else None


def pick_logo(logos):
    logos = [g for g in logos if g.get("url", "").startswith("https://")]
    return min(logos, default=None, key=lambda g: (
        STYLES.index(g["style"]) if g.get("style") in STYLES else len(STYLES),
        -(g.get("score") or 0)))


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    token, roms = argv[0], argv[1:]
    known = cached(token)
    wheels = SKYSCRAPER / "import" / token / "wheels"
    todo = [r for r in roms
            if not known.get(r, {}).get("wheel") and not (wheels / f"{Path(r).stem}.png").exists()]
    if not todo:
        print("every game already has a logo")
        return 0
    try:
        key = KEY_FILE.read_text().strip()
    except OSError:
        print(f"{len(todo)} without a logo, but no key at {KEY_FILE}: "
              "secrets add steamgriddb_api_key --hosts desktop", file=sys.stderr)
        return 1

    failed = 0
    wheels.mkdir(parents=True, exist_ok=True)
    for rom in todo:
        stem = Path(rom).stem
        info = known.get(rom, {})
        title = info.get("title") or stem
        try:
            results = api("/search/autocomplete/" + urllib.parse.quote(title, safe=""), key)
            game = pick_game(results, title, info.get("year"))
            if not game:
                print(f"{title}: no single exact match, add {wheels / (stem + '.png')} by hand")
                continue
            logo = pick_logo(api(f"/logos/game/{game['id']}?mimes=image/png&types=static", key))
            if not logo:
                print(f"{title}: SteamGridDB has no logo")
                continue
            data = fetch(logo["url"])
            if not data.startswith(PNG):
                raise ValueError("logo is not a PNG")
        except (OSError, ValueError) as e:
            print(f"{title}: {e}", file=sys.stderr)
            failed += 1
            if isinstance(e, urllib.error.HTTPError) and e.code in (401, 403):
                return 1
            continue
        (wheels / f"{stem}.png").write_bytes(data)
        print(f"{title}: logo saved ({logo.get('style')})")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
