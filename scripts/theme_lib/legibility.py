"""Text legibility floors, checked against every surface text actually sits on.

Works on both a derive_full_palette dict and a to_sky palette dict: each check uses
whichever of its keys the palette carries.
"""
from itertools import combinations

from theme_lib.colormath import contrast_ratio, delta_e_cie76

# FADE is waybar's bar fill and .module and swaync/nemo/firefox/tmux chrome; GLOAM
# backs firefox/zed rows; MURK (GRAD_DUSK_LO before to_sky) is swaync's and
# lix-logout's trough. The GRAD_* stops are never behind text.
TEXT_SURFACES = ("NIGHT", "DUSK", "FADE", "GLOAM", "MURK", "GRAD_DUSK_LO",
                 "PIT", "PIT_SURFACE", "PIT_OVERLAY")

MIN_LIGHT_CONTRAST = 7.0
MIN_TEXT_CONTRAST = 4.5
MIN_HAZE_CONTRAST = 3.0
MIN_ACCENT_DELTA_E = 25.0

DERIVED_ACCENTS = ("MARS", "VENUS", "NEPTUNE", "URANUS", "JUPITER", "SATURN")
SKY_ACCENTS = ("SUN", "MOON", "STAR", "METEOR")
# FLARE/SPOT are MARS/SATURN under another name, but in a to_sky palette dict
# they may not be among the four ranked accents.
_SKY_DISTINCT = SKY_ACCENTS + ("FLARE", "SPOT")
SIGNALS = ("FLARE", "AURORA", "SPOT", "ECLIPSE", "CORONA")

TEXT_FLOORS = {
    "LIGHT": MIN_LIGHT_CONTRAST,
    "DAWN": MIN_TEXT_CONTRAST,
    "HAZE": MIN_HAZE_CONTRAST,
    **{k: MIN_TEXT_CONTRAST for k in DERIVED_ACCENTS + SKY_ACCENTS + SIGNALS},
}


def surfaces(p: dict) -> list[str]:
    return [p[k] for k in TEXT_SURFACES if k in p]


def worst_contrast(color: str, grounds: list[str]) -> float:
    return min(contrast_ratio(color, g) for g in grounds)


def contrast_problems(p: dict) -> list[str]:
    """Every text slot under its floor on its worst surface."""
    problems = []
    named = [k for k in TEXT_SURFACES if k in p]
    for key, floor in TEXT_FLOORS.items():
        if key not in p:
            continue
        c, on = min((contrast_ratio(p[key], p[s]), s) for s in named)
        if c < floor:
            problems.append(f"{key} contrast {c:.1f} on {on} (< {floor})")
    return problems


def distinctness_problems(p: dict) -> list[str]:
    """Every accent pair closer than the ΔE distinctness bar."""
    problems = []
    keys = [k for k in DERIVED_ACCENTS if k in p] or [k for k in _SKY_DISTINCT if k in p]
    seen = {}
    for k in keys:
        seen.setdefault(p[k].lower(), k)
    accents = list(seen.values())
    for a, b in combinations(accents, 2):
        de = delta_e_cie76(p[a], p[b])
        if de < MIN_ACCENT_DELTA_E:
            problems.append(f"{a}/{b} ΔE {de:.0f} (< {MIN_ACCENT_DELTA_E:.0f}), too close")
    return problems


def legibility_problems(p: dict) -> list[str]:
    return contrast_problems(p) + distinctness_problems(p)
