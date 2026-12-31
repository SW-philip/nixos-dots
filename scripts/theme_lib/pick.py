"""Options and assembly for `drmis new`: a palette picked one colour at a time.

Pick order is the role order, so nothing here harmonizes or ranks. Every option is
fitted to the surfaces and kept clear of earlier picks before it is offered, so the
colour on screen is the colour the theme gets.
"""
import math
import random
from functools import lru_cache
from itertools import product

from theme_lib.colormath import _theme_mode, delta_e_cie76
from theme_lib.ink import derive_ink
from theme_lib.legibility import (
    MIN_ACCENT_DELTA_E,
    MIN_TEXT_CONTRAST,
    legibility_problems,
    surfaces,
    worst_contrast,
)
from theme_lib.palette import DEPTH_SCALES, fit, ladder, lch, lch_hex, to_floor

OPTIONS = 6

# (horizn slot, derive slot). FLARE and SPOT are MARS and SATURN in to_sky.
ACCENT_STEPS = (("SUN", "VENUS"), ("MOON", "NEPTUNE"), ("STAR", "URANUS"),
                ("METEOR", "JUPITER"), ("FLARE", "MARS"), ("SPOT", "SATURN"))
ACCENT_ORDER = tuple(derived for _, derived in ACCENT_STEPS[:4])

# CIELAB hue windows (centre, half-width in degrees) for the signals.
SIGNAL_HUES = {"FLARE": (25, 35), "SPOT": (155, 45)}

DARK_CEILING_L = 27.0
# A light page is paper, not white: near 96 it glares whatever its tint, and under 84
# the accents have to go so dark to be readable that they run together.
LIGHT_NIGHT_L = (84.0, 89.0)
LIGHT_FIT_L = 86.0
LIGHT_DEPTH = 3.5  # how far below NIGHT the deepest surface sits
LIGHT_MAX_CHROMA = 12.0

# The ΔE bar plus room for hex rounding and later nudges.
_CLEARANCE = MIN_ACCENT_DELTA_E + 2

_HUE_NAMES = ((15, "rose"), (35, "red"), (55, "rust"), (75, "amber"), (100, "gold"), (125, "olive"),
              (165, "green"), (205, "teal"), (250, "sky"), (300, "blue"), (318, "violet"),
              (340, "orchid"), (361, "rose"))


def hue_name(color: str) -> str:
    _, C, h = lch(color)
    if C < 2:
        return "grey"
    deg = math.degrees(h) % 360
    return next(name for end, name in _HUE_NAMES if deg < end)


def light_ladder(night: str) -> dict:
    """Surfaces for a light theme. Stepping down in HSL, as the dark ladder does,
    turns FADE into a mid-tone block of colour that only near-black accents can be
    read on; this stays close to the page and lets the HORIZON edge do the separating."""
    L, C, h = lch(night)

    def step(down: float, tint: float = 0.0) -> str:
        return lch_hex(L - min(down, LIGHT_DEPTH), min(C + tint, LIGHT_MAX_CHROMA), h)

    p = {"NIGHT": night, "PIT": step(1, 0.3), "DUSK": step(2, 0.7), "GLOAM": step(3, 1), "FADE": step(3.5, 1.2)}
    p["PIT_SURFACE"], p["PIT_OVERLAY"] = p["DUSK"], p["FADE"]
    for slot, down in (("NIGHT", 0.0), ("DUSK", 2.0), ("FADE", 3.5)):
        p[f"GRAD_{slot}_HI"] = step(down - 1)
        p[f"GRAD_{slot}_LO"] = step(down + 1, 1)
    return p


def fit_ground(color: str, light: bool) -> str:
    """`color` as a usable NIGHT: its hue, inside the mode's lightness and chroma.
    One from the other mode says nothing about how light to be, so it gets LIGHT_FIT_L."""
    L, C, h = lch(color)
    if light:
        lo, hi = LIGHT_NIGHT_L
        return lch_hex(LIGHT_FIT_L if L < 50 else min(max(L, lo), hi), min(C, 9.0), h)
    return lch_hex(min(L, 13.0), min(C, 20.0), h)


@lru_cache(maxsize=32)
def _scales(night: str) -> tuple[float, ...]:
    """Dark elevation scales worth trying. A saturated ground climbs so high at full
    depth that six distinct readable accents no longer fit above it."""
    ok = tuple(s for s in DEPTH_SCALES
               if max(lch(c)[0] for c in surfaces(ladder(night, True, s))) <= DARK_CEILING_L)
    return ok or DEPTH_SCALES[-1:]


def _ladder(night: str, scale: float | None = None) -> dict:
    if _theme_mode(night) == "light":
        return light_ladder(night)
    return ladder(night, True, scale or _scales(night)[0])


def surfaces_for(night: str) -> dict:
    """Surfaces and ink, for the preview while accents are still missing."""
    p = _ladder(night)
    return p | derive_ink(night, surfaces(p))


def fit_accent(night: str, color: str) -> str:
    """`color` moved just far enough in lightness to be readable on every surface."""
    return to_floor(color, surfaces(_ladder(night)), MIN_TEXT_CONTRAST)


def _spread(candidates: list[str], n: int, taken: list[str], least: float) -> list[str]:
    """Up to `n` of `candidates` that look different from each other: as different as
    there is room for, never closer than ΔE `least`."""
    chosen = []
    for apart in (30, 24, 18, 14, 1):
        if apart < least:
            break
        for c in candidates:
            if len(chosen) == n:
                return chosen
            if all(delta_e_cie76(c, x) >= apart for x in chosen + taken):
                chosen.append(c)
    return chosen


def ground_options(light: bool, rng: random.Random, source: dict | None = None) -> list[str]:
    first = [fit_ground(source["NIGHT"], light)] if source else []
    turn = rng.uniform(0, 60)
    fresh = []
    for i in range(OPTIONS - len(first)):
        L = rng.uniform(*LIGHT_NIGHT_L) if light else rng.uniform(5, 12)
        C = rng.uniform(5, 10) if light else rng.uniform(6, 17)
        fresh.append(lch_hex(L, C, math.radians(turn + i * 360 / (OPTIONS - len(first)))))
    # One that is nearly neutral, so plain paper or a plain black is always on offer.
    L, _, h = lch(fresh[-1])
    fresh[-1] = lch_hex(L, 1.0, h)
    return first + fresh


def clear_of(color: str, picks: list[str]) -> bool:
    """Tells apart from every pick, or is one of them: a red theme's error may be its main red."""
    return color in picks or all(delta_e_cie76(color, p) >= MIN_ACCENT_DELTA_E for p in picks)


def _off_hue(deg: float, centre: float) -> float:
    return abs((deg - centre + 180) % 360 - 180)


@lru_cache(maxsize=8)
def _readable(night: str) -> tuple[tuple[int, str], ...]:
    """(hue, colour) for everything worth offering as text on `night`'s surfaces."""
    grounds = surfaces(_ladder(night))
    lights = (56, 50, 44) if _theme_mode(night) == "light" else (64, 72, 80, 88)
    found = {}
    for deg, L, C in product(range(0, 360, 10), lights, (34, 50, 68)):
        c = to_floor(lch_hex(L, C, math.radians(deg)), grounds, MIN_TEXT_CONTRAST)
        if worst_contrast(c, grounds) >= MIN_TEXT_CONTRAST:
            found.setdefault(c, deg)
    return tuple((deg, c) for c, deg in found.items())


def accent_options(night: str, picks: list[str], rng: random.Random, source: dict | None = None) -> list[str]:
    """Six colours for the next accent after `picks`."""
    slot = ACCENT_STEPS[len(picks)][0]
    first = []
    if source:
        own = fit_accent(night, source[slot])
        if clear_of(own, picks):
            first = [own]

    def pool(centre: float, half_width: float) -> list[str]:
        out = [c for deg, c in _readable(night)
               if _off_hue(deg, centre) <= half_width
               and all(delta_e_cie76(c, p) >= _CLEARANCE for p in picks)]
        rng.shuffle(out)
        return out

    centre, half_width = SIGNAL_HUES.get(slot, (0, 180))
    if slot in SIGNAL_HUES:
        first += [p for p in picks if p not in first and lch(p)[1] >= 25
                  and _off_hue(math.degrees(lch(p)[2]), centre) <= half_width][:2]

    # An earlier pick can own a signal's hue. Look further round the wheel before
    # filling up with near-copies.
    chosen = []
    for width, least in [(w, 14) for w in range(half_width, 181, 20)] + [(180, 1)]:
        missing = OPTIONS - len(first) - len(chosen)
        if missing <= 0:
            break
        chosen += _spread(pool(centre, width), missing, first + chosen, least)
    return first + chosen


def suggest(source: dict, light: bool) -> tuple[str, list[str]]:
    """A whole palette in `source`'s own colours for the other mode. A colour that lands
    too near an earlier one gives way to the closest readable one that doesn't, unless
    the two are that near in `source` as well (the ghost themes are muted on purpose)."""
    night, picks, slots = fit_ground(source["NIGHT"], light), [], [slot for slot, _ in ACCENT_STEPS]
    for slot in slots:
        own = fit_accent(night, source[slot])
        if any(not clear_of(own, [p]) and clear_of(source[slot], [source[other]]) and source[slot] != source[other]
               for p, other in zip(picks, slots)):
            apart = [c for _, c in _readable(night) if all(delta_e_cie76(c, p) >= _CLEARANCE for p in picks)]
            own = min(apart, key=lambda c: delta_e_cie76(c, own), default=own)
        picks.append(own)
    return night, picks


def compose(night: str, accents: list[str]) -> dict:
    """Derived palette for a ground and six accents in ACCENT_STEPS order."""
    light = _theme_mode(night) == "light"
    seeds = {derived: c for (_, derived), c in zip(ACCENT_STEPS, accents, strict=True)}
    # A light ladder is already as shallow as it gets.
    for scale in ((None,) if light else _scales(night)):
        p = fit(seeds | _ladder(night, scale), not light, picked=True)
        if not legibility_problems(p):
            break
    return p | {"CHG_FULL": p["SATURN"], "CHG_GIBBOUS": p["URANUS"], "CHG_HALF": p["NEPTUNE"],
                "CHG_CRESCENT": p["AURORA"], "CHG_NEW": p["MARS"]}
