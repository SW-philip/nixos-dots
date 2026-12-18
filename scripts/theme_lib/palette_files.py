"""Palette serializers — the only theme files the live (Nix/drmis) pipeline consumes.

`palette-<slug>.nix` is imported by home/theme/default.nix to build every live app
config; `palette-<slug>.sh` feeds waybar and the wallpaper scripts.
"""
from pathlib import Path

from theme_lib.colormath import _hex_to_hsl, _hsl_to_hex, _theme_mode


def write_nix(path: Path, p: dict, name: str):
    # allThemes falls back to ARC == "13px" for light themes; say it outright instead.
    is_light_line = "  isLight = true;\n" if _theme_mode(p["NIGHT"]) == "light" else ""
    path.write_text(f"""\
{{
  # ── Ground ────────────────────────────────────────────────────
  NIGHT = "{p['NIGHT']}";
  DUSK  = "{p['DUSK']}";
  FADE  = "{p['FADE']}";
  GLOAM = "{p['GLOAM']}";
  MURK  = "{p['MURK']}";

  # ── Ink ───────────────────────────────────────────────────────
  LIGHT = "{p['LIGHT']}";
  DAWN  = "{p['DAWN']}";
  HAZE  = "{p['HAZE']}";

  # ── Accent ────────────────────────────────────────────────────
  SUN    = "{p['SUN']}";
  MOON   = "{p['MOON']}";
  STAR   = "{p['STAR']}";
  METEOR = "{p['METEOR']}";

  # ── Signal ────────────────────────────────────────────────────
  FLARE   = "{p['FLARE']}";
  AURORA  = "{p['AURORA']}";
  SPOT    = "{p['SPOT']}";
  ECLIPSE = "{p['ECLIPSE']}";

  # ── Edge ──────────────────────────────────────────────────────
  HORIZON = "{p['HORIZON']}";
  CORONA  = "{p['CORONA']}";
  UMBRA   = "{p['UMBRA']}";

  # ── Shell ─────────────────────────────────────────────────────
  PIT         = "{p['PIT']}";
  PIT_SURFACE = "{p['PIT_SURFACE']}";
  PIT_OVERLAY = "{p['PIT_OVERLAY']}";

  # ── Charge ────────────────────────────────────────────────────
  CHG_FULL     = "{p['CHG_FULL']}";
  CHG_GIBBOUS  = "{p['CHG_GIBBOUS']}";
  CHG_HALF     = "{p['CHG_HALF']}";
  CHG_CRESCENT = "{p['CHG_CRESCENT']}";
  CHG_NEW      = "{p['CHG_NEW']}";

  # ── Meta ──────────────────────────────────────────────────────
  ARC               = "{p['ARC']}";
{is_light_line}  HALO              = "{p['HALO']}";
  UMBRA_RGB         = "{p['UMBRA_RGB']}";
  UMBRA_A_OUTER     = "{p['UMBRA_A_OUTER']}";
  UMBRA_A_DROP      = "{p['UMBRA_A_DROP']}";
  UMBRA_A_HOVER     = "{p['UMBRA_A_HOVER']}";
  UMBRA_A_INSET_TOP = "{p['UMBRA_A_INSET_TOP']}";
  UMBRA_A_INSET_BOT = "{p['UMBRA_A_INSET_BOT']}";
  UMBRA_A_BORDER    = "{p['UMBRA_A_BORDER']}";

  # ── Derived ───────────────────────────────────────────────────
  SUN_RGB       = "{p['SUN_RGB']}";
  FLARE_RGB     = "{p['FLARE_RGB']}";
  GRAD_DUSK_HI  = "{p['GRAD_DUSK_HI']}";
  GRAD_DUSK_LO  = "{p['GRAD_DUSK_LO']}";
  GRAD_FADE_HI  = "{p['GRAD_FADE_HI']}";
  GRAD_FADE_LO  = "{p['GRAD_FADE_LO']}";
  GRAD_NIGHT_HI = "{p['GRAD_NIGHT_HI']}";
  GRAD_NIGHT_LO = "{p['GRAD_NIGHT_LO']}";
}}
""")

SEED_KEYS = ("NIGHT", "MARS", "VENUS", "NEPTUNE", "URANUS")


def write_sh(path: Path, p: dict, name: str, seeds: dict | None = None):
    """Writes a full shell-compatible palette for Waybar and wallpaper scripts.

    `seeds` are the 5 original input colors (NIGHT/MARS/VENUS/NEPTUNE/URANUS), emitted as
    SEED_* exports so `auto-theme.py --batch --force` can re-derive the palette
    later — the horizn palette itself no longer carries them.
    """
    lines = [
        "#!/usr/bin/env bash",
        f"# {name} — generated palette",
        "",
        "# --- All Theme Variables ---"
    ]

    # Export every key found in the palette dictionary
    for key, value in p.items():
        lines.append(f'export {key}="{value}"')

    # Ensure explicit wallpaper mapping is also present
    # BG_DARK/BG_LIGHT: grey gradient hued with the theme's dominant color.
    # Use BASE hue when chromatic, else fall back to LOVE.
    # Saturation is deliberately visible (not near-zero): below ~0.2, hex
    # rounding collapses unrelated dark/cool hues onto the same few RGB
    # triples (e.g. rose-pine, raven, and purple-rain all landed within a
    # couple hex digits of each other), so themes stopped reading as themed
    # at all and just looked like plain grey. 0.30/0.15 keeps the paper base
    # muted while still separating themes (visually verified 2026-07-05).
    _wsh, _wss, _wsl = _hex_to_hsl(p.get("NIGHT", "#1a1a1a"))
    _wh = _wsh if _wss >= 0.15 else _hex_to_hsl(p.get("FLARE", "#808080"))[0]
    if _wsl < 0.5:
        _bg_dark  = _hsl_to_hex(_wh, 0.30, 0.17)
        _bg_light = _hsl_to_hex(_wh, 0.32, 0.29)
    else:
        _bg_dark  = _hsl_to_hex(_wh, 0.15, 0.72)
        _bg_light = _hsl_to_hex(_wh, 0.14, 0.92)
    lines.extend([
        "",
        "# --- Wallpaper Mapping ---",
        f'export BG_DARK="{_bg_dark}"',
        f'export BG_LIGHT="{_bg_light}"',
        f'export ICE_SHADOW="{p.get("NIGHT", "#1a1a1a")}"',
        f'export ICE_MID="{p.get("FLARE", p.get("METEOR", "#ff00ff"))}"',
        f'export ICE_HIGHLIGHT="{p.get("MOON", p.get("SUN", "#ffffff"))}"',
        f'export CONE_SHADOW="{p.get("SPOT", "#965a28")}"',
        f'export CONE_MID="{p.get("METEOR", "#d28e46")}"',
        'export STICKER_COLOR="#ffffff"'
    ])

    if seeds:
        lines.append("")
        lines.append("# --- Seeds (original input colors, for `--batch --force` re-derive) ---")
        lines.extend(f'export SEED_{k}="{seeds[k]}"' for k in SEED_KEYS if k in seeds)

    path.write_text("\n".join(lines) + "\n")
    path.chmod(0o755)
