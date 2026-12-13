#!/usr/bin/env python3
"""kid-music: Kid's rail music, through their own go-librespot.

  kid-music status        one waybar-style frame: playing | paused | stopped | pair | down
  kid-music toggle|next   play/pause, skip
  kid-music play URI      start one of the playlists the rail offers

KID_MUSIC_URL is the daemon (http://localhost:<port>)."""
import json
import os
import sys
from urllib.error import HTTPError
from urllib.request import Request, urlopen

BASE = os.environ.get("KID_MUSIC_URL", "http://localhost:3679").rstrip("/")


def call(path, body=None, timeout=2.0):
    data = json.dumps(body).encode() if body is not None else (None if path in ("/", "/status", "/auth/code") else b"")
    req = Request(BASE + path, data=data, headers={"Content-Type": "application/json"})
    with urlopen(req, timeout=timeout) as r:
        raw = r.read()
    if not raw:
        return None
    try:
        return json.loads(raw)
    except ValueError:
        return raw.decode(errors="replace").strip()


def pair_code():
    try:
        got = call("/auth/code")
    except (OSError, HTTPError):
        return None
    if isinstance(got, dict):
        return got.get("code") or got.get("user_code")
    return got or None


def frame(root, status, code):
    """The rail frame from / and /status (None when unreachable) and a pair code."""
    if root is None:
        return {"text": "music", "class": "down", "tooltip": "Music is waking up…"}
    if not root.get("playback_ready"):
        tip = "A grown-up needs to sign in to Spotify."
        if code:
            tip += f"\nspotify.com/pair  ·  code {code}"
        return {"text": "music", "class": "pair", "tooltip": tip}
    track = (status or {}).get("track") or {}
    if not track or (status or {}).get("stopped"):
        return {"text": "music", "class": "stopped", "tooltip": "Pick some music!"}
    artists = ", ".join(track.get("artist_names") or [])
    tip = track.get("name") or "Something good"
    if artists:
        tip += f"\n{artists}"
    return {"text": "music", "class": "paused" if status.get("paused") else "playing", "tooltip": tip}


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "status"
    if cmd == "status":
        try:
            root = call("/") or {}
        except (OSError, ValueError):
            root = None
        status, code = None, None
        if root is not None and root.get("playback_ready"):
            try:
                status = call("/status")
            except (OSError, ValueError):
                status = None
        elif root is not None:
            code = pair_code()
        print(json.dumps(frame(root, status if isinstance(status, dict) else None, code), ensure_ascii=False), flush=True)
        return 0
    paths = {"toggle": "/player/playpause", "next": "/player/next"}
    try:
        if cmd in paths:
            call(paths[cmd])
        elif cmd == "play" and len(argv) > 2:
            call("/player/play", {"uri": argv[2]})
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except OSError as e:
        print(f"kid-music: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
