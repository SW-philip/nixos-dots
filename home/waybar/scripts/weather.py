#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
Waybar Weather script

Features
--------
* Reads a colour palette from ~/.config/waybar/palette.sh
* Caches state (default / forecast) in $XDG_CACHE_HOME
* Location managed via ~/.config/waybar/weather_location.json
* All UI via menu --dmenu (Wayland native, no zenity/GTK dialogs)
* Auto-detect disabled — VPN makes IP geolocation useless.
  If no saved location is set, prompts immediately to add one.
* Middle-click to switch or add locations. Right-click opens radar.
"""

import json
import os
import pathlib
import random
import re
import subprocess
import sys
import time
import unicodedata
from collections import defaultdict
from datetime import date as date_type, datetime, timezone
from typing import Dict, List, Optional, Tuple

import requests

import weather_mood as mood  # sibling module; the scripts dir is on sys.path[0]
import weather_radar_mpv as radar

# ──────────────────────────────────────────────────────────────────────
# Configuration
# ──────────────────────────────────────────────────────────────────────
HOME       = pathlib.Path.home()
CACHE_DIR  = HOME / ".cache"
CACHE_DIR.mkdir(parents=True, exist_ok=True)

STATE_FILE = CACHE_DIR / "weather_state"
if not STATE_FILE.exists():
    STATE_FILE.write_text("default")
STATE = STATE_FILE.read_text().strip()   # "default" | "forecast"

FORECAST_CACHE_FILE = CACHE_DIR / "weather_forecast_cache.json"
FORECAST_CACHE_TTL  = 3600  # seconds; refresh hourly
AIR_CACHE_FILE      = CACHE_DIR / "weather_air_cache.json"

PALETTE_FILE    = HOME / ".config/waybar/palette.sh"
LOCATION_CONFIG = HOME / ".config/waybar/weather_location.json"
SNARK_FILE      = HOME / ".config/waybar/snark.json"

UNITS   = "imperial"
API_KEY = os.environ.get("OPENWEATHERMAP_API_KEY", "")

# ──────────────────────────────────────────────────────────────────────
# Palette
# ──────────────────────────────────────────────────────────────────────
def load_palette(path: pathlib.Path) -> Dict[str, str]:
    palette: Dict[str, str] = {}
    try:
        for line in path.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            # Strip bash 'export ' prefix
            if k.startswith("export "):
                k = k[len("export "):].strip()
            # Extract value: grab the quoted content if present, else strip trailing comments
            v_raw = v.strip()
            m = re.match(r'^["\']([^"\']*)["\']', v_raw)
            if m:
                v_clean = m.group(1)
            else:
                v_clean = re.sub(r'\s+#.*$', '', v_raw).strip()
            palette[k] = v_clean
        for _ in range(3):
            for k, v in palette.items():
                palette[k] = re.sub(
                    r"\$(\w+)",
                    lambda m: palette.get(m.group(1), m.group(0)),
                    v,
                )
        # Replace any still-unresolved $VAR references with a safe fallback color
        # so they never produce invalid pango markup
        ink_fallback = palette.get("INK") or palette.get("LIGHT") or palette.get("HAZE") or "#e0def4"
        ink_fallback = re.sub(r"\$\w+", "#e0def4", ink_fallback)
        for k in list(palette.keys()):
            if "$" in palette[k]:
                palette[k] = re.sub(r"\$\w+", ink_fallback, palette[k])
    except Exception:
        pass
    return palette

PALETTE = load_palette(PALETTE_FILE)
INK     = PALETTE.get("INK", "#e0def4")

# ──────────────────────────────────────────────────────────────────────
# Rail glow: Snowcap has no text shadow, so the Pinnacle weather card shows
# sunny text as a PNG with its halo baked in (home/pinnacle/config/rail/view.lua,
# picture). Colours come from the Pinnacle theme, not waybar's palette.sh.
# ──────────────────────────────────────────────────────────────────────
GLOW_DIR          = CACHE_DIR / "weather-glow"
RAIL_PALETTE_FILE = HOME / ".local/share/pinnacle-theme/palette.lua"
SKY_OVERRIDE_FILE = CACHE_DIR / "weather-sky-override"
HOUR_TILE, DAY_TILE = (72, 100), (272, 28)  # a little over the slot; the rail crops
NOTABLE_OVERRIDE_FILE = CACHE_DIR / "weather-notable-override"

def rail_palette() -> Dict[str, str]:
    try:
        return dict(re.findall(r'(\w+)\s*=\s*"(#[0-9a-fA-F]{6})"', RAIL_PALETTE_FILE.read_text()))
    except OSError:
        return {}

def font_file(pattern: str) -> Optional[str]:
    try:
        out = subprocess.run(["fc-match", "-f", "%{file}", pattern],
                             capture_output=True, text=True, timeout=5, check=False).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None
    return out or None

def save_png(img, out: pathlib.Path) -> None:
    GLOW_DIR.mkdir(parents=True, exist_ok=True)
    tmp = out.with_suffix(".tmp")
    img.save(tmp, "PNG")
    tmp.replace(out)
    for old in GLOW_DIR.glob("*.png"):
        if old != out and time.time() - old.stat().st_mtime > 86400:
            old.unlink(missing_ok=True)

def glow_png(text: str, pattern: str, variation: Optional[str], px: int,
             fg: str, halo: str, blur: int = 6) -> Optional[dict]:
    """{path, width, height} of `text` in `fg` over a blurred `halo`, or None."""
    try:
        from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont
    except ImportError:
        return None
    path = font_file(pattern)
    if not path:
        return None
    import hashlib
    key = hashlib.sha1(repr((text, path, variation, px, fg, halo, blur)).encode()).hexdigest()[:16]
    out = GLOW_DIR / f"{key}.png"
    if not out.exists():
        font = ImageFont.truetype(path, px)
        if variation:
            try:
                font.set_variation_by_name(variation)
            except (OSError, ValueError):
                pass
        left, top, right, bottom = font.getbbox(text)
        pad = blur * 2
        size = (right - left + 2 * pad, bottom - top + 2 * pad)
        origin = (pad - left, pad - top)
        mask = Image.new("L", size, 0)
        ImageDraw.Draw(mask).text(origin, text, font=font, fill=255)
        # two blurs: a wide soft haze plus a tight bright rim
        wide = mask.filter(ImageFilter.GaussianBlur(blur))
        tight = mask.filter(ImageFilter.GaussianBlur(blur / 3))
        alpha = ImageChops.lighter(wide.point(lambda v: min(255, v * 2)), tight.point(lambda v: v * 0.8))
        img = Image.new("RGBA", size, halo)
        img.putalpha(alpha.point(lambda v: v * 0.85))
        ink = Image.new("RGBA", size, fg)
        ink.putalpha(mask)
        img.alpha_composite(ink)
        save_png(img, out)
    w, h = Image.open(out).size
    return {"path": str(out), "width": w, "height": h}

def hero_glow(glyph: str, value: str, accent_key: str, heat_key: str) -> Optional[dict]:
    """The hero's glyph glowing in the time-of-day accent, the number in its
    heat colour; None if anything's missing (the rail then draws plain text)."""
    p = rail_palette()
    accent, heat, light = p.get(accent_key), p.get(heat_key), p.get("LIGHT")
    if not (accent and heat and light):
        return None
    try:
        g = glow_png(glyph, "JetBrainsMono Nerd Font", None, 20, accent, accent, blur=5)
        v = glow_png(value, "Josefin Sans:weight=600", "SemiBold", 32, light, heat)
    except Exception:
        return None
    return {"glyph": g, "value": v} if g and v else None

def sky_overlay(family: str, intensity: str, **tile) -> Optional[str]:
    """Path of the sky overlay in the live palette, or None. tile: overlay_png's
    size and variant, for a forecast slot rather than the Now box."""
    colour = mood.overlay_colour(family, rail_palette())
    if not colour:
        return None
    suffix = "-{}x{}-{}".format(*tile["size"], tile["variant"]) if tile else ""
    out = GLOW_DIR / f"sky3-{family}-{intensity}-{colour[1:]}{suffix}.png"
    try:
        if out.exists():
            os.utime(out)  # save_png prunes day-old files
        else:
            GLOW_DIR.mkdir(parents=True, exist_ok=True)
            tmp = out.with_suffix(".tmp")
            tmp.write_bytes(mood.overlay_png(family, intensity, colour, small=bool(tile), **tile))
            tmp.replace(out)
    except (OSError, ValueError):
        return None
    return str(out)

def rail_sky(family: str, intensity: str) -> Optional[Dict[str, str]]:
    """What the rail draws around the icon (it makes the picture at its own
    height: weather_mood.py rail), or None for a clear sky."""
    drawn = mood.tile_sky(family, intensity)
    colour = drawn and mood.overlay_colour(drawn[0], rail_palette())
    if not colour:
        return None
    return {"family": family, "intensity": intensity, "colour": colour,
            "dir": str(GLOW_DIR), "python": sys.executable,
            "script": str(pathlib.Path(__file__).with_name("weather_mood.py"))}

def tile_overlay(family: str, intensity: str, size, variant: int) -> Optional[str]:
    drawn = mood.tile_sky(family, intensity)
    return sky_overlay(*drawn, size=size, variant=variant) if drawn else None

def condition_color(family: str) -> str:
    """Rosé Pine Moon color representing the weather condition (for bar text)."""
    return {
        "sun":   "#f6c177",  # SPOT    — sunny
        "cloud": "#908caa",  # HAZE  — overcast/grey
        "fog":   "#6e6a86",  # HORIZON   — foggy
        "rain":  "#9ccfd8",  # MOON    — rainy blue
        "snow":  "#e0def4",  # LIGHT    — near-white snow
        "storm": "#eb6f92",  # FLARE    — severe/alert red
    }.get(family, "#c4c0d8")  # HAZE fallback

def temp_color(t: float) -> str:
    """Rosé Pine Moon heat-scale for °F temperatures."""
    if t < 20:  return "#9ccfd8"  # MOON      — icy
    if t < 40:  return "#7ab3c0"  # tint foam — cold
    if t < 55:  return "#908caa"  # HAZE    — cool
    if t < 70:  return "#e0def4"  # LIGHT      — comfortable
    if t < 85:  return "#f6c177"  # SPOT      — warm
    if t < 95:  return "#f0a020"  # AURORA   — hot
    return "#eb6f92"               # FLARE      — scorching

# ──────────────────────────────────────────────────────────────────────
# Snark
# ──────────────────────────────────────────────────────────────────────
def load_snark() -> dict:
    try:
        return json.loads(SNARK_FILE.read_text())
    except Exception:
        return {}

def snark_quiet() -> bool:
    """`snark off` creates this file; mirrors snark_quiet in waybar-lib.sh."""
    state = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    return os.path.exists(os.path.join(state, "snark-off"))

def pick_weather_snark(family: str) -> str:
    if snark_quiet():
        return ""
    data = load_snark()
    options = data.get("weather", {}).get(family, [])
    return random.choice(options) if options else ""

# ──────────────────────────────────────────────────────────────────────
# Weather families & glyphs
# ──────────────────────────────────────────────────────────────────────
WEATHER_FAMILY = {
    "clear": "sun", "clouds": "cloud",
    "rain": "rain", "drizzle": "rain",
    "snow": "snow", "thunderstorm": "storm",
    "mist": "fog", "fog": "fog", "haze": "fog",
    "smoke": "fog", "dust": "fog", "sand": "fog",
}

GLYPHS = {
    "sun":     {"light": chr(0xF0599), "medium": chr(0xF0599), "heavy": chr(0xF0599)},
    "rain":    {"light": chr(0xF0597), "medium": chr(0xF0597), "heavy": chr(0xF0596)},
    "snow":    {"light": chr(0xF0598), "heavy": chr(0xF0F36)},
    "cloud":   {"light": chr(0xF0595), "medium": chr(0xF0590), "heavy": chr(0xF0590)},
    "fog":     {"light": chr(0xF0591), "heavy": chr(0xF0591)},
    "storm":   {"heavy": chr(0xF0593)},
    "unknown": {"medium": chr(0xF051F)},
}
# After dark the sun and the sun-behind-cloud become moons (rail Ahead + hero).
NIGHT_GLYPHS = {chr(0xF0599): chr(0xF0594), chr(0xF0595): chr(0xF0F31)}

FORECAST_EMOJI = {
    "clear": "☀️", "clouds": "☁️", "rain": "🌧️",
    "drizzle": "🌦️", "snow": "❄️", "thunderstorm": "⛈️",
    "mist": "🌫️", "fog": "🌫️", "haze": "🌫️",
}

# ──────────────────────────────────────────────────────────────────────
# Intensity helpers
# ──────────────────────────────────────────────────────────────────────
def cloud_intensity(w):
    c = w.get("clouds", {}).get("all", 0)
    return "light" if c < 25 else "medium" if c < 70 else "heavy"

def rain_intensity(w):
    r = w.get("rain", {}).get("1h", 0)
    return "light" if r < 1 else "medium" if r < 5 else "heavy"

def snow_intensity(w):
    return "heavy" if w.get("snow", {}).get("1h", 0) > 1 else "light"

def visibility_intensity(w):
    v = w.get("visibility", 10_000)
    return "light" if v > 6000 else "medium" if v > 2000 else "heavy"

# ──────────────────────────────────────────────────────────────────────
# Misc helpers
# ──────────────────────────────────────────────────────────────────────
def glyph_color(family, intensity):
    return PALETTE.get(f"WX_{family.upper()}_{intensity.upper()}", INK)

def sanitize(text):
    return re.sub(r"[\x00-\x09\x0B-\x1F\x7F]", "", unicodedata.normalize("NFC", text))

def wrap_json(text, tooltip, cls, **extra):
    return json.dumps({"text": text, "tooltip": tooltip, "class": cls, **extra}, ensure_ascii=False)

def sky(w) -> Tuple[str, str, str]:
    """(family, intensity, glyph) for a current-weather or forecast entry."""
    family = WEATHER_FAMILY.get(w["weather"][0]["main"].lower(), "unknown")
    intensity = {
        "cloud": cloud_intensity,
        "rain":  rain_intensity,
        "snow":  snow_intensity,
        "fog":   visibility_intensity,
    }.get(family, lambda _: "medium")(w)
    glyph_set = GLYPHS.get(family, GLYPHS["unknown"])
    return family, intensity, glyph_set.get(intensity) or next(iter(glyph_set.values()))

def get_forecast(lat: float, lon: float, timeout: float) -> Optional[dict]:
    """The 5-day/3-hour forecast, cached for an hour per location."""
    return cached_get(FORECAST_CACHE_FILE, "https://api.openweathermap.org/data/2.5/forecast",
                      lat, lon, timeout, ok=lambda r: "list" in r)


def cached_get(path: pathlib.Path, url: str, lat: float, lon: float, timeout: float,
               ok=lambda r: True) -> Optional[dict]:
    """GET url, cached for FORECAST_CACHE_TTL per location in path."""
    where = [round(lat, 3), round(lon, 3)]
    try:
        data = json.loads(path.read_text())
        if time.time() - data.get("ts", 0) < FORECAST_CACHE_TTL and data.get("where") == where:
            return data["payload"]
    except Exception:
        pass
    resp = requests.get(url, params={"lat": lat, "lon": lon, "appid": API_KEY, "units": UNITS},
                        timeout=timeout).json()
    if not ok(resp):
        return None
    try:
        path.write_text(json.dumps({"ts": time.time(), "where": where, "payload": resp}))
    except Exception:
        pass
    return resp


AQI_LABEL = {1: "Good", 2: "Fair", 3: "Moderate", 4: "Poor", 5: "Very poor"}


def air_quality(lat: float, lon: float) -> Optional[str]:
    try:
        resp = cached_get(AIR_CACHE_FILE, "https://api.openweathermap.org/data/2.5/air_pollution",
                          lat, lon, 4, ok=lambda r: bool(r.get("list")))
        aqi = resp["list"][0]["main"]["aqi"]
        return f"{AQI_LABEL.get(aqi, '?')} ({aqi})"
    except Exception:
        return None


def precip_outlook(fc_data: dict) -> str:
    """When the next rain/snow is due, from the forecast's chance of precipitation."""
    def kind(e):
        fam = WEATHER_FAMILY.get(e["weather"][0]["main"].lower(), "")
        return {"snow": "Snow", "storm": "Storms"}.get(fam, "Rain")
    entries = fc_data.get("list", [])
    for threshold, word in ((0.5, "likely"), (0.3, "possible")):
        for e in entries:
            if e.get("pop", 0) >= threshold:
                at = datetime.fromtimestamp(e["dt"])
                when = at.strftime("%a %-I%p").replace("AM", "am").replace("PM", "pm")
                if at.date() == datetime.now().date():
                    when = "today " + at.strftime("%-I%p").lower()
                return f"{kind(e)} {word} {when} ({round(e['pop'] * 100)}%)"
    days = len({datetime.fromtimestamp(e["dt"]).date() for e in entries})
    return f"Dry for the next {days} days" if days else ""


def days_ahead(fc_data: dict, count: int = 3) -> List[Tuple[datetime, list]]:
    """[(local date, [(local_dt, entry), ...])] for the next `count` days after today."""
    by_day: Dict[str, list] = defaultdict(list)
    for entry in fc_data.get("list", []):
        local_dt = datetime.fromtimestamp(entry["dt"], timezone.utc).astimezone()
        by_day[local_dt.strftime("%Y-%m-%d")].append((local_dt, entry))
    today = datetime.now().astimezone().date()
    out = []
    for day_key in sorted(by_day):
        if date_type.fromisoformat(day_key) <= today:
            continue
        out.append((datetime.strptime(day_key, "%Y-%m-%d"), by_day[day_key]))
        if len(out) >= count:
            break
    return out

# ──────────────────────────────────────────────────────────────────────
# Location config
# ──────────────────────────────────────────────────────────────────────
def load_location_config() -> dict:
    if LOCATION_CONFIG.exists():
        try:
            return json.loads(LOCATION_CONFIG.read_text())
        except Exception:
            pass
    return {"USE_LOCATION": None, "SAVED_LOCATIONS": []}

def save_location_config(cfg: dict) -> None:
    LOCATION_CONFIG.parent.mkdir(parents=True, exist_ok=True)
    LOCATION_CONFIG.write_text(json.dumps(cfg, indent=2))

def resolve_location(cfg: dict) -> Tuple[Optional[float], Optional[float], str]:
    use = cfg.get("USE_LOCATION")
    if use:
        match = next((l for l in cfg["SAVED_LOCATIONS"] if l["name"] == use), None)
        if match:
            return match["lat"], match["lon"], match["name"]
    return None, None, "None"

# ──────────────────────────────────────────────────────────────────────
# menu helpers — menu --dmenu (centered, flat, colours from rofi config.rasi)
# ──────────────────────────────────────────────────────────────────────

def _wayland_env() -> dict:
    """Ensure WAYLAND_DISPLAY and XDG_RUNTIME_DIR are set for menu."""
    env = os.environ.copy()
    runtime = env.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    env.setdefault("XDG_RUNTIME_DIR", runtime)
    if not env.get("WAYLAND_DISPLAY"):
        try:
            sockets = sorted(
                f for f in os.listdir(runtime)
                if f.startswith("wayland-") and not f.endswith(".lock")
            )
            if sockets:
                env["WAYLAND_DISPLAY"] = sockets[0]
        except Exception:
            pass
    return env

def menu_select(prompt: str, options: List[str]) -> Optional[str]:
    """Show a picker list. Returns chosen string or None."""
    result = subprocess.run(
        ["menu", "--dmenu", "--prompt", f"{prompt} "],
        input="\n".join(options),
        capture_output=True,
        text=True,
        env=_wayland_env(),
    )
    chosen = result.stdout.strip()
    return chosen if chosen else None

def menu_input(prompt: str) -> Optional[str]:
    """Free-text input (empty list — menu --dmenu returns the typed text)."""
    result = subprocess.run(
        ["menu", "--dmenu", "--prompt", f"{prompt} "],
        input="",
        capture_output=True,
        text=True,
        env=_wayland_env(),
    )
    value = result.stdout.strip()
    return value if value else None

def menu_confirm(prompt: str) -> bool:
    """Yes/No."""
    chosen = menu_select(prompt, ["Yes", "No"])
    return chosen == "Yes"

# ──────────────────────────────────────────────────────────────────────
# Right-click location menu
# ──────────────────────────────────────────────────────────────────────
ADD_NEW = "+ Add new location"

def refresh_radar() -> None:
    """The radar caches per location (weather_radar_mpv.py): fetch the new one now."""
    try:
        subprocess.run(["systemctl", "--user", "start", "--no-block", "radar-cache.service"],
                       capture_output=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        pass

def handle_right_click(cfg: dict) -> None:
    saved_names = [l["name"] for l in cfg["SAVED_LOCATIONS"]]
    options = saved_names + [ADD_NEW]

    chosen = menu_select("Select location:", options)
    if not chosen:
        return

    if chosen == ADD_NEW:
        add_location(cfg)
        return

    cfg["USE_LOCATION"] = chosen
    save_location_config(cfg)
    refresh_radar()

def add_location(cfg: dict) -> None:
    name = menu_input("Location name:")
    if not name:
        return

    lat_str = menu_input("Latitude (e.g. 40.7128):")
    try:
        lat = float(lat_str)
    except (TypeError, ValueError):
        return

    lon_str = menu_input("Longitude (e.g. -74.0060):")
    try:
        lon = float(lon_str)
    except (TypeError, ValueError):
        return

    new_loc = {"name": name, "lat": lat, "lon": lon}

    if menu_confirm(f"Save '{name}' to locations?"):
        cfg["SAVED_LOCATIONS"].append(new_loc)
        cfg["USE_LOCATION"] = name

    save_location_config(cfg)
    refresh_radar()

ALERTS_URL = "https://api.weather.gov/alerts/active"
ALERTS_CACHE = FORECAST_CACHE_FILE.with_name("weather_alerts.json")
ALERTS_KEEP = 1800  # s a last good answer stands in for a failed one
ALERT_ROLES = {"Extreme": "alert", "Severe": "alert", "Moderate": "text"}  # rail/theme.lua colours

def alert_list(features: list, now: datetime) -> list:
    """NWS alerts as [{event, until, role, warning}], worst first, one per event."""
    rank = ["Extreme", "Severe", "Moderate", "Minor"]
    found = {}
    for f in features:
        p = f["properties"]
        end = p.get("ends") or p.get("expires")
        end = datetime.fromisoformat(end).astimezone(now.tzinfo) if end else None
        if p.get("messageType") == "Cancel" or (end and end <= now):
            continue
        severity = p.get("severity") if p.get("severity") in rank else "Minor"
        event = p["event"]
        order = (rank.index(severity), not event.endswith("Warning"), not event.endswith("Watch"), event)
        if event in found and (found[event][1] is None or (end and end <= found[event][1])):
            continue
        found[event] = (order, end, severity)
    out = []
    for event, (_, end, severity) in sorted(found.items(), key=lambda e: e[1][0]):
        day = "" if end is None or end.date() == now.date() else f"{end:%a} "
        out.append({"event": event, "role": ALERT_ROLES.get(severity, "dim"),
                    "until": f"until {day}{end:%-I:%M%p}".replace("AM", "am").replace("PM", "pm") if end else "",
                    "warning": event.endswith("Warning") or severity == "Extreme"})
    return out

def local_alerts(lat: float, lon: float) -> dict:
    """{rows} in force at the location, or {note} when that isn't known."""
    where, now = [round(lat, 3), round(lon, 3)], datetime.now().astimezone()
    try:
        r = requests.get(ALERTS_URL, params={"point": f"{lat:.4f},{lon:.4f}", "status": "actual"}, timeout=6,
                         headers={"User-Agent": "waybar-weather/1.0", "Accept": "application/geo+json"})
        if r.status_code in (400, 404):
            return {"rows": [], "note": "Alerts only cover the US"}
        r.raise_for_status()
        features = r.json()["features"]
        rows = alert_list(features, now)
    except Exception:
        try:
            old = json.loads(ALERTS_CACHE.read_text())
            if old["where"] == where and time.time() - old["time"] < ALERTS_KEEP:
                return {"rows": alert_list(old["features"], now)}
        except Exception:
            pass
        return {"rows": [], "note": "Couldn't check for alerts"}
    try:
        slim = [{"properties": {k: f["properties"].get(k) for k in ("event", "severity", "messageType", "ends", "expires")}}
                for f in features]
        ALERTS_CACHE.parent.mkdir(parents=True, exist_ok=True)
        ALERTS_CACHE.write_text(json.dumps({"where": where, "time": time.time(), "features": slim}))
    except OSError:
        pass
    return {"rows": rows}

def radar_block(lat: float, lon: float, alerts: dict) -> Optional[dict]:
    """The rail's Radar tab: this location's cached frames, oldest first."""
    try:
        view = radar.View(lat, lon)
        frames = radar.frames(view)
    except OSError:
        return None
    if not frames:
        refresh_radar()  # a new location's cache; the map shows up on the next run
        if not alerts["rows"]:
            return None
    # whatever layers were last drawn, until the rail asks for newer ones
    drawn = {name: radar.layers.cached(view, name) for name in radar.layers.LAYERS}
    return {"type": "radar", "alerts": alerts, "dir": str(view.dir), "layers": {k: v for k, v in drawn.items() if v},
            "frames": [{"path": str(f.with_suffix(".small.png")), "big": str(f),
                        "at": datetime.fromtimestamp(t).strftime("%-I:%M%p").lower()} for t, f in frames]}

# ──────────────────────────────────────────────────────────────────────
# Main
# ──────────────────────────────────────────────────────────────────────
def main() -> None:
    global STATE
    # --rail: the Pinnacle rail's feed. Always current conditions (its popover
    # carries the days, so waybar's forecast toggle doesn't apply), and the snark
    # sits after a rule like the other modules' tooltips.
    rail = "--rail" in sys.argv
    if rail:
        STATE = "default"
    elif "--mode" in sys.argv:
        idx = sys.argv.index("--mode")
        if idx + 1 < len(sys.argv):
            STATE = sys.argv[idx + 1]

    cfg = load_location_config()

    if os.environ.get("BUTTON") == "3":
        handle_right_click(cfg)
        sys.exit(0)

    lat, lon, city = resolve_location(cfg)

    # No location saved — prompt immediately instead of guessing via IP
    if lat is None:
        print(wrap_json("󰔟 No location", "Middle-click to add a location", "weather error"))
        sys.exit(0)

    # Fetch current weather
    try:
        weather_resp = requests.get(
            "https://api.openweathermap.org/data/2.5/weather",
            params={"lat": lat, "lon": lon, "appid": API_KEY, "units": UNITS},
            timeout=6,
        ).json()
    except Exception:
        print(wrap_json("󰔟", "Weather API unreachable", "weather error"))
        sys.exit(0)

    if "main" not in weather_resp:
        msg = weather_resp.get("message", "Unknown error")
        print(wrap_json("󰔟", f"Weather API error: {msg}", "weather error"))
        sys.exit(0)

    # ── Rosé Pine semantic color ladder (loaded from palette.sh) ──────────
    RP_MUTED  = PALETTE.get("HAZE", PALETTE.get("HORIZON",  "#908caa"))   # label text
    RP_SUBTLE = PALETTE.get("HAZE", "#908caa")   # secondary / description
    RP_TEXT   = PALETTE.get("LIGHT",   "#e0def4")   # primary values
    RP_FOAM   = PALETTE.get("MOON",   "#9ccfd8")   # sky / time accent
    RP_IRIS   = PALETTE.get("SUN",   "#c4a7e7")   # personality / snark
    RP_GOLD   = PALETTE.get("SPOT",   "#f6c177")   # alert / warm accent
    DIVIDER   = f'<span foreground="{RP_MUTED}">────────────────────</span>'

    def sec(label: str) -> str:
        dashes = "─" * max(0, 16 - len(label))
        return f'<span foreground="{RP_MUTED}">── {label} {dashes}</span>'

    # Forecast mode
    if STATE == "forecast":
        try:
            fc_data = get_forecast(lat, lon, 8) or {}

            TARGET_HOURS = [6, 12, 18]
            HOUR_LABELS  = ["6am", "noon", "6pm"]

            def closest_entry(entries, target_hour):
                return min(entries, key=lambda x: abs(x[0].hour - target_hour))

            tooltip_lines = []
            bar_days = []

            for day, entries in days_ahead(fc_data):
                label = day.strftime("%A")
                if tooltip_lines:
                    tooltip_lines.append(DIVIDER)
                tooltip_lines.append(f"<b>{label}</b>")
                for target, name in zip(TARGET_HOURS, HOUR_LABELS):
                    local_dt, entry = closest_entry(entries, target)
                    temp = round(entry["main"]["temp"])
                    cond = entry["weather"][0]["main"].lower()
                    emoji = FORECAST_EMOJI.get(cond, "❓")
                    label_col = f"{name:<5}"
                    tooltip_lines.append(f"  <span foreground='{RP_MUTED}'>{label_col}</span>  {emoji}  <span foreground='{temp_color(temp)}'>{temp}°</span>")
                # bar text: just the noon temp with emoji
                noon_dt, noon_entry = closest_entry(entries, 12)
                noon_temp = round(noon_entry["main"]["temp"])
                emoji = FORECAST_EMOJI.get(noon_entry["weather"][0]["main"].lower(), "❓")
                bar_days.append(f"<span foreground='{RP_TEXT}'>{label}</span> {emoji}<span foreground='{temp_color(noon_temp)}'>{noon_temp}°</span>")

            if not tooltip_lines:
                print(wrap_json("—", "Forecast unavailable", "weather error"))
                sys.exit(0)

            summary = "  ".join(bar_days)
            tooltip = "\n".join(tooltip_lines)
            print(wrap_json(summary, tooltip, "weather forecast"))
            sys.exit(0)

        except Exception:
            print(wrap_json("❓", "Forecast unavailable", "weather error"))
            sys.exit(0)

    # Current conditions
    temp        = round(weather_resp["main"]["temp"])
    feels       = round(weather_resp["main"]["feels_like"])
    temp_min    = round(weather_resp["main"]["temp_min"])
    temp_max    = round(weather_resp["main"]["temp_max"])
    humidity    = weather_resp["main"]["humidity"]
    pressure    = weather_resp["main"]["pressure"]
    wind        = round(weather_resp["wind"].get("speed", 0))
    gust        = round(weather_resp["wind"].get("gust", 0))
    wind_deg    = weather_resp["wind"].get("deg", 0)
    clouds      = weather_resp.get("clouds", {}).get("all", 0)
    vis_mi      = round(weather_resp.get("visibility", 0) / 1609.34, 1)
    sunrise_ts  = weather_resp["sys"]["sunrise"]
    sunset_ts   = weather_resp["sys"]["sunset"]
    description = weather_resp["weather"][0]["description"]

    compass     = ["N","NE","E","SE","S","SW","W","NW"]
    wind_dir    = compass[round(wind_deg / 45) % 8]
    sunrise_str = datetime.fromtimestamp(sunrise_ts).strftime("%-I:%M %p")
    sunset_str  = datetime.fromtimestamp(sunset_ts).strftime("%-I:%M %p")

    # Preview a sky's look: `echo Thunderstorm > ~/.cache/weather-sky-override`
    # (an OpenWeather "main": Clear, Clouds, Mist, Rain…); delete it to stop.
    # Several words: the first is Now, and the Ahead slots cycle through them.
    forced = []
    try:
        forced = SKY_OVERRIDE_FILE.read_text().split()
    except OSError:
        pass
    if forced:
        weather_resp["weather"][0]["main"] = forced[0]
    family, intensity, glyph = sky(weather_resp)
    colour    = glyph_color(family, intensity)
    glyph_span = f'<span foreground="{colour}">{glyph}</span>'

    snark = pick_weather_snark(family)
    text  = f"{glyph_span}  <span foreground='{condition_color(family)}'>{temp}°F</span>"

    wind_line = f"<span foreground='{RP_MUTED}'>Wind:</span> <span foreground='{RP_TEXT}'>{wind} mph {wind_dir}</span>"
    if gust > wind:
        wind_line += f"   <span foreground='{RP_MUTED}'>gusts</span> <span foreground='{RP_GOLD}'>{gust} mph</span>"

    tooltip_lines = [
        f"<b>{glyph_span}  {city}</b>",
        f"<span foreground='{RP_SUBTLE}'>{description.capitalize()}</span>",
        "",
        f"<span foreground='{temp_color(temp)}'>{temp}°F</span>  <span foreground='{RP_MUTED}'>feels</span>  <span foreground='{temp_color(feels)}'>{feels}°F</span>",
        f"<span foreground='{RP_MUTED}'>▲</span> <span foreground='{temp_color(temp_max)}'>{temp_max}°</span>   <span foreground='{RP_MUTED}'>▼</span> <span foreground='{temp_color(temp_min)}'>{temp_min}°</span>",
        "",
        sec("Conditions"),
        f"<span foreground='{RP_MUTED}'>Humidity:</span> <span foreground='{RP_TEXT}'>{humidity}%</span>   <span foreground='{RP_MUTED}'>Pressure:</span> <span foreground='{RP_TEXT}'>{pressure} hPa</span>",
        wind_line,
        f"<span foreground='{RP_MUTED}'>Visibility:</span> <span foreground='{RP_TEXT}'>{vis_mi} mi</span>   <span foreground='{RP_MUTED}'>Clouds:</span> <span foreground='{RP_TEXT}'>{clouds}%</span>",
        "",
        sec("Sun"),
        f"<span foreground='{RP_MUTED}'>Sunrise</span> <span foreground='{RP_FOAM}'>{sunrise_str}</span>   <span foreground='{RP_MUTED}'>Sunset</span> <span foreground='{RP_FOAM}'>{sunset_str}</span>",
    ]

    # ── Mini forecast ──────────────────────────────────────────────────
    fc_data = None
    try:
        fc_data = get_forecast(lat, lon, 6)
        if fc_data:
            now_utc = datetime.now(timezone.utc)
            slots = []
            for entry in fc_data.get("list", []):
                dt_utc = datetime.fromtimestamp(entry["dt"], timezone.utc)
                if dt_utc <= now_utc:
                    continue
                local_dt = dt_utc.astimezone()
                t = round(entry["main"]["temp"])
                cond = entry["weather"][0]["main"].lower()
                emoji = FORECAST_EMOJI.get(cond, "❓")
                hour_str = local_dt.strftime("%-I%p").lower()
                slots.append(
                    f"<span foreground='{RP_MUTED}'>{hour_str}</span> {emoji}<span foreground='{temp_color(t)}'>{t}°</span>"
                )
                if len(slots) >= 3:
                    break
            if slots:
                tooltip_lines += ["", sec("Later"), "  ".join(slots)]
    except Exception:
        pass

    if snark:
        tooltip_lines += ["", f"<span foreground='{RP_IRIS}'>{snark}</span>"]
    tooltip = sanitize("\n".join(tooltip_lines))
    css_class = f"weather {family} {family}-{intensity}"

    if not rail:
        print(wrap_json(text, tooltip, css_class))
        return

    # The rail draws this natively (home/pinnacle/config/rail/view.lua, panel):
    # plain text, coloured by role there, so no Pango here.
    wind_val = f"{wind} mph {wind_dir}" + (f", gusts {gust}" if gust > wind else "")
    now_ts = time.time()
    phase = mood.phase(now_ts, sunrise_ts, sunset_ts)
    if forced:
        phase = "day"  # previews show the sky, not the clock
    hero_glyph = NIGHT_GLYPHS.get(glyph, glyph) if phase == "night" else glyph
    aqi_text = air_quality(lat, lon)
    aqi_num = int(m.group(1)) if aqi_text and (m := re.search(r"\((\d+)\)", aqi_text)) else None
    fc_data = fc_data or {}
    upcoming = [{"dt": e["dt"], "pop": e.get("pop", 0), "family": sky(e)[0]}
                for e in fc_data.get("list", [])]
    precip = None if family in ("rain", "snow", "storm") else mood.next_precip(upcoming, now_ts)
    # Preview the badges: `echo '{"gust": 30, "aqi": 4}' > ~/.cache/weather-notable-override`
    # (any notable_now reading; precip as ["rain", 40]); delete it to stop.
    try:
        notable_override = json.loads(NOTABLE_OVERRIDE_FILE.read_text())
    except (OSError, ValueError):
        notable_override = None
    notable = mood.notable_now(**mood.apply_override(
        {"wind": wind, "gust": gust, "aqi": aqi_num, "vis_mi": vis_mi, "hi": temp_max,
         "lo": temp_min, "temp": temp, "feels": feels, "precip": precip}, notable_override))
    accent_key, heat_key = mood.PHASE_KEY[phase], mood.heat_key(temp)
    hero = {"type": "hero", "glyph": hero_glyph, "title": city, "value": f"{temp}°",
            "lines": [f"{description.capitalize()} · feels {feels}°", f"▲ {temp_max}°   ▼ {temp_min}°"],
            "badges": [{k: v for k, v in b.items() if k in ("text", "key")} for b in notable]}
    for b in notable:
        if "line" in b:
            hero["mark_line"] = b["line"]
    if glow := hero_glow(hero_glyph, hero["value"], accent_key, heat_key):
        hero["glow"] = glow
    lit = {b["cell"] for b in notable if "cell" in b}

    def cell(label, value):
        return [label, value, True] if label in lit else [label, value]

    now = [
        hero,
        {"type": "section", "label": "Conditions"},
        {"type": "grid", "cells": [cell("Humidity", f"{humidity}%"), cell("Wind", wind_val),
                                   cell("Pressure", f"{pressure} hPa"), cell("Clouds", f"{clouds}%"),
                                   cell("Visibility", f"{vis_mi} mi")]
                                  + ([cell("Air", aqi_text)] if aqi_text else [])},
        {"type": "section", "label": "Sun"},
        {"type": "grid", "cells": [["Sunrise", sunrise_str], ["Sunset", sunset_str]]},
    ]
    if snark:
        now += [{"type": "rule"}, {"type": "note", "text": snark}]

    ahead = []
    try:
        rise_t = datetime.fromtimestamp(sunrise_ts).time()
        set_t = datetime.fromtimestamp(sunset_ts).time()
        hours = [e for e in fc_data.get("list", []) if e["dt"] > now_ts][:4]
        def slot_sky(e, i):
            if forced:
                e = {**e, "weather": [{**e["weather"][0], "main": forced[i % len(forced)]}]}
            return sky(e)

        if hours:
            slots, skies = [], []
            for i, e in enumerate(hours):
                at = datetime.fromtimestamp(e["dt"])
                fam, intens, g = slot_sky(e, i)
                skies.append(tile_overlay(fam, intens, HOUR_TILE, i))
                night = not (rise_t <= at.time() <= set_t)
                slots.append((at.strftime("%-I%p").lower(), NIGHT_GLYPHS.get(g, g) if night else g,
                              fam, night, e["main"]["temp"], e.get("pop", 0)))
            block = mood.hours_block(slots)
            for slot, path in zip(block["slots"], skies):
                slot["sky"] = path
            ahead += [{"type": "section", "label": "Next hours"}, block]
        rows, skies = [], []
        for i, (day, entries) in enumerate(days_ahead(fc_data, 5)):
            temps = [e["main"]["temp"] for _, e in entries]
            _, noon = min(entries, key=lambda x: abs(x[0].hour - 12))
            fam, intens, g = slot_sky(noon, i)
            skies.append(tile_overlay(fam, intens, DAY_TILE, i + len(hours)))
            rows.append((day.strftime("%a"), g, fam, min(temps), max(temps),
                         max(e.get("pop", 0) for _, e in entries),
                         max(e.get("wind", {}).get("gust", 0) for _, e in entries)))
        if rows:
            block = mood.days_block(rows, today_hi=temp_max)
            for row, path in zip(block["rows"], skies):
                row["sky"] = path
            ahead += [{"type": "section", "label": "Days"}, block]
        outlook = precip_outlook(fc_data)
        if outlook.startswith("Dry"):
            ahead += [{"type": "rule"}, {"type": "note", "text": outlook}]
        elif outlook:
            ahead += [{"type": "rule"}, {"type": "badges", "items": [{"text": outlook, "key": mood.RAIN_KEY}]}]
    except Exception:
        pass

    tabs = [{"name": "Now", "blocks": now}]
    if ahead:
        tabs.append({"name": "Ahead", "blocks": ahead})
    alerts = local_alerts(lat, lon) if rail else {"rows": []}
    if any(a["warning"] for a in alerts["rows"]):
        css_class += " warning"  # the rail icon's mark
    radar_tab = radar_block(lat, lon, alerts)
    if radar_tab:
        tabs.append({"name": "Radar", "blocks": [radar_tab]})
    popover = {"tabs": tabs}
    frame_mood = {"accent": accent_key, "heat": heat_key, "overlay": sky_overlay(family, intensity),
                  "frame": mood.frame_key(family), "sky": rail_sky(family, intensity)}
    print(wrap_json(text, tooltip, css_class, popover=popover, mood=frame_mood))


if __name__ == "__main__":
    main()
