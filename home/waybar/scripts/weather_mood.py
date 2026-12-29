"""Facts → palette keys for the Pinnacle weather card (spec:
docs/superpowers/specs/2026-12-02-pinnacle-weather-mood-design.md).

Keys, not colours: the rail resolves them through the live palette, so a
theme switch recolours the card without this script. The exception is the sky
overlay (cloud, fog, rain, snow), a picture. Stdlib only; tested by
scripts/tests/test_weather_mood.py."""
import colorsys
import random
import struct
import zlib

# One driver, one table: condition → surface + slot glyphs, phase → accent,
# temperature → the number. Tuned on screen against several themes.
CONDITION_KEY = {"sun": "SUN", "cloud": "HAZE", "fog": "HAZE",
                 "rain": "STAR", "snow": "LIGHT", "storm": "FLARE"}
PHASE_KEY = {"dawn": "CORONA", "day": "SUN", "golden": "AURORA",
             "dusk": "METEOR", "night": "ECLIPSE"}
HEAT = ((20, "STAR"), (40, "ECLIPSE"), (55, "HAZE"), (70, "LIGHT"),
        (85, "MOON"), (95, "AURORA"))
HOTTEST = "FLARE"
RAIN_KEY = "STAR"


# The overlay drawn over the card's content box. Rain and snow: one mark per
# CELL × CELL px, jittered so they never clump. The picture is the box's width and taller than
# any tab; the card crops it.
OVERLAY_SIZE = (292, 900)
CELL = {"light": 46, "medium": 36, "heavy": 29}
RAIN_LENGTH, RAIN_LEAN, RAIN_HALF, RAIN_ALPHA = 12, 0.4, 0.8, 0.45
SNOW_RADII, SNOW_ALPHA = (1.1, 2.0), 0.5
# Cloud and fog: soft noise patches, PATCH px across and down (fog lies in flat
# banks). Density is (fraction of the box covered, peak alpha); the rest stays
# clear, so even the heaviest sky never turns into one flat tone.
PATCH = {"cloud": (96, 60), "fog": (180, 44)}
DENSITY = {"light": (0.30, 0.16), "medium": (0.50, 0.26), "heavy": (0.70, 0.38)}
# The Ahead tab's per-slot tiles are far smaller than the box: tighter cells and
# patches so every tile gets some sky, and fainter so its numbers stay readable.
TILE_CELL = {"light": 24, "medium": 19, "heavy": 15}
TILE_PATCH = {"cloud": (36, 20), "fog": (64, 14)}
TILE_RAIN_LENGTH, TILE_FADE = 8, 0.75


def tile_sky(family: str, intensity: str):
    """(family, intensity) a forecast tile draws, or None for a plain one. A
    storm has no picture of its own (the Now box dims it), so it rains hard."""
    if family == "storm":
        return "rain", "heavy"
    return (family, intensity) if family == "snow" or family == "rain" or family in PATCH else None


ACCENT_KEYS = ("STAR", "METEOR", "ECLIPSE", "MOON", "CORONA", "AURORA", "FLARE", "SUN")
BLUE = 215 / 360


def overlay_colour(family: str, palette: dict):
    """Cloud, fog and snow are the palette's LIGHT. Rain is whichever accent is nearest blue:
    no one key is blue across themes. None for other skies or an empty palette."""
    if family == "snow" or family in PATCH:
        return palette.get("LIGHT")
    if family != "rain":
        return None

    def off_blue(colour):
        hue, _, saturation = colorsys.rgb_to_hls(*(c / 255 for c in bytes.fromhex(colour[1:])))
        gap = abs(hue - BLUE)
        return min(gap, 1 - gap) + (1 if saturation < 0.2 else 0)  # greys last

    return min((palette[k] for k in ACCENT_KEYS if k in palette), key=off_blue, default=None)


def _distance(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    length = dx * dx + dy * dy
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / length)) if length else 0.0
    return ((px - ax - t * dx) ** 2 + (py - ay - t * dy) ** 2) ** 0.5


def _smooth(t):
    return t * t * (3 - 2 * t)


def _noise(width, height, cell_w, cell_h, rand):
    """Three octaves of value noise, row by row in one flat list."""
    out = [0.0] * (width * height)
    for octave in (1, 2, 4):
        w, h = cell_w / octave, cell_h / octave
        cols = int(width / w) + 2
        lattice = [[rand.random() / octave for _ in range(cols)] for _ in range(int(height / h) + 2)]
        xs = [(int(x / w), _smooth(x / w % 1)) for x in range(width)]
        for y in range(height):
            top, bottom, ty = lattice[int(y / h)], lattice[int(y / h) + 1], _smooth(y / h % 1)
            row = [a + (b - a) * ty for a, b in zip(top, bottom)]
            for x, (i, tx) in enumerate(xs):
                out[y * width + x] += row[i] + (row[i + 1] - row[i]) * tx
    return out


def _patches(family, intensity, width, height, patch, seed):
    cover, peak = DENSITY.get(intensity, DENSITY["medium"])
    # seeded by family alone: a thickening sky grows the same patches
    noise = _noise(width, height, *patch, random.Random(family + seed))
    ranked = sorted(noise)
    low = ranked[int((1 - cover) * (len(ranked) - 1))]
    span = ranked[int(0.98 * (len(ranked) - 1))] - low or 1.0
    return bytearray(round(255 * peak * _smooth(max(0.0, min(1.0, (v - low) / span)))) for v in noise)


def _marks(family, intensity, width, height, cells, length, seed):
    cell = cells.get(intensity, cells["medium"])
    alpha = bytearray(width * height)
    rand = random.Random(f"{family} {intensity}{seed}")
    for top in range(0, height, cell):
        for left in range(0, width, cell):
            x, y = left + rand.random() * cell, top + rand.random() * cell
            if family == "snow":
                end, half, peak = (x, y), rand.uniform(*SNOW_RADII), SNOW_ALPHA
            else:
                end, half, peak = (x - length * RAIN_LEAN, y + length), RAIN_HALF, RAIN_ALPHA
            for py in range(max(0, int(y - half - 1)), min(height, int(end[1] + half + 2))):
                for px in range(max(0, int(end[0] - half - 1)), min(width, int(x + half + 2))):
                    cover = half + 0.5 - _distance(px + 0.5, py + 0.5, x, y, *end)
                    if cover > 0:
                        i = py * width + px
                        alpha[i] = max(alpha[i], round(255 * peak * min(1.0, cover)))
    return alpha

# Rain on the box and popovers: the rail's slashes (lean, length, spacing) with
# soft edges, under a cloud bank. The picture lies over the text, so both stay faint.
# intensity: (cloud peak alpha, streak peak alpha)
STORMY = {"light": (0.22, 0.24), "medium": (0.30, 0.30), "heavy": (0.38, 0.36)}
CLOUD_DEPTH = 120                    # px the bank has faded out by
CLOUD_PATCH = (110, 46)
CLOUD_SHADES = ((0.45, 1.0), (0.10, 0.8))  # (of the rain colour, of the peak): lit, then shadow
# A light theme's rain colour is dark, and so is its text: thin the bank there.
DARK_COLOUR, LIGHT_THEME_CLOUD = 0.4, 0.3
STREAK_LENGTH, STREAK_HALF, STREAK_FEATHER = 13, 0.7, 1.1


def _streaks(intensity, width, height, peak):
    cell = RAIL_CELL.get(intensity, RAIL_CELL["medium"])
    reach = STREAK_HALF + STREAK_FEATHER
    alpha = [0.0] * (width * height)
    rand = random.Random(f"rain {intensity} box")
    for top in range(-STREAK_LENGTH, height, cell):
        for left in range(0, width + int(STREAK_LENGTH * RAIN_LEAN), cell):
            x, y = left + rand.random() * cell, top + rand.random() * cell
            ex, ey = x - STREAK_LENGTH * RAIN_LEAN, y + STREAK_LENGTH
            strength = peak * rand.uniform(0.6, 1.0)  # some drops nearer than others
            for py in range(max(0, int(y - reach)), min(height, int(ey + reach + 1))):
                for px in range(max(0, int(ex - reach)), min(width, int(x + reach + 1))):
                    cover = (reach - _distance(px + 0.5, py + 0.5, x, y, ex, ey)) / (2 * STREAK_FEATHER)
                    if cover > 0:
                        i = py * width + px
                        alpha[i] = max(alpha[i], strength * _smooth(min(1.0, cover)))
    return alpha


def _rain_box_png(intensity, rgb, width, height, strength):
    cloud_peak, rain_peak = STORMY.get(intensity, STORMY["medium"])
    if (0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]) / 255 < DARK_COLOUR:
        cloud_peak *= LIGHT_THEME_CLOUD
    banks = [(bytes(round(c * shade) for c in rgb), cloud_peak * share,
              _noise(width, height, *CLOUD_PATCH, random.Random(f"bank {n}")))
             for n, (shade, share) in enumerate(CLOUD_SHADES)]
    streaks = _streaks(intensity, width, height, rain_peak)
    pixels = bytearray(width * height * 4)
    for y in range(height):
        fade = max(0.0, 1 - y / CLOUD_DEPTH) ** 0.8
        for x in range(width):
            i = y * width + x
            alpha, colour = streaks[i], list(rgb)
            if fade:
                for shade, peak, noise in banks:  # each bank goes over what's there
                    a = peak * fade * (0.35 + 0.65 * _smooth(max(0.0, min(1.0, (noise[i] - 0.45) / 0.8))))
                    both = a + alpha * (1 - a)
                    if both:
                        colour = [(s * a + c * alpha * (1 - a)) / both for s, c in zip(shade, colour)]
                    alpha = both
            pixels[i * 4:i * 4 + 4] = bytes((*(round(c) for c in colour), round(255 * alpha * strength)))
    return _rgba_png(width, height, pixels)


def overlay_png(family: str, intensity: str, colour: str, size=OVERLAY_SIZE,
                small=False, variant=0, strength=1.0) -> bytes:
    """A transparent PNG of the sky in colour ("#rrggbb"): cloud or fog patches,
    snow dots, a rain cloud over soft-edged streaks (hard slashes on a small tile). small: a forecast tile. variant: a different
    scatter of the same sky, so neighbouring tiles don't repeat.
    strength: scales the alpha, for a popover further down the rail from the weather icon."""
    width, height = size
    rgb = bytes.fromhex(colour.lstrip("#"))
    seed = f" {variant}" if variant else ""
    if family == "rain" and not small:
        return _rain_box_png(intensity, rgb, width, height, min(1.0, strength))
    if family in PATCH:
        alpha = _patches(family, intensity, width, height, (TILE_PATCH if small else PATCH)[family], seed)
    else:
        alpha = _marks(family, intensity, width, height, TILE_CELL if small else CELL,
                       TILE_RAIN_LENGTH if small else RAIN_LENGTH, seed)
    if small:
        alpha = bytearray(round(a * TILE_FADE) for a in alpha)
    if strength < 1.0:
        alpha = bytearray(round(a * strength) for a in alpha)
    return _png(width, height, rgb, alpha)


def card_png(family: str, intensity: str, colour: str, pct: int) -> bytes:
    """A popover's share of the weather card's sky: the same picture, faded to
    pct percent. b"" for a clear sky or nothing left to draw. A storm is the
    rain sky, as on the rail."""
    drawn = tile_sky(family, intensity)
    if not drawn or pct <= 0:
        return b""
    return overlay_png(*drawn, colour, strength=min(pct, 100) / 100)


# The rail's own sky: rail-wide, as tall as its monitor, strongest at the weather
# icon (anchor px up from the bottom) and thinning to nothing RAIL_REACH px away
# in both directions. rail/sky.lua repeats REACH and CURVE to give each module's
# popover the same strength; a test keeps the two equal. Rail-sized cells and
# patches; fainter, under the icons.
RAIL_CELL = {"light": 26, "medium": 20, "heavy": 16}
RAIL_PATCH = {"cloud": (44, 52), "fog": (90, 28)}
RAIL_RAIN_LENGTH, RAIL_REACH, RAIL_CURVE = 10, 260, 1.6
# Patches are drawn faint for the card's big box; on a strip they'd vanish.
RAIL_STRENGTH = {"cloud": 1.6, "fog": 1.5, "rain": 0.9, "snow": 0.9}


def rail_fade(up, anchor):
    """Strength at up px from the bottom: 1 at the anchor, 0 RAIL_REACH away."""
    return max(0.0, 1 - abs(up - anchor) / RAIL_REACH) ** RAIL_CURVE


def rail_png(family: str, intensity: str, colour: str, width: int, height: int, anchor: int) -> bytes:
    """The rail's sky picture, or b"" for a sky that draws none (sun). A storm
    rains hard, as on the forecast tiles."""
    drawn = tile_sky(family, intensity)
    if not drawn:
        return b""
    family, intensity = drawn
    if family in PATCH:
        alpha = _patches(family, intensity, width, height, RAIL_PATCH[family], " rail")
    else:
        alpha = _marks(family, intensity, width, height, RAIL_CELL, RAIL_RAIN_LENGTH, " rail")
    for y in range(height):
        f = RAIL_STRENGTH[family] * rail_fade(height - 1 - y, anchor)
        for i in range(y * width, (y + 1) * width):
            alpha[i] = min(255, round(alpha[i] * f))
    return _png(width, height, bytes.fromhex(colour.lstrip("#")), alpha)


def _png(width, height, rgb, alpha) -> bytes:
    pixels = bytearray((rgb + b"\0") * (width * height))
    pixels[3::4] = alpha
    return _rgba_png(width, height, pixels)


def _rgba_png(width, height, pixels) -> bytes:
    rows = bytearray()
    for py in range(height):
        rows += b"\0" + pixels[py * width * 4:(py + 1) * width * 4]

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b""))


def phase(now: float, sunrise: float, sunset: float) -> str:
    if abs(now - sunrise) <= 1800:
        return "dawn"
    if sunset - 3600 <= now < sunset:
        return "golden"
    if sunset <= now < sunset + 2700:
        return "dusk"
    if sunrise < now < sunset:
        return "day"
    return "night"


def heat_key(t: float) -> str:
    for limit, key in HEAT:
        if t < limit:
            return key
    return HOTTEST


def _in(minutes: int) -> str:
    return f"{minutes}m" if minutes < 60 else f"{minutes // 60}h"


def notable_now(*, wind, gust, aqi, vis_mi, hi, lo, temp, feels, precip):
    """Badges for the Now tab, most pressing first, at most three. A badge with
    `cell` lights that grid cell; with `line`, that hero line; `key` colours it."""
    out = []
    if gust >= 20 or gust - wind >= 10:
        out.append({"text": "gusty", "cell": "Wind"})
    if precip:
        kind, minutes = precip
        out.append({"text": f"{kind} in {_in(minutes)}", "key": RAIN_KEY})
    if aqi is not None and aqi >= 3:
        out.append({"text": "poor air", "cell": "Air"})
    if vis_mi < 2:
        out.append({"text": "low vis", "cell": "Visibility"})
    if hi - lo >= 20:
        out.append({"text": "big swing", "line": 2})
    if abs(feels - temp) >= 8:
        out.append({"text": "feels off"})
    return out[:3]


def next_precip(entries, now, horizon=7200):
    """(kind, minutes) of the first ≥50 % forecast entry in the next two hours.
    entries: [{"dt", "pop", "family"}] in time order."""
    for e in entries:
        if now < e["dt"] <= now + horizon and e.get("pop", 0) >= 0.5:
            kind = {"snow": "snow", "storm": "storms"}.get(e.get("family"), "rain")
            return kind, round((e["dt"] - now) / 60)
    return None


def pop_spec(pop: float):
    """How loud a chance of rain is: None hides it (under 20 %)."""
    if pop < 0.2:
        return None
    strength = min(1.0, (pop - 0.2) / 0.4)
    return {"key": RAIN_KEY, "alpha": round(0.55 + 0.45 * strength, 2), "bold": pop >= 0.6}


def _glyph_key(family: str, night: bool) -> str:
    if night and family in ("sun", "cloud"):
        return PHASE_KEY["night"]
    return CONDITION_KEY.get(family, "HAZE")


def _pop(pop: float) -> str:
    return f"{round(pop * 100)}%" if pop >= 0.2 else ""


def hours_block(slots):
    """slots: [(label, glyph, family, night, temp, pop)]; the glyph is already
    the night variant where one exists (weather.py, NIGHT_GLYPHS)."""
    return {"type": "hours", "slots": [
        {"label": label, "glyph": glyph, "temp": f"{round(t)}°", "pop": _pop(pop),
         "glyph_key": _glyph_key(family, night), "heat_key": heat_key(t), "pop_spec": pop_spec(pop)}
        for label, glyph, family, night, t, pop in slots]}


def days_block(rows, today_hi):
    """rows: [(label, glyph, family, lo, hi, pop, gust)]. One temperature scale
    for the whole week, so the range bars compare across days."""
    out, prev_hi = [], today_hi
    for label, glyph, family, lo, hi, pop, gust in rows:
        out.append({"day": label, "glyph": glyph, "lo": round(lo), "hi": round(hi),
                    "pop": _pop(pop), "pop_spec": pop_spec(pop),
                    "glyph_key": CONDITION_KEY.get(family, "HAZE"),
                    "lo_key": heat_key(lo), "hi_key": heat_key(hi),
                    "mark": pop >= 0.6 or gust >= 20 or abs(hi - prev_hi) >= 15})
        prev_hi = hi
    return {"type": "days", "rows": out,
            "min": min((r["lo"] for r in out), default=0),
            "max": max((r["hi"] for r in out), default=0)}


def frame_key(family):
    """Palette key for the card border; None for sun/unknown (border unchanged)."""
    return None if family == "sun" else CONDITION_KEY.get(family)


_FACT_TYPES = {"wind": (int, float), "gust": (int, float), "aqi": (int, type(None)),
               "vis_mi": (int, float), "hi": (int, float), "lo": (int, float),
               "temp": (int, float), "feels": (int, float)}


def apply_override(facts, override):
    """facts: the notable_now keyword dict. override: parsed JSON or None. Known keys
    replace facts; precip as [kind, minutes] becomes a tuple; unknown keys and wrong
    types are ignored (a bad file must not break the feed). Returns a new dict."""
    out = dict(facts)
    if not isinstance(override, dict):
        return out
    for key, value in override.items():
        if key == "precip":
            if value is None:
                out[key] = None
            elif (isinstance(value, list) and len(value) == 2 and isinstance(value[0], str)
                  and isinstance(value[1], int) and not isinstance(value[1], bool)):
                out[key] = (value[0], value[1])
        elif key in _FACT_TYPES and isinstance(value, _FACT_TYPES[key]) and not isinstance(value, bool):
            out[key] = value
    return out


def _write(data, out):
    if not data:
        return
    import os
    os.makedirs(os.path.dirname(out), exist_ok=True)
    tmp = out + ".tmp"
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, out)
    print(out)


def _rail_main(argv):
    """weather_mood.py rail FAMILY INTENSITY #RRGGBB WIDTH HEIGHT ANCHOR OUT:
    writes OUT (atomically) and prints it; prints nothing for a sky with no picture."""
    family, intensity, colour, width, height, anchor, out = argv
    _write(rail_png(family, intensity, colour, int(width), int(height), int(anchor)), out)


def _card_main(argv):
    """weather_mood.py card FAMILY INTENSITY #RRGGBB PCT OUT: as rail, for card_png."""
    family, intensity, colour, pct, out = argv
    _write(card_png(family, intensity, colour, int(pct)), out)


if __name__ == "__main__":
    import sys
    if sys.argv[1:2] == ["rail"] and len(sys.argv) == 9:
        _rail_main(sys.argv[2:])
    elif sys.argv[1:2] == ["card"] and len(sys.argv) == 7:
        _card_main(sys.argv[2:])
    else:
        sys.exit("usage: weather_mood.py rail FAMILY INTENSITY #RRGGBB WIDTH HEIGHT ANCHOR OUT\n"
                 "       weather_mood.py card FAMILY INTENSITY #RRGGBB PCT OUT")
