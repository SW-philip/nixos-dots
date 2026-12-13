#!/usr/bin/env python3
"""Pre-cache and display RainViewer radar as an mpv animation.

Modes:
  (no args)  — open cached frames in mpv, toggle if already running
  --cache    — download any new frames and composite them into the cache

The view follows weather.py's chosen location (weather_location.json): a VIEW×VIEW
crop centred on it, marked with a dot. Each location caches into its own directory,
so switching never replays another place's frames. weather.py starts
radar-cache.service when the location changes.

The map is terrain-shaded, and names from radar-places.json (if the account has
one) are lettered onto it: [{"name", "lat", "lon", "dx", "dy"}], dx/dy placing
the text relative to the town's dot.
"""

import hashlib, json, math, os, re, shutil, subprocess, sys, tempfile, time, urllib.request
from pathlib import Path

LOCATION_JSON = Path.home() / ".config/waybar/weather_location.json"
PLACES_JSON   = Path.home() / ".config/waybar/radar-places.json"
CACHE_ROOT    = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "waybar" / "radar"

ZOOM       = 7      # RainViewer's free tiles stop at 7
TILE       = 256
GRID       = 3      # 3×3 tiles around the location's tile: any VIEW crop centred on it fits
VIEW       = 512    # matches the weather-radar window rule (home/pinnacle/config/rules.lua)
FRAMES_API = 12     # pull all available frames from the API each run
KEEP_AGE   = 8 * 3600  # prune frames, and other locations' caches, older than 8 h
BASE_AGE   = 7 * 86400
FRAME_S    = 0.25   # seconds per frame in mpv

# Esri's dark gray canvas: no key (CARTO's dark_all started requiring one). Note {y}/{x}.
ESRI      = "https://server.arcgisonline.com/ArcGIS/rest/services/Canvas"
BASE_URL  = ESRI + "/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}"
LABEL_URL = ESRI + "/World_Dark_Gray_Reference/MapServer/tile/{z}/{y}/{x}"
SHADE_URL = ("https://server.arcgisonline.com/ArcGIS/rest/services/Elevation/"
             "World_Hillshade_Dark/MapServer/tile/{z}/{y}/{x}")
SHADE_FLAT = 94    # the hillshade's level ground, which must leave the map unchanged
SHADE_GAIN = 1.6
STYLE      = 2     # bump when the map's look changes, to drop cached frames
PALETTE   = Path.home() / ".config/waybar/palette.sh"

def colour(key, fallback):
    """A palette.sh colour in ffmpeg's 0xRRGGBB form."""
    try:
        m = re.search(rf'^(?:export\s+)?{key}="?(#[0-9A-Fa-f]{{6}})', PALETTE.read_text(), re.M)
        if m:
            return "0x" + m.group(1)[1:]
    except OSError:
        pass
    return fallback

def dot_colour():
    return colour("LIGHT", "white") + "@0.9"  # palette-lint: ok (missing-palette fallback)

def name_colours():
    return (colour("STAR", "orange"),   # palette-lint: ok (missing-palette fallback)
            colour("UMBRA", "black"))   # palette-lint: ok (missing-palette fallback)

def places_text():
    try:
        return PLACES_JSON.read_text()
    except OSError:
        return ""

# ── Geo ───────────────────────────────────────────────────────────────────────

def lat_lon_to_px(lat, lon, z):
    """Global pixel position at zoom z (web mercator)."""
    n = 2 ** z * TILE
    lr = math.radians(lat)
    x = (lon + 180) / 360 * n
    y = (1 - math.log(math.tan(lr) + 1 / math.cos(lr)) / math.pi) / 2 * n
    return x, y

def get_location():
    """Same choice as weather.py's resolve_location, falling back to the first saved."""
    try:
        cfg = json.loads(LOCATION_JSON.read_text())
        saved = cfg.get("SAVED_LOCATIONS", [])
        use = cfg.get("USE_LOCATION")
        for loc in saved:
            if loc["name"] == use:
                return float(loc["lat"]), float(loc["lon"])
        if saved:
            return float(saved[0]["lat"]), float(saved[0]["lon"])
    except Exception:
        pass
    return 40.13, -75.37

class View:
    """Where the location sits: the tile grid to fetch and the crop out of it."""
    def __init__(self, lat, lon):
        px, py = lat_lon_to_px(lat, lon, ZOOM)
        cx, cy = int(px // TILE), int(py // TILE)
        self.ox, self.oy = cx - GRID // 2, cy - GRID // 2
        self.crop_x = int(px - self.ox * TILE) - VIEW // 2
        self.crop_y = int(py - self.oy * TILE) - VIEW // 2
        look = f"{STYLE}{places_text()}{dot_colour()}{name_colours()}"
        tag = hashlib.sha1(look.encode()).hexdigest()[:8]
        self.dir = CACHE_ROOT / f"z{ZOOM}_{lat:.3f}_{lon:.3f}_{tag}"

    def places(self):
        """(name, x, y, dx, dy) for each listed place inside the view."""
        try:
            found = []
            for p in json.loads(places_text() or "[]"):
                px, py = lat_lon_to_px(p["lat"], p["lon"], ZOOM)
                x = int(px - self.ox * TILE) - self.crop_x
                y = int(py - self.oy * TILE) - self.crop_y
                if 0 <= x < VIEW and 0 <= y < VIEW:
                    found.append((str(p["name"]), x, y, int(p.get("dx", 0)), int(p.get("dy", 0))))
            return found
        except (ValueError, KeyError, TypeError) as e:
            print(f"{PLACES_JSON}: {e}", file=sys.stderr)
            return []

    def tiles(self):
        for row in range(GRID):
            for col in range(GRID):
                yield col, row, self.ox + col, self.oy + row

    @property
    def crop(self):
        return f"crop={VIEW}:{VIEW}:{self.crop_x}:{self.crop_y}"

# ── Network ───────────────────────────────────────────────────────────────────

def fetch(url, dest):
    req = urllib.request.Request(url, headers={"User-Agent": "waybar-weather/1.0"})
    with urllib.request.urlopen(req, timeout=15) as r, open(dest, "wb") as f:
        f.write(r.read())

def fetch_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": "waybar-weather/1.0"})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read())

# ── Image ops ─────────────────────────────────────────────────────────────────

def ffmpeg(*args):
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", *args], check=True)

def stitch_filter(first, label):
    """filter_complex for a GRID×GRID mosaic of inputs first.. into [label]."""
    parts = []
    for row in range(GRID):
        ins = "".join(f"[{first + row * GRID + col}:v]" for col in range(GRID))
        parts.append(f"{ins}hstack=inputs={GRID}[r{label}{row}]")
    rows = "".join(f"[r{label}{row}]" for row in range(GRID))
    parts.append(f"{rows}vstack=inputs={GRID}[{label}]")
    return parts

def layer(view, url, dest, tmp):
    """Fetch a map layer's tiles, stitch them and crop to the view."""
    paths = []
    for col, row, x, y in view.tiles():
        p = Path(tmp) / f"{dest.stem}_{col}_{row}"
        fetch(url.format(z=ZOOM, x=x, y=y), p)
        paths.append(p)
    inputs = [a for p in paths for a in ("-i", str(p))]
    f = stitch_filter(0, "m") + [f"[m]{view.crop},format=rgba[out]"]
    ffmpeg(*inputs, "-filter_complex", ";".join(f), "-map", "[out]", str(dest))

def shade(flat, hill, dest):
    """Light and darken the flat map by the hillshade's slopes."""
    ffmpeg("-i", str(flat), "-i", str(hill), "-filter_complex",
           "[1:v]format=gbrp,lutrgb=" +
           ":".join(f"{c}='clip(128+(val-{SHADE_FLAT})*{SHADE_GAIN},0,255)'" for c in "rgb") +
           "[h];[0:v]format=gbrp[m];[m][h]blend=all_mode=grainmerge,format=rgba[out]",
           "-map", "[out]", str(dest))

def letter(view, labels, dest, tmp):
    """The place list's dots and names, on the label layer."""
    ink, edge = name_colours()
    steps = []
    for i, (name, x, y, dx, dy) in enumerate(view.places()):
        text = Path(tmp) / f"name_{i}"  # textfile: no filtergraph escaping
        text.write_text(name)
        steps.append(f"drawbox=x={x - 2}:y={y - 2}:w=5:h=5:color={ink}:t=fill:replace=1")
        steps.append(f"drawtext=textfile={text}:expansion=none:font=Sans:fontsize=12:"
                     f"fontcolor={ink}:borderw=2:bordercolor={edge}:x={x + dx}:y={y + dy}")
    ffmpeg("-i", str(labels), "-vf", ",".join(["format=rgba", *steps]), str(dest))

def map_layers(view):
    base, labels = view.dir / "base.png", view.dir / "labels.png"
    stale = lambda p: not p.exists() or time.time() - p.stat().st_mtime > BASE_AGE
    if stale(base) or stale(labels):
        with tempfile.TemporaryDirectory(prefix="radar_base_") as tmp:
            flat, hill, plain = (Path(tmp) / f"{n}.png" for n in ("flat", "hill", "plain"))
            layer(view, BASE_URL, flat, tmp)
            layer(view, SHADE_URL, hill, tmp)
            shade(flat, hill, base)
            layer(view, LABEL_URL, plain, tmp)
            letter(view, plain, labels, tmp)
    return base, labels

def frame(view, base, labels, radar_tiles, dest):
    """base, then radar, then place names, then the location dot."""
    inputs = [a for p in radar_tiles for a in ("-i", str(p))]
    n = len(radar_tiles)
    c = VIEW // 2
    f = stitch_filter(0, "rad") + [
        f"[rad]{view.crop}[radc]",
        f"[{n}:v][radc]overlay=format=auto[a]",
        f"[a][{n + 1}:v]overlay=format=auto[b]",
        f"[b]drawbox=x={c - 3}:y={c - 3}:w=7:h=7:color={dot_colour()}:t=fill[out]",
    ]
    ffmpeg(*inputs, "-i", str(base), "-i", str(labels),
           "-filter_complex", ";".join(f), "-map", "[out]", str(dest))

# ── Cache mode ────────────────────────────────────────────────────────────────

def prune(view):
    now = time.time()
    for f in view.dir.glob("frame_*.png"):
        try:
            if now - int(f.stem.split("_")[1]) > KEEP_AGE:
                f.unlink()
        except (ValueError, IndexError):
            pass
    for entry in CACHE_ROOT.iterdir():
        if entry == view.dir:
            continue
        if entry.is_file():  # the flat layout from before per-location dirs
            entry.unlink(missing_ok=True)
        elif now - entry.stat().st_mtime > KEEP_AGE:
            shutil.rmtree(entry, ignore_errors=True)

def do_cache(view):
    view.dir.mkdir(parents=True, exist_ok=True)
    os.utime(view.dir)  # marks this location in use, for prune
    base, labels = map_layers(view)

    api    = fetch_json("https://api.rainviewer.com/public/weather-maps.json")
    host   = api["host"]
    frames = api["radar"]["past"][-FRAMES_API:]

    prune(view)

    for fr in frames:
        ts   = fr["time"]
        dest = view.dir / f"frame_{ts}.png"
        if dest.exists():
            continue
        with tempfile.TemporaryDirectory(prefix="radar_dl_") as tmp:
            try:
                tiles = []
                for col, row, x, y in view.tiles():
                    tile = Path(tmp) / f"r_{col}_{row}.png"
                    fetch(f"{host}{fr['path']}/{TILE}/{ZOOM}/{x}/{y}/4/1_1.png", tile)
                    tiles.append(tile)
                frame(view, base, labels, tiles, dest)
            except Exception as e:
                print(f"frame ts={ts} failed: {e}", file=sys.stderr)
                dest.unlink(missing_ok=True)

# ── Play mode ─────────────────────────────────────────────────────────────────

def do_play(view):
    if subprocess.run(["pgrep", "-f", "wayland-app-id=weather-radar"],
                      capture_output=True).returncode == 0:
        subprocess.run(["pkill", "-f", "wayland-app-id=weather-radar"])
        sys.exit(0)

    frames = sorted(view.dir.glob("frame_*.png"))
    if not frames:
        print("No frames for this location yet — fetching now…", file=sys.stderr)
        do_cache(view)
        frames = sorted(view.dir.glob("frame_*.png"))
    if not frames:
        print("No frames available", file=sys.stderr)
        sys.exit(1)

    with tempfile.NamedTemporaryFile(mode="w", suffix=".txt",
                                     prefix="radar_pl_", delete=False) as pl:
        pl.write("\n".join(str(f) for f in frames) + "\n")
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
    view = View(*get_location())
    if "--cache" in sys.argv:
        do_cache(view)
    else:
        do_play(view)
