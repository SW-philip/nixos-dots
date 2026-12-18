"""The weather map's pictures: what each layer draws and where it comes from.

A layer is a transparent W×H picture centred on the location, plus a SMALL×SMALL cut
for the weather popover. The Pinnacle rail stacks them (home/pinnacle/config/rail/radar.lua,
which lists the same ids), so switching one on never redraws the rest.

The "silly" layer replaces the real place names with SILLY's: real towns, funny names.

Names from radar-places.json (if the account has one) are lettered onto the map:
[{"name", "lat", "lon", "dx", "dy"}], dx/dy placing the text relative to the town's dot.
"""

import functools, hashlib, html, io, json, math, os, re, subprocess, sys, time
import urllib.parse, urllib.request, zipfile
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path

LOCATION_JSON = Path.home() / ".config/waybar/weather_location.json"
PLACES_JSON   = Path.home() / ".config/waybar/radar-places.json"
PALETTE       = Path.home() / ".config/waybar/palette.sh"
CACHE_ROOT    = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "waybar" / "radar"

ZOOM  = 7          # RainViewer's free tiles stop at 7
TILE  = 256
W, H  = 1000, 760  # the big map
SMALL = 272        # the popover's pane (ui.lua pane_width)
STYLE = "v3"       # bump when the pictures change, to drop cached ones
SPARE = 600        # s an outdated picture is kept: Snowcap may still be loading it
AA    = 2          # drawn layers are painted this much larger, then scaled down

ESRI      = "https://server.arcgisonline.com/ArcGIS/rest/services/"
BASE_URL  = ESRI + "Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}"
LABEL_URL = ESRI + "Canvas/World_Dark_Gray_Reference/MapServer/tile/{z}/{y}/{x}"
SHADE_URL = ESRI + "Elevation/World_Hillshade_Dark/MapServer/tile/{z}/{y}/{x}"
SHADE_FLAT, SHADE_GAIN = 94, 1.6  # the hillshade's level ground, which must leave the map unchanged
GOES   = "https://mesonet.agron.iastate.edu/cgi-bin/wms/goes/conus_{}.cgi"
GIBS   = "https://gibs.earthdata.nasa.gov/wms/epsg3857/best/wms.cgi"
ALERTS = "https://mapservices.weather.noaa.gov/eventdriven/rest/services/WWA/watch_warn_adv/MapServer"
QUAKES = "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/1.0_week.geojson"
AURORA = "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json"
PLANES = "https://api.adsb.lol/v2/point/{}/{}/250"
ISS    = "https://api.wheretheiss.at/v1/satellites/25544"
BFRO   = "https://www.bfro.net/app/AllReportsKMZ.aspx"

# Real places with funny names, over the default view (Mid-Atlantic to New England): (name, lat, lon).
# The layer drops any that would overlap one before it, so a crowded corner thins itself out.
SILLY = [
    ("Intercourse", 40.0376, -76.1058), ("Blue Ball", 40.1187, -76.0455), ("Bald Friar", 39.7057, -76.2127),
    ("Little Heaven", 39.0418, -75.4566), ("Loveladies", 39.725, -74.1261), ("Cheesequake", 40.4248, -74.2876),
    ("Punxsutawney", 40.9434, -78.9697), ("Slippery Rock", 41.0637, -80.0553), ("Mars", 40.6954, -80.012),
    ("Moon Township", 40.5126, -80.2077), ("Accident", 39.629, -79.3194), ("Frackville", 40.7826, -76.2305),
    ("Throop", 41.4486, -75.6097), ("Wapwallopen", 41.0623, -76.0), ("Shickshinny", 41.1553, -76.1486),
    ("Boring", 39.5, -76.82),
    ("Hurlock", 38.6279, -75.8666), ("Accokeek", 38.6648, -77.0), ("Pocomoke City", 38.0757, -75.5671),
    ("Chincoteague", 37.9335, -75.3718), ("Assawoman", 37.8, -75.4), ("Bumpass", 37.9546, -77.7561),
    ("Hurt", 37.0834, -79.3067), ("Tall Timbers", 38.1, -76.5), ("Welcome", 38.5, -77.1),
    ("Ordinary", 37.4, -76.4), ("Accomac", 37.7168, -75.6674), ("Dewey Beach", 38.69, -75.0775),
    ("Cream Ridge", 40.1273, -74.493), ("Egg Harbor City", 39.5326, -74.6477), ("Ho-Ho-Kus", 40.9984, -74.1043),
    ("Succasunna", 40.8559, -74.6118), ("Hopatcong", 40.9573, -74.6593), ("Mahwah", 41.0887, -74.1437),
    ("Secaucus", 40.7895, -74.0565), ("Ong's Hat", 39.8, -74.5), ("Bivalve", 39.2387, -75.0332),
    ("Manahawkin", 39.695, -74.2584), ("Sea Girt", 40.1332, -74.0307), ("Hicksville", 40.7684, -73.5251),
    ("Ronkonkoma", 40.8154, -73.1126), ("Quogue", 40.824, -72.6014), ("Yaphank", 40.8362, -72.9187),
    ("Wyandanch", 40.7494, -73.3776), ("Painted Post", 42.1617, -77.0944), ("Horseheads", 42.1667, -76.8208),
    ("Skaneateles", 42.9467, -76.4294), ("Cobleskill", 42.6779, -74.4849), ("Kinderhook", 42.3937, -73.7007),
    ("Wappingers Falls", 41.5967, -73.9115), ("Hoosick Falls", 42.9, -73.35), ("Tully", 42.797, -76.1),
    ("Moodus", 41.5026, -72.4515), ("Moosup", 41.7137, -71.8795), ("Naugatuck", 41.4856, -73.0509),
    ("Pawcatuck", 41.3787, -71.8317), ("Cos Cob", 41.0529, -73.597), ("Sandy Hook", 41.417, -73.2807),
    ("Hazardville", 41.9937, -72.5434), ("Ivoryton", 41.3481, -72.4412), ("Bantam", 41.7224, -73.2999),
    ("Chicopee", 42.1487, -72.6079), ("Athol", 42.5959, -72.2269), ("Mashpee", 41.6481, -70.4825),
    ("Assonet", 41.7931, -71.0709), ("Chepachet", 41.9187, -71.6747), ("Quonochontaug", 41.3326, -71.7173),
    ("Woonsocket", 42.0029, -71.5148), ("Nantucket", 41.2835, -70.0995), ("Scituate", 42.1959, -70.7259),
]

# ── Geo ───────────────────────────────────────────────────────────────────────

def lat_lon_to_px(lat, lon, z=ZOOM):
    """Global pixel position at zoom z (web mercator)."""
    n = 2 ** z * TILE
    lr = math.radians(max(-85.0, min(85.0, lat)))
    return (lon + 180) / 360 * n, (1 - math.log(math.tan(lr) + 1 / math.cos(lr)) / math.pi) / 2 * n

def px_to_lat_lon(x, y, z=ZOOM):
    n = 2 ** z * TILE
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / n)))), x / n * 360 - 180

def miles(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (*a, *b))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 7917.6 * math.asin(min(1, math.sqrt(h)))

def bearing(a, b):
    """Degrees clockwise from north, setting off from a along the shortest way to b."""
    la1, lo1, la2, lo2 = map(math.radians, (*a, *b))
    d = lo2 - lo1
    return math.degrees(math.atan2(math.sin(d) * math.cos(la2),
                                   math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(d))) % 360

def compass(deg):
    return ("N", "NE", "E", "SE", "S", "SW", "W", "NW")[round(deg / 45) % 8]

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
    """The W×H window centred on the location, and where its pictures are cached."""
    def __init__(self, lat, lon):
        self.at = (lat, lon)
        px, py = lat_lon_to_px(lat, lon)
        self.left, self.top = int(px) - W // 2, int(py) - H // 2
        self.dir = CACHE_ROOT / f"{STYLE}_{lat:.3f}_{lon:.3f}"

    def xy(self, lat, lon):
        """Position in the picture; outside 0..W, 0..H when off the map."""
        px, py = lat_lon_to_px(lat, lon)
        world = 2 ** ZOOM * TILE
        x = (px - self.left + world / 2 - W / 2) % world - world / 2 + W / 2  # the near side of the date line
        return x, py - self.top

    def inside(self, lat, lon):
        x, y = self.xy(lat, lon)
        return 0 <= x < W and 0 <= y < H

    def bbox(self):
        """EPSG:3857 metres: west, south, east, north."""
        world = 2 ** ZOOM * TILE
        m = lambda v: (v / world - 0.5) * 40075016.685578
        return m(self.left), -m(self.top + H), m(self.left + W), -m(self.top)

# ── Colours and type ──────────────────────────────────────────────────────────

FALLBACK = {"LIGHT": "#e8e7e6", "STAR": "#9fafe9", "UMBRA": "#0a120c", "SUN": "#fadca3",  # palette-lint: ok (missing palette)
            "FLARE": "#f1a8fb", "METEOR": "#a2d9e6"}  # palette-lint: ok (missing palette)

def colour(key, alpha=255):
    value = FALLBACK[key]
    try:
        m = re.search(rf'^(?:export\s+)?{key}="?(#[0-9A-Fa-f]{{6}})', PALETTE.read_text(), re.M)
        value = m.group(1) if m else value
    except OSError:
        pass
    return tuple(int(value[i:i + 2], 16) for i in (1, 3, 5)) + (alpha,)

def places_text():
    try:
        return PLACES_JSON.read_text()
    except OSError:
        return ""

def look():
    """Changes with the theme and the place list; part of a themed layer's file name."""
    return hashlib.sha1((places_text() + "".join(str(colour(k)) for k in FALLBACK)).encode()).hexdigest()[:8]

def places(view):
    """(name, x, y, dx, dy) for each listed place on the map."""
    try:
        found = []
        for p in json.loads(places_text() or "[]"):
            if view.inside(p["lat"], p["lon"]):
                x, y = view.xy(p["lat"], p["lon"])
                found.append((str(p["name"]), x, y, int(p.get("dx", 0)), int(p.get("dy", 0))))
        return found
    except (ValueError, KeyError, TypeError) as e:
        print(f"{PLACES_JSON}: {e}", file=sys.stderr)
        return []

@functools.lru_cache
def font(px):
    from PIL import ImageFont
    path = subprocess.run(["fc-match", "-f", "%{file}", "Noto Sans:semibold"],
                          capture_output=True, text=True, timeout=5).stdout.strip()
    return ImageFont.truetype(path, px * AA)

# ── Network ───────────────────────────────────────────────────────────────────

def get(url, **query):
    if query:
        url += "?" + urllib.parse.urlencode(query)
    req = urllib.request.Request(url, headers={"User-Agent": "waybar-weather/1.0"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.read()

def get_json(url, **query):
    return json.loads(get(url, **query))

def picture(data):
    from PIL import Image
    return Image.open(io.BytesIO(data)).convert("RGBA")

def tiles(view, url, zoom=ZOOM, size=TILE):
    """A tile layer cut to the view. Larger tiles one zoom out cover the same ground in fewer requests."""
    from PIL import Image
    cols = range(view.left // size, (view.left + W - 1) // size + 1)
    rows = range(view.top // size, (view.top + H - 1) // size + 1)
    spots = [(x, y) for y in rows for x in cols if 0 <= y < 2 ** zoom]
    out = Image.new("RGBA", (W, H))
    with ThreadPoolExecutor(6) as pool:
        datas = pool.map(lambda s: get(url.format(z=zoom, x=s[0] % 2 ** zoom, y=s[1])), spots)
        for (x, y), data in zip(spots, datas):
            out.paste(picture(data), (x * size - view.left, y * size - view.top))
    return out

def wms(view, url, layers, **more):
    return picture(get(url, service="WMS", request="GetMap", version="1.1.1", styles="", format="image/png",
                       transparent="true", srs="EPSG:3857", width=W, height=H,
                       bbox=",".join(f"{v:.1f}" for v in view.bbox()), layers=layers, **more))

def faded(im, alpha):
    im.putalpha(im.getchannel("A").point(lambda a: int(a * alpha)))
    return im

# ── Drawing ───────────────────────────────────────────────────────────────────

class Pen:
    """Draws in map pixels on an AA-times canvas. offset: the canvas's corner on the map."""
    def __init__(self, w=W, h=H, offset=(0, 0)):
        from PIL import Image, ImageDraw
        self.w, self.h, self.offset = w, h, offset
        self.im = Image.new("RGBA", (w * AA, h * AA))
        self.draw = ImageDraw.Draw(self.im)

    def pt(self, x, y):
        return (x - self.offset[0]) * AA, (y - self.offset[1]) * AA

    def ring(self, x, y, r, fill=None, line=None, width=1):
        (a, b), (c, d) = self.pt(x - r, y - r), self.pt(x + r, y + r)
        self.draw.ellipse((a, b, c, d), fill=fill, outline=line, width=width * AA)

    def shape(self, points, x, y, turn=0, scale=1.0, fill=None, line=None):
        """points around (0, 0), north up, turned clockwise and put at x, y."""
        c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
        pts = [self.pt(x + scale * (px * c - py * s), y + scale * (px * s + py * c)) for px, py in points]
        self.draw.polygon(pts, fill=fill, outline=line, width=AA)

    def word(self, x, y, text, fill, px=12, anchor="la"):
        self.draw.text(self.pt(x, y), text, fill=fill, font=font(px), anchor=anchor,
                       stroke_width=2 * AA, stroke_fill=colour("UMBRA"))

    def done(self):
        from PIL import Image
        return self.im.resize((self.w, self.h), Image.Resampling.LANCZOS)

def small_cut(im):
    x, y = (W - SMALL) // 2, (H - SMALL) // 2
    return im.crop((x, y, x + SMALL, y + SMALL))

def stamp(t):
    return datetime.fromtimestamp(t).strftime("%-I:%M%p").lower()

# ── Layers: view → (big picture, note) or (big, note, small) ──────────────────

def terrain(view):
    """The flat map, lit and darkened by the hillshade's slopes."""
    from PIL import ImageChops
    flat = tiles(view, BASE_URL).convert("RGB")
    slope = tiles(view, SHADE_URL).convert("RGB").point(
        lambda v: max(0, min(255, int(128 + (v - SHADE_FLAT) * SHADE_GAIN))))
    return ImageChops.add(flat, slope, 1, -128).convert("RGBA"), ""

def on_dark(im):
    from PIL import Image
    out = Image.new("RGBA", im.size, (12, 13, 16, 255))
    out.alpha_composite(im)
    return out

def lights(view):
    return on_dark(wms(view, GIBS, "VIIRS_Black_Marble")), "NASA's cloudless night"

def infrared(view):
    return on_dark(wms(view, GOES.format("ir"), "goes_conus_ir")), f"Red is the tallest cloud · {stamp(time.time())}"

def vapor(view):
    return on_dark(wms(view, GOES.format("wv"), "goes_conus_wv")), f"Yellow air is dry, white damp · {stamp(time.time())}"

def labels(view):
    """Place names, then the location's own dot."""
    pen, ink = Pen(), colour("STAR")
    for name, x, y, dx, dy in places(view):
        pen.ring(x, y, 2.5, fill=ink)
        pen.word(x + dx, y + dy, name, ink)
    pen.ring(W / 2, H / 2, 4, fill=colour("LIGHT"), line=colour("UMBRA"))
    out = tiles(view, LABEL_URL)
    out.alpha_composite(pen.done())
    return out, ""

def silly(view):
    """The real names left off: funny ones on the same ground, then the location's own dot."""
    pen, ink = Pen(), colour("STAR")
    given = SILLY
    boxes = []
    for name, lat, lon in given:
        if not view.inside(lat, lon):
            continue
        x, y = view.xy(lat, lon)
        wide = pen.draw.textlength(name, font=font(12)) / AA
        left = x + 6 + wide > W - 4
        tx = x - 6 - wide if left else x + 6
        box = (tx - 3, y - 17, tx + wide + 3, y - 1)
        if any(box[0] < b[2] and b[0] < box[2] and box[1] < b[3] and b[1] < box[3] for b in boxes):
            continue
        boxes.append(box)
        pen.ring(x, y, 2.5, fill=ink)
        pen.word(tx, y - 17, name, ink)
    pen.ring(W / 2, H / 2, 4, fill=colour("LIGHT"), line=colour("UMBRA"))
    return pen.done(), ""

def sea(view):
    """The daily analysis runs two or three days behind."""
    for ago in (1, 2, 3, 4):
        day = datetime.now(timezone.utc) - timedelta(days=ago)
        im = wms(view, GIBS, "GHRSST_L4_MUR_Sea_Surface_Temperature", time=day.strftime("%Y-%m-%d"))
        if im.getchannel("A").getbbox():
            return faded(im, 0.75), f"Blue is cold, red is warm · {day:%-d %b}"
    return im, "No sea on this map"

def alerts(view):
    box = ",".join(f"{v:.1f}" for v in view.bbox())
    im = picture(get(ALERTS + "/export", bbox=box, bboxSR=3857, imageSR=3857, size=f"{W},{H}", format="png32",
                     transparent="true", layers="show:1", f="image"))
    rows = get_json(ALERTS + "/1/query", where="1=1", geometry=box, geometryType="esriGeometryEnvelope", inSR=3857,
                    outFields="prod_type", returnGeometry="false", returnDistinctValues="true", f="json")["features"]
    names = sorted({r["attributes"]["prod_type"] for r in rows},
                   key=lambda n: (not n.endswith("Warning"), not n.endswith("Watch"), n))
    more = f" +{len(names) - 2} more" if len(names) > 2 else ""
    return faded(im, 0.55), ", ".join(names[:2]) + more if names else "All quiet"

def quakes(view):
    pen, seen, near = Pen(), 0, None
    for f in get_json(QUAKES)["features"]:
        lon, lat = f["geometry"]["coordinates"][:2]
        mag = f["properties"]["mag"] or 0
        away = miles(view.at, (lat, lon))
        if near is None or away < near[0]:
            near = (away, mag)
        if view.inside(lat, lon):
            x, y = view.xy(lat, lon)
            seen += 1
            pen.ring(x, y, 4 + mag * 3, fill=colour("FLARE", 60), line=colour("FLARE"), width=2)
            pen.word(x, y, f"{mag:.1f}", colour("LIGHT"), 11, "mm")
    where = f"nearest {near[0]:,.0f} mi, M{near[1]:.1f}" if near else "none anywhere, somehow"
    return pen.done(), f"{seen or 'None'} this week · {where}"

def aurora(view):
    """NOAA's chance of seeing it overhead, on a 1° grid."""
    from PIL import Image
    grid = {(lon, lat): v for lon, lat, v in get_json(AURORA)["coordinates"]}
    def chance(lat, lon):
        lon %= 360
        x, y = math.floor(lon), math.floor(lat)
        fx, fy = lon - x, lat - y
        at = lambda i, j: grid.get(((x + i) % 360, y + j), 0)
        return ((at(0, 0) * (1 - fx) + at(1, 0) * fx) * (1 - fy) + (at(0, 1) * (1 - fx) + at(1, 1) * fx) * fy)
    step = 20
    haze = Image.new("L", (W // step, H // step))
    haze.putdata([min(200, int(chance(*px_to_lat_lon(view.left + (i + 0.5) * step, view.top + (j + 0.5) * step)) * 5))
                  for j in range(H // step) for i in range(W // step)])
    im = Image.new("RGBA", (W, H), (90, 255, 160, 0))
    im.putalpha(haze.resize((W, H), Image.Resampling.BICUBIC))
    north = view.at[0] >= 0
    best, lat = max((v, lat) for (_, lat), v in grid.items() if (lat >= 0) == north)
    return im, f"{chance(*view.at):.0f}% overhead · best {best}% at {abs(lat)}°{'N' if north else 'S'}"

PLANE = [(0, -8), (1.5, -3), (8, 2), (8, 4), (1.5, 2), (1, 6), (3.5, 8), (3.5, 9),
         (0, 8), (-3.5, 9), (-3.5, 8), (-1, 6), (-1.5, 2), (-8, 4), (-8, 2), (-1.5, -3)]

def planes(view):
    """adsb.lol only gets the location rounded to half a degree."""
    spot = [round(v * 2) / 2 for v in view.at]
    up = []
    for p in get_json(PLANES.format(*spot)).get("ac") or []:
        if "lat" in p and p.get("alt_baro") != "ground" and view.inside(p["lat"], p["lon"]):
            up.append((miles(view.at, (p["lat"], p["lon"])), p))
    up.sort(key=lambda e: e[0])
    name = lambda p: (p.get("flight") or p.get("r") or "someone").strip() or "someone"
    pen = Pen()
    for _, p in reversed(up):
        x, y = view.xy(p["lat"], p["lon"])
        pen.shape(PLANE, x, y, p.get("track") or 0, 0.9, colour("SUN"), colour("UMBRA"))
    named = []  # the nearest dozen with room for a name
    for _, p in up:
        x, y = view.xy(p["lat"], p["lon"])
        if len(named) < 12 and all(abs(x - a) > 60 or abs(y - b) > 14 for a, b in named):
            named.append((x, y))
            pen.word(x + 9, y - 6, name(p), colour("LIGHT"), 10)
    if not up:
        return pen.done(), "Empty skies"
    away, p = up[0]
    alt = p.get("alt_baro")
    high = f" at {alt:,} ft" if isinstance(alt, int) else ""
    return pen.done(), f"{len(up)} up · {name(p)} {away:.0f} mi off{high}"

def iss(view):
    """Where it is, or an arrow on the edge of each picture pointing to it."""
    d = get_json(ISS)
    at = (d["latitude"], d["longitude"])
    away, turn = miles(view.at, at), bearing(view.at, at)
    def paint(w, h):
        pen = Pen(w, h, ((W - w) / 2, (H - h) / 2))
        x, y = view.xy(*at)
        if abs(x - W / 2) < w / 2 - 12 and abs(y - H / 2) < h / 2 - 12:
            for side in (-1, 1):
                pen.shape([(4 * side, -6), (12 * side, -6), (12 * side, 6), (4 * side, 6)], x, y,
                          fill=colour("METEOR"), line=colour("UMBRA"))
            pen.ring(x, y, 5, fill=colour("LIGHT"), line=colour("UMBRA"))
            pen.word(x, y + 10, "ISS", colour("LIGHT"), 11, "ma")
            return pen.done()
        dx, dy = math.sin(math.radians(turn)), -math.cos(math.radians(turn))
        reach = min((w / 2 - 14) / max(abs(dx), 1e-6), (h / 2 - 14) / max(abs(dy), 1e-6))
        pen.shape([(0, -10), (8, 8), (0, 4), (-8, 8)], W / 2 + dx * reach, H / 2 + dy * reach, turn,
                  fill=colour("METEOR"), line=colour("UMBRA"))
        pen.word(W / 2 + dx * (reach - 24), H / 2 + dy * (reach - 24), "ISS", colour("LIGHT"), 11, "mm")
        return pen.done()
    return paint(W, H), f"{away:,.0f} mi {compass(turn)}, doing {d['velocity'] / 1.609344:,.0f} mph", paint(SMALL, SMALL)

def sightings():
    """[lat, lon, class, date], from BFRO's own map file; asked for once a month."""
    cache = CACHE_ROOT / "bigfoot.json"
    if cache.exists() and time.time() - cache.stat().st_mtime < 30 * 86400:
        return json.loads(cache.read_text())
    kmz = zipfile.ZipFile(io.BytesIO(get(BFRO)))
    info = next(i for i in kmz.infolist() if i.filename.endswith(".kml"))
    if info.file_size > 50_000_000:
        raise ValueError("BFRO's file is implausibly big")
    found = []
    for mark in kmz.read(info).decode("utf-8", "replace").split("<Placemark>")[1:]:
        spot = re.search(r"<Point>.*?<coordinates>\s*(-?[\d.]+),(-?[\d.]+)", mark, re.S)
        if spot:
            kind = re.search(r"<styleUrl>#([abc])", mark)
            name = re.search(r"<name>(.*?)</name>", mark, re.S)
            found.append([float(spot[2]), float(spot[1]), kind[1] if kind else "c",
                          html.unescape(name[1]).strip() if name else ""])
    if not found:
        raise ValueError("no sightings in BFRO's file")
    write(cache, json.dumps(found).encode())
    return found

SOLE = [(-2.6, -3), (-1, -4.2), (1.6, -4), (3, -2.2), (2.6, 1), (2, 4), (1.6, 6.6), (0, 7.6), (-1.6, 6.6), (-1.6, 3), (-2.6, 0)]
TOES = [(-2.6, -6.2, 1.5), (-0.4, -6.8, 1.1), (1.4, -6.3, 1.0), (2.9, -5.3, 0.9), (4.0, -4.0, 0.8)]

def bigfoot(view):
    """Class A (a clear look) brightest, then B, then hearsay."""
    inks = {"a": colour("FLARE"), "b": colour("STAR", 220), "c": colour("LIGHT", 130)}
    pen, seen, near = Pen(), 0, None
    for lat, lon, kind, when in sorted(sightings(), key=lambda s: s[2], reverse=True):
        away = miles(view.at, (lat, lon))
        if near is None or away < near[0]:
            near = (away, when)
        if view.inside(lat, lon):
            seen += 1
            x, y = view.xy(lat, lon)
            pen.shape(SOLE, x, y, 12, 1, inks[kind], colour("UMBRA"))
            for tx, ty, r in TOES:
                pen.ring(x + tx + 1.2, y + ty, r, fill=inks[kind])
    return pen.done(), f"{seen:,} sightings · nearest {near[0]:.0f} mi, {near[1]}"

# id: (seconds a picture stays good, what draws it)
LAYERS = {
    "terrain": (7 * 86400, terrain), "lights": (30 * 86400, lights),
    "infrared": (600, infrared), "vapor": (600, vapor),
    "labels": (7 * 86400, labels), "silly": (7 * 86400, silly),
    "sea": (12 * 3600, sea), "alerts": (300, alerts),
    "planes": (12, planes), "quakes": (900, quakes), "aurora": (900, aurora), "iss": (8, iss),
    "bigfoot": (30 * 86400, bigfoot),
}
THEMED = {"labels", "silly", "planes", "quakes", "iss", "bigfoot"}

# ── Cache ─────────────────────────────────────────────────────────────────────

def write(path, data):
    """Whole or not at all: Snowcap dies on an image it can't decode."""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    tmp.write_bytes(data)
    tmp.replace(path)

def png(im):
    buf = io.BytesIO()
    im.save(buf, "PNG", compress_level=3)
    return buf.getvalue()

def save(view, stem, im, small=None):
    """Two new files; a picture is never rewritten, since Snowcap caches by path."""
    big, cut = view.dir / f"{stem}.png", view.dir / f"{stem}.small.png"
    write(big, png(im))
    write(cut, png(small or small_cut(im)))
    return {"big": str(big), "small": str(cut)}

def key_of(name):
    return f"{name}-{look()}" if name in THEMED else name

def cached(view, name):
    """The layer as last drawn, or None: {id, big, small, note, time}."""
    try:
        d = json.loads((view.dir / f"{key_of(name)}.json").read_text())
        return d if os.path.exists(d["big"]) and os.path.exists(d["small"]) else None
    except (OSError, ValueError, KeyError):
        return None

def fresh(view, name):
    """The layer, drawn again if it's out of date."""
    age, make = LAYERS[name]
    have, now = cached(view, name), time.time()
    if have and now - have["time"] < age:
        return have
    made = make(view)
    key = key_of(name)
    out = {"id": name, "note": made[1], "time": now,
           **save(view, f"{key}_{time.time_ns() // 1_000_000}", made[0], made[2] if len(made) > 2 else None)}
    write(view.dir / f"{key}.json", json.dumps(out).encode())
    for old in view.dir.glob(f"{name}*_*.png"):
        if str(old) not in (out["big"], out["small"]) and now - old.stat().st_mtime > SPARE:
            old.unlink(missing_ok=True)
    return out
