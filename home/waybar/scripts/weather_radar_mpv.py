#!/usr/bin/env python3
"""Cache the weather map's pictures (radar_layers.py), or play the radar in mpv.

Modes:
  (no args)        — play the cached radar in mpv, or close it if it's open
  --cache          — fetch the plain map and any new RainViewer frames
  --layers a,b,c   — bring those layers up to date, printing one JSON line for each as
                     it's ready: {id, big, small, note} or {id, error}

The map follows weather.py's chosen location (weather_location.json). Each location
caches into its own directory, so switching never replays another place's frames.
weather.py starts radar-cache.service when the location changes.
"""

import json, os, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor, as_completed

import radar_layers as layers
from radar_layers import CACHE_ROOT, View

FRAMES_API = 12        # pull all available frames from the API each run
KEEP_AGE   = 8 * 3600  # prune frames, and other locations' caches, older than 8 h
FRAME_S    = 0.25      # seconds per frame in mpv
RAINVIEWER = "https://api.rainviewer.com/public/weather-maps.json"

def frames(view):
    """This location's cached frames as (unix time, path), oldest first."""
    out = []
    for f in view.dir.glob("frame_*.png"):
        stamp = f.stem.split("_")[1]
        if stamp.isdigit():  # not frame_N.small
            out.append((int(stamp), f))
    return sorted(out)[-FRAMES_API:]

def prune(view):
    now = time.time()
    for f in view.dir.glob("frame_*.png"):
        if now - int(f.name.split("_")[1].split(".")[0]) > KEEP_AGE:
            f.unlink(missing_ok=True)
    for entry in CACHE_ROOT.iterdir():
        if entry.is_dir() and entry != view.dir and now - entry.stat().st_mtime > KEEP_AGE:
            shutil.rmtree(entry, ignore_errors=True)

def do_cache(view):
    view.dir.mkdir(parents=True, exist_ok=True)
    os.utime(view.dir)  # marks this location in use, for prune
    prune(view)
    for name in ("terrain", "labels"):
        layers.fresh(view, name)
    api = layers.get_json(RAINVIEWER)
    have = {t for t, _ in frames(view)}
    for fr in reversed(api["radar"]["past"][-FRAMES_API:]):  # newest first: it's the one on show
        if fr["time"] in have:
            continue
        try:
            url = f"{api['host']}{fr['path']}/512/{{z}}/{{x}}/{{y}}/4/1_1.png"
            layers.save(view, f"frame_{fr['time']}", layers.tiles(view, url, layers.ZOOM - 1, 512))
        except Exception as e:
            print(f"frame ts={fr['time']} failed: {e}", file=sys.stderr)

def do_layers(view, names):
    def one(name):
        try:
            return layers.fresh(view, name)
        except Exception as e:
            print(f"layer {name}: {e}", file=sys.stderr)
            return {"id": name, "error": "Couldn't fetch this"}
    names = [n for n in names if n in layers.LAYERS]
    with ThreadPoolExecutor(max(1, len(names))) as pool:
        for job in as_completed([pool.submit(one, n) for n in names]):
            print(json.dumps(job.result()), flush=True)

def flatten(view):
    """The frames laid on the map, for mpv, which shows one picture at a time."""
    from PIL import Image
    base, names = (Image.open(layers.fresh(view, n)["big"]).convert("RGBA") for n in ("terrain", "labels"))
    out = []
    shutil.rmtree(view.dir / "mpv", ignore_errors=True)
    for stamp, path in frames(view):
        im = base.copy()
        im.alpha_composite(Image.open(path).convert("RGBA"))
        im.alpha_composite(names)
        flat = view.dir / "mpv" / f"{stamp}.png"
        layers.write(flat, layers.png(im))
        out.append(flat)
    return out

def do_play(view):
    if subprocess.run(["pgrep", "-f", "wayland-app-id=weather-radar"],
                      capture_output=True).returncode == 0:
        subprocess.run(["pkill", "-f", "wayland-app-id=weather-radar"])
        sys.exit(0)

    if not frames(view):
        print("No frames for this location yet — fetching now…", file=sys.stderr)
        do_cache(view)
    flat = flatten(view)
    if not flat:
        print("No frames available", file=sys.stderr)
        sys.exit(1)

    with tempfile.NamedTemporaryFile(mode="w", suffix=".txt",
                                     prefix="radar_pl_", delete=False) as pl:
        pl.write("\n".join(map(str, flat)) + "\n")
        playlist = pl.name

    os.execvp("mpv", [
        "mpv",
        "--wayland-app-id=weather-radar",
        "--title=Weather Radar",
        "--loop-playlist=inf",
        f"--image-display-duration={FRAME_S}",
        "--no-terminal",
        "--force-window",
        "--no-resume-playback",
        "--autofit=35%",
        f"--playlist={playlist}",
    ])

if __name__ == "__main__":
    view = View(*layers.get_location())
    if "--cache" in sys.argv:
        do_cache(view)
    elif "--layers" in sys.argv:
        do_layers(view, sys.argv[sys.argv.index("--layers") + 1].split(","))
    else:
        do_play(view)
