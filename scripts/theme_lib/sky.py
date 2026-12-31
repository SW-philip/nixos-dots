"""Translate a derived palette dict into the lean 44-key horizn palette."""
from theme_lib.colormath import _hex_to_hsl

ACCENTS = ["MARS", "VENUS", "NEPTUNE", "URANUS", "JUPITER", "SATURN"]


def vividness(hex_color: str) -> float:
    """Chroma proxy: peaks at saturated, mid-lightness colors (HSL)."""
    _, s, l = _hex_to_hsl(hex_color)
    return s * (1 - abs(2 * l - 1))


def rank_accents(p: dict) -> list[str]:
    """The six accent hexes ordered by vividness desc.
    Ties broken by saturation, then the canonical ACCENTS order (determinism)."""
    order = {k: i for i, k in enumerate(ACCENTS)}
    def sort_key(k):
        _, s, _l = _hex_to_hsl(p[k])
        return (-vividness(p[k]), -s, order[k])
    return [p[k] for k in sorted(ACCENTS, key=sort_key)]


def _rgb(hex_color: str) -> str:
    h = hex_color.lstrip("#")
    return f"{int(h[0:2],16)},{int(h[2:4],16)},{int(h[4:6],16)}"


def to_sky(p: dict, order: tuple | None = None) -> dict:
    """Derived palette dict -> the 44-key horizn palette dict. `order` names the
    accents that become SUN, MOON, STAR and METEOR; without it vividness decides."""
    r = [p[k] for k in order] if order else rank_accents(p)
    m = {
        # Ground
        "NIGHT": p["NIGHT"], "DUSK": p["DUSK"], "FADE": p["FADE"],
        "GLOAM": p["GLOAM"], "MURK": p["GRAD_DUSK_LO"],
        # Ink
        "LIGHT": p["LIGHT"], "DAWN": p["DAWN"], "HAZE": p["HAZE"],
        # Accent, ranked
        "SUN": r[0], "MOON": r[1], "STAR": r[2], "METEOR": r[3],
        # Signal, theme-tinted: ECLIPSE reuses STAR
        "FLARE": p["FLARE"], "AURORA": p["AURORA"], "SPOT": p["SPOT"], "ECLIPSE": r[2],
        # Edge
        "HORIZON": p["HORIZON"], "CORONA": p["CORONA"], "UMBRA": p["UMBRA"],
        # Shell
        "PIT": p["PIT"], "PIT_SURFACE": p["PIT_SURFACE"], "PIT_OVERLAY": p["PIT_OVERLAY"],
        # Charge
        "CHG_FULL": p["CHG_FULL"], "CHG_GIBBOUS": p["CHG_GIBBOUS"], "CHG_HALF": p["CHG_HALF"],
        "CHG_CRESCENT": p["CHG_CRESCENT"], "CHG_NEW": p["CHG_NEW"],
        # Meta (FONT_SIZE_BAR/ICON_SHADOW/alphas are not in the derive dict — supply here)
        "ARC": p.get("FONT_SIZE_BAR", "12px"),
        "HALO": p.get("ICON_SHADOW", "0 1px 2px rgba(0,0,0,0.80)"),
        "UMBRA_RGB": p["UMBRA_RGB"],
        "UMBRA_A_OUTER": "0.50", "UMBRA_A_DROP": "0.55", "UMBRA_A_HOVER": "0.65",
        "UMBRA_A_INSET_TOP": "0.08", "UMBRA_A_INSET_BOT": "0.30", "UMBRA_A_BORDER": "0.07",
        # Derived
        "FLARE_RGB": p["FLARE_RGB"],
        "GRAD_DUSK_HI": p["GRAD_DUSK_HI"], "GRAD_DUSK_LO": p["GRAD_DUSK_LO"],
        "GRAD_FADE_HI": p["GRAD_FADE_HI"], "GRAD_FADE_LO": p["GRAD_FADE_LO"],
        "GRAD_NIGHT_HI": p["GRAD_NIGHT_HI"], "GRAD_NIGHT_LO": p["GRAD_NIGHT_LO"],
    }
    m["SUN_RGB"] = _rgb(m["SUN"])
    return m
