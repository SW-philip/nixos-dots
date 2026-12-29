#!/usr/bin/env python3
"""kid-music: Kid's rail music, through their own go-librespot.

  kid-music status        one waybar-style frame: playing | paused | stopped | pair | down
  kid-music toggle|next   play/pause, skip
  kid-music play URI [TRACK]  start a playlist, from TRACK when given
  kid-music headphones    Bluetooth on, connect their headset

KID_MUSIC_URL is the daemon (http://localhost:<port>). KID_MUSIC_FOLDER is a
Spotify folder; status lists its playlists (else KID_MUSIC_PLAYLISTS, JSON) with
their songs, for the rail's popover. KID_MUSIC_HEADPHONES is part of the paired
headset's name; KID_MUSIC_VOLUME_CAP limits any Bluetooth output (status enforces it)."""
import json
import os
import subprocess
import sys
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

BASE = os.environ.get("KID_MUSIC_URL", "http://localhost:3679").rstrip("/")


def call(path, body=None, timeout=2.0):
    data = json.dumps(body).encode() if body is not None else (b"" if path.startswith("/player/") else None)
    req = Request(BASE + path, data=data, headers={"Content-Type": "application/json"})
    with urlopen(req, timeout=timeout) as r:
        raw = r.read()
    if not raw:
        return None
    try:
        return json.loads(raw)
    except ValueError:
        return raw.decode(errors="replace").strip()


def folder_playlists(folder, max_age=60):
    """[{label, uri}] in the Spotify folder. The daemon fetches the whole library
    on every call, so the answer is kept between polls; a failed fetch reuses it."""
    cache = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/nonexistent"), "kid-music-playlists.json")
    kept = []
    try:
        with open(cache) as f:
            kept = json.load(f)
        if time.time() - os.path.getmtime(cache) < max_age:
            return kept
    except (OSError, ValueError):
        pass
    try:
        got = call("/library/playlists?limit=500", timeout=10.0)
        want = folder.strip().casefold()
        found = [{"label": p["name"].strip(), "uri": p["uri"]} for p in got["items"]
                 if any(f.strip().casefold() == want for f in p.get("folder") or [])]
    except (OSError, ValueError, TypeError, KeyError):
        return kept
    try:
        with open(cache, "w") as f:
            json.dump(found, f)
    except OSError:
        pass
    return found


MAX_SONGS = 200


def songs(uri):
    """([{uri, name}], loading). The daemon answers from its cache at once and
    fills it in the background, so a later poll has more."""
    try:
        got = call(f"/context/tracks?uri={uri}")
        found = [{"uri": e["uri"], "name": e["track"]["name"]} for e in got["tracks"] if e.get("track")]
        loading = not got["ready"] or got["cached"] < got["length"]
    except (OSError, ValueError, TypeError, KeyError):
        return [], True
    return found[:MAX_SONGS], loading


def run_out(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=25, check=False).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def cap_volume():
    """Turn a Bluetooth output back down to the cap: the limit for their ears."""
    cap = os.environ.get("KID_MUSIC_VOLUME_CAP")
    if not cap or "bluez_output" not in run_out("wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"):
        return
    now = run_out("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@").split()  # "Volume: 0.85"
    if len(now) > 1 and float(now[1]) > float(cap):
        run_out("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", cap)


def headphones(name, tries=5):
    run_out("bluetoothctl", "power", "on")
    paired = [line.split(" ", 2) for line in run_out("bluetoothctl", "devices", "Paired").splitlines()]
    mac = next((p[1] for p in paired if len(p) == 3 and p[0] == "Device" and name in p[2]), None)
    if not mac:
        print(f"kid-music: {name} is not paired", file=sys.stderr)
        return 1
    for _ in range(tries):  # the headset may still be switching on
        if "Connection successful" in run_out("bluetoothctl", "connect", mac):
            time.sleep(2)  # PipeWire takes a moment to make it the output
            cap_volume()
            return 0
        time.sleep(3)
    return 1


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
    if cmd == "headphones":
        return headphones(os.environ.get("KID_MUSIC_HEADPHONES", ""))
    if cmd == "status":
        cap_volume()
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
        out = frame(root, status if isinstance(status, dict) else None, code)
        folder = os.environ.get("KID_MUSIC_FOLDER")
        if root and root.get("playback_ready"):
            found = folder_playlists(folder) if folder else []
            if found:
                out["playlists"] = found
            lists = []
            for p in found or json.loads(os.environ.get("KID_MUSIC_PLAYLISTS") or "[]"):
                entries, loading = songs(p["uri"])
                lists.append({**p, "songs": entries, "loading": loading})
            if lists:
                out["lists"] = lists
                st = status if isinstance(status, dict) and not status.get("stopped") else {}
                out["now"] = {"context": st.get("context_uri"), "track": (st.get("track") or {}).get("uri")}
        print(json.dumps(out, ensure_ascii=False), flush=True)
        return 0
    paths = {"toggle": "/player/playpause", "next": "/player/next"}
    try:
        if cmd in paths:
            call(paths[cmd])
        elif cmd == "play" and len(argv) > 2:
            body = {"uri": argv[2]}
            if len(argv) > 3:
                body["skip_to_uri"] = argv[3]
            call("/player/play", body)
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except OSError as e:
        print(f"kid-music: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
