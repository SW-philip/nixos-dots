#!/usr/bin/env python3
"""make-splotch-bg.py — generate a per-theme organic blurred-blob
wallpaper: writes wallpaper-background.svg and rasterises it to
wallpaper-<slug>.png (via resvg), plus wallpaper-<slug>-pos1..4.png
(same blobs re-seeded, one layout per workspace slot), the sun series
wallpaper-<slug>-sun01..12.png and wallpaper-pit.png.

Two blobs sit over a flat, hue-free dark gray field (FLAT_BG — the same
fixed color on every theme, not derived from the theme's own palette) so
the blobs' own hue never has to compete with a tinted background. The
pair is the theme's own colour combination, pinned in its tracked
wallpaper-blobs file ("#rrggbb #rrggbb"): the palettes share their
accents, so colours picked from them make every theme's wallpaper look
alike; a third colour there replaces the gray field. A theme with no pin falls back to picking from its palette: hued,
visible against FLAT_BG and perceptually distinct from each other (the
accents first, ACCENT_VARS, then BLOB_CANDIDATE_VARS, then synthesis).
The two blobs sit on a seeded random axis through the canvas centre, one
on each side, at independently-drawn distances; seeded from the theme's
slug so re-running reproduces the same layout. A fine-linen weave is
baked in over the blobs as the wallpaper texture.

The sun series is one layout in SUN_STEPS steps from night to noon: each
step a little brighter (field and blob opacity) and the blobs turned a
little further, so Pinnacle's sun-driven wallpaper changes slightly at
each step (home/pinnacle/config/wallpaper.lua; drmis caches the series).

Usage:
  make-splotch-bg.py [--sun] <theme-dir>
  make-splotch-bg.py [--sun] --all [themes-root]

--sun renders only the sun series, leaving the plain picture, the posN
layouts and the pit as they are.
"""
import colorsys
import math
import os
import random
import re
import shutil
import subprocess
import sys
import zlib
from concurrent.futures import ProcessPoolExecutor, as_completed
from pathlib import Path

import pit_bg  # noqa: E402  (sibling module; script dir is on sys.path)

W, H = 1920, 1080
VARIANTS = 5
SUN_STEPS = 12      # ~30 min apart at the equinox (see the spec's Phase 1)
BLOBS = 2
DIFFUSE_STDDEV = 90

# Fixed, hue-free dark slate gray — identical across every theme so the
# base field never competes for attention with the blobs' own theme hue.
FLAT_BG = "#242424"
# Light themes get the mirror-image field: same hue-free idea, light end.
FLAT_BG_LIGHT = "#d4d4d4"  # about as light as a light theme's page, so it never outshines it

REPO = Path(__file__).resolve().parent.parent
DEFAULT_THEMES_ROOT = REPO / "themes"

# The two blobs sit on a seeded random axis through the canvas centre, one
# on each side, each at an independently-drawn distance in [D_MIN, D_MAX].
CENTER = (W / 2, H / 2)
D_MIN = 0.0
D_MAX = 0.32 * W   # max blob-centre distance from canvas centre

# Sun series, night → noon: field and blob opacity ramp up, the layout
# turns SUN_TURN in all.
SUN_FIELD_DARK = ("#141414", FLAT_BG)
SUN_FIELD_LIGHT = ("#a6a6a6", FLAT_BG_LIGHT)
SUN_OPACITY = (0.45, 1.0)
SUN_OPACITY_LIGHT = (0.85, 0.85)  # stronger blobs darken a light field
SUN_TURN = math.radians(24)


# The theme's accents, in the order blob colors are taken from them.
ACCENT_VARS = ("SUN", "MOON", "STAR", "METEOR", "FLARE", "SPOT", "AURORA", "ECLIPSE", "CORONA")

# Non-logo palette vars, in priority order, considered as blob fill
# candidates — CORONA/HAZE first since they're the most vivid non-logo
# accents (for chromatic themes) or read as plain neutral gray (for
# monochrome ones); DAWN/LIGHT last since they're near-white by
# construction and always fail is_hued()'s saturation floor — they're
# never picked directly here, only ever used as synthesis donors.
BLOB_CANDIDATE_VARS = ("CORONA", "HAZE", "HORIZON", "FADE", "DUSK", "GLOAM", "MURK", "DAWN", "LIGHT")

DEFAULT_COLORS = {
    "NIGHT": "#000000", "SUN": "#8a7070", "MOON": "#978d8b",
    "STAR": "#dbd8d7", "METEOR": "#a8a8a8", "FLARE": "#8a7070", "SPOT": "#978d8b",
    "AURORA": "#8a7070", "ECLIPSE": "#978d8b",
    "LIGHT": "#e6e6e6", "DAWN": "#bfbfbf", "HAZE": "#8c8c8c",
    "CORONA": "#7c6565", "HORIZON": "#595959", "DUSK": "#181616", "FADE": "#2e292a",
    "GLOAM": "#1f1f1f", "MURK": "#0d0c0c",
}


def load_colors(theme_dir):
    colors = dict(DEFAULT_COLORS)
    theme_dir = Path(theme_dir)
    pal = next((theme_dir / f for f in sorted(os.listdir(theme_dir))
                if f.startswith("palette-") and f.endswith(".sh")), None) \
        if theme_dir.is_dir() else None
    if pal:
        txt = pal.read_text()
        for k in list(colors):
            m = re.search(rf'export\s+{k}\s*=\s*"?(#[0-9a-fA-F]{{6}})"?', txt)
            if m:
                colors[k] = m.group(1)
    return colors


HUED_MIN_SAT = 0.25
HUED_LIGHT_HI = 0.90
MIN_CONTRAST_VS_BG = 1.6
BOOST_TARGET_SAT = 0.50
BOOST_LIGHT_LO = 0.35
BOOST_LIGHT_HI = 0.65
MIN_DELTA_E = 25.0


def _hls(hexcolor):
    hexcolor = hexcolor.lstrip("#")
    r, g, b = (int(hexcolor[i:i + 2], 16) / 255 for i in (0, 2, 4))
    return colorsys.rgb_to_hls(r, g, b)


def _from_hls(h, l, s):
    h = h % 1.0
    r, g, b = colorsys.hls_to_rgb(h, l, s)
    return f"#{round(r * 255):02x}{round(g * 255):02x}{round(b * 255):02x}"


def _srgb_to_linear(v):
    v = v / 255
    return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4


def _luminance(hexcolor):
    hexcolor = hexcolor.lstrip("#")
    r, g, b = (int(hexcolor[i:i + 2], 16) for i in (0, 2, 4))
    return 0.2126 * _srgb_to_linear(r) + 0.7152 * _srgb_to_linear(g) + 0.0722 * _srgb_to_linear(b)


def _contrast_vs_bg(hexcolor, bg=FLAT_BG):
    """WCAG contrast ratio against FLAT_BG. A color can clear the
    saturation floor and still be indistinguishable from FLAT_BG's own
    lightness (14%) if it's merely 'not literally black' — this is the
    actual visibility guarantee is_hued() needs, not an absolute
    lightness cutoff."""
    lum, bg_lum = _luminance(hexcolor), _luminance(bg)
    lighter, darker = max(lum, bg_lum), min(lum, bg_lum)
    return (lighter + 0.05) / (darker + 0.05)


_LAB_WHITE = (95.047, 100.0, 108.883)  # CIE D65


def _rgb_to_xyz(hexcolor):
    hexcolor = hexcolor.lstrip("#")
    r, g, b = (int(hexcolor[i:i + 2], 16) / 255 for i in (0, 2, 4))
    def lin(v):
        return ((v + 0.055) / 1.055) ** 2.4 if v > 0.04045 else v / 12.92
    r, g, b = lin(r), lin(g), lin(b)
    return (
        r * 41.24 + g * 35.76 + b * 18.05,
        r * 21.26 + g * 71.52 + b * 7.22,
        r * 1.93 + g * 11.92 + b * 95.05,
    )


def _xyz_to_lab(xyz):
    x, y, z = (v / w for v, w in zip(xyz, _LAB_WHITE))
    def f(t):
        return t ** (1 / 3) if t > 0.008856 else (7.787 * t) + (16 / 116)
    fx, fy, fz = f(x), f(y), f(z)
    return 116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)


def _delta_e(hex1, hex2):
    """CIE76 perceptual color distance. Two colors can be hex-inequal yet
    look identical once blurred (e.g. a theme's SUN and its CORONA
    accent are often near-twin shades) — exact-hex exclusion doesn't
    catch that; ΔE does."""
    lab1, lab2 = _xyz_to_lab(_rgb_to_xyz(hex1)), _xyz_to_lab(_rgb_to_xyz(hex2))
    return sum((a - b) ** 2 for a, b in zip(lab1, lab2)) ** 0.5


def is_hued(hexcolor, bg=FLAT_BG):
    """True for anything that reads as an actual color, visible against
    FLAT_BG — false for black, white, the low-saturation structural
    grays used for UI chrome (HAZE/HORIZON/GLOAM/MURK/...), and anything too
    close in luminance to FLAT_BG itself to register as a distinct blob."""
    _h, l, s = _hls(hexcolor)
    if s < HUED_MIN_SAT or l > HUED_LIGHT_HI:
        return False
    return _contrast_vs_bg(hexcolor, bg) >= MIN_CONTRAST_VS_BG


def is_distinct(hexcolor, others):
    return all(_delta_e(hexcolor, o) >= MIN_DELTA_E for o in others)


def synthesize_hued(colors, var_list, distinct_from=frozenset(), bg=FLAT_BG):
    """Fallback for themes with no hued-and-distinct color in var_list
    (e.g. the intentionally near-monochrome onyx-mauve/slate-lavender):
    take the highest-saturation existing color as a hue donor, then walk
    a small deterministic grid of hue offsets and lightness values until
    the result clears both is_hued() and, if given, is_distinct() —
    guaranteeing the fallback always meets the same bar a direct pick
    would have to. Widens the donor search to the full palette if every
    var in var_list has zero saturation."""
    donors = [colors[v] for v in var_list if colors.get(v) and colors[v] not in distinct_from]
    if not donors or all(_hls(c)[2] == 0 for c in donors):
        donors = [c for c in colors.values() if c not in distinct_from]
    best_hex, best_key = None, None
    for c in donors:
        _h, l, s = _hls(c)
        key = (s, l)
        if best_key is None or key > best_key:
            best_key, best_hex = key, c
    h0, l0, s0 = _hls(best_hex)
    new_s = max(s0, BOOST_TARGET_SAT)
    candidate = None
    for hue_offset_deg in (0, 30, 60, 90, 120, 150, 180):
        h = h0 + hue_offset_deg / 360
        l = min(max(l0, BOOST_LIGHT_LO), BOOST_LIGHT_HI)
        while l <= 0.85:
            candidate = _from_hls(h, l, new_s)
            if is_hued(candidate, bg) and is_distinct(candidate, distinct_from):
                return candidate
            l += 0.02
    return candidate


def pick_blob_colors(colors, bg=FLAT_BG, n=BLOBS):
    """n blob fill colors, each hued, visible against bg and perceptually
    distinct from the others: the theme's accents first (ACCENT_VARS), then
    the rest of the palette, then synthesis for a theme that runs out. After
    the first, each is the candidate furthest from those already picked, so
    a theme's pink beats a second shade of its blue."""
    order = ACCENT_VARS + BLOB_CANDIDATE_VARS
    picked = []
    while len(picked) < n:
        pool = []
        for tier in (ACCENT_VARS, BLOB_CANDIDATE_VARS):  # ground/edge tones only once accents run out
            pool = [colors[v] for v in tier
                    if colors.get(v) and is_hued(colors[v], bg) and is_distinct(colors[v], picked)]
            if pool:
                break
        if pool:
            # max() keeps the first of equals, so ties go to palette order
            c = max(pool, key=lambda x: min((_delta_e(x, p) for p in picked), default=0))
        else:
            c = synthesize_hued(colors, order, distinct_from=set(picked), bg=bg)
        picked.append(c)
    return picked


def pins(theme_dir):
    f = Path(theme_dir) / "wallpaper-blobs"
    return re.findall(r"#[0-9a-fA-F]{6}", f.read_text()) if f.is_file() else []


def pinned_colors(theme_dir):
    found = pins(theme_dir)
    return found[:BLOBS] if len(found) in (BLOBS, BLOBS + 1) else None


def seed_for(slug):
    return zlib.crc32(slug.encode())


def blob_path(cx, cy, r, wobbles, n=64):
    """Closed rounded blob: radius perturbed by a few overlaid sine waves,
    walked with cubic-bezier segments so the boundary stays smooth."""
    def radius(theta):
        rr = r
        for amp, freq, phase in wobbles:
            rr += amp * math.sin(freq * theta + phase)
        return rr

    pts = []
    for i in range(n):
        theta = 2 * math.pi * i / n
        rr = radius(theta)
        pts.append((cx + rr * math.cos(theta), cy + rr * math.sin(theta)))

    d = f"M {pts[0][0]:.1f},{pts[0][1]:.1f} "
    k = 0.55
    for i in range(n):
        p0 = pts[i]
        p1 = pts[(i + 1) % n]
        pm1 = pts[(i - 1) % n]
        p2 = pts[(i + 2) % n]
        c1 = (p0[0] + (p1[0] - pm1[0]) * k / 6, p0[1] + (p1[1] - pm1[1]) * k / 6)
        c2 = (p1[0] - (p2[0] - p0[0]) * k / 6, p1[1] - (p2[1] - p0[1]) * k / 6)
        d += f"C {c1[0]:.1f},{c1[1]:.1f} {c2[0]:.1f},{c2[1]:.1f} {p1[0]:.1f},{p1[1]:.1f} "
    return d + "Z"


def make_wobbles(rng, r):
    return [
        (rng.uniform(0.08, 0.12) * r, rng.choice([3, 4]), rng.uniform(0, 2 * math.pi)),
        (rng.uniform(0.04, 0.06) * r, rng.choice([5, 6]), rng.uniform(0, 2 * math.pi)),
        (rng.uniform(0.02, 0.03) * r, rng.choice([7, 8, 9]), rng.uniform(0, 2 * math.pi)),
    ]


def field_for(theme_dir):
    """The pinned field if there is one; light themes (isLight = true) get FLAT_BG_LIGHT."""
    if len(pins(theme_dir)) == BLOBS + 1:
        return pins(theme_dir)[BLOBS]
    for f in sorted(os.listdir(theme_dir)):
        if (f.startswith("palette-") and f.endswith(".nix")
                and re.search(r"^\s*isLight\s*=\s*true;", (Path(theme_dir) / f).read_text(), re.MULTILINE)):
            return FLAT_BG_LIGHT
    return FLAT_BG


def _mix(hex1, hex2, t):
    a = [int(hex1.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]
    b = [int(hex2.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]
    return "#" + "".join(f"{round(x + (y - x) * t):02x}" for x, y in zip(a, b))


def sun_look(theme_dir, step):
    """(field, blob opacity, turn) for sun step 1..SUN_STEPS, night → noon."""
    t = (step - 1) / (SUN_STEPS - 1)
    light = field_for(theme_dir) == FLAT_BG_LIGHT
    (lo, hi), (o0, o1) = (SUN_FIELD_LIGHT, SUN_OPACITY_LIGHT) if light else (SUN_FIELD_DARK, SUN_OPACITY)
    return _mix(lo, hi, t), o0 + (o1 - o0) * t, SUN_TURN * t


def plan_blobs(theme_dir, variant=0, turn=0.0):
    """variant: 0 the plain picture, 1.. the posN layouts, "sun" the sun
    series' layout; turn rotates the layout about the centre."""
    theme_dir = Path(theme_dir)
    # variant 0 keeps the original seed
    rng = random.Random(seed_for(theme_dir.name if not variant else f"{theme_dir.name}#{variant}"))
    colors = load_colors(theme_dir)

    pinned = pinned_colors(theme_dir)
    blob_colors = pick_blob_colors(colors, field_for(theme_dir))
    # shuffled even when pinned, so the seeded stream (and the layout) matches
    # the pictures the pins were read back from
    rng.shuffle(blob_colors)
    if pinned:
        blob_colors = pinned

    theta = rng.uniform(0, 2 * math.pi) + turn
    ux, uy = math.cos(theta), math.sin(theta)
    cx0, cy0 = CENTER

    third_r = math.sqrt((W * H / 3) / math.pi)
    blobs = []
    for sign, color in ((+1, blob_colors[0]), (-1, blob_colors[1])):
        d = rng.uniform(D_MIN, D_MAX)
        r = third_r * rng.uniform(0.85, 1.15)
        blobs.append((color, cx0 + sign * d * ux, cy0 + sign * d * uy, r, make_wobbles(rng, r)))
    return colors, blobs


def build(theme_dir, variant=0, sun_step=None):
    field, opacity, turn = field_for(theme_dir), 1.0, 0.0
    if sun_step is not None:
        variant = "sun"
        field, opacity, turn = sun_look(theme_dir, sun_step)
    _, blobs = plan_blobs(theme_dir, variant, turn)
    body = "".join(
        f'<path d="{blob_path(cx, cy, r, wobbles)}" fill="{color}" fill-opacity="{opacity:.3f}" filter="url(#sp-diffuse)"/>'
        for color, cx, cy, r, wobbles in blobs
    )
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}">
<defs>
<filter id="sp-diffuse" x="-50%" y="-50%" width="200%" height="200%" color-interpolation-filters="sRGB">
<feGaussianBlur stdDeviation="{DIFFUSE_STDDEV}"/>
</filter>
<pattern id="lin-h" width="4" height="4" patternUnits="userSpaceOnUse">
<rect width="4" height="1" fill="#000" opacity="0.10"/>
</pattern>
<pattern id="lin-d" width="8" height="8" patternUnits="userSpaceOnUse" patternTransform="rotate(63)">
<rect width="8" height="1.5" fill="#000" opacity="0.06"/>
</pattern>
</defs>
<rect width="{W}" height="{H}" fill="{field}"/>
{body}
<rect width="{W}" height="{H}" fill="url(#lin-h)"/>
<rect width="{W}" height="{H}" fill="url(#lin-d)"/>
</svg>
'''
    return svg


def iter_theme_dirs(themes_root):
    themes_root = Path(themes_root)
    for fam_dir in sorted(themes_root.iterdir()):
        if not fam_dir.is_dir():
            continue
        for theme_dir in sorted(fam_dir.iterdir()):
            if not theme_dir.is_dir():
                continue
            if not list(theme_dir.glob("palette-*.sh")):
                continue
            yield theme_dir


def _require_resvg():
    if shutil.which("resvg") is None:
        sys.exit("make-splotch-bg: 'resvg' not found on PATH — cannot rasterise wallpapers")


def render(theme_dir, sun_only=False):
    """Write wallpaper-background.svg + wallpaper-<slug>.png into theme_dir.
    Returns the PNG path."""
    theme_dir = Path(theme_dir)
    slug = theme_dir.name
    svg_path = theme_dir / "wallpaper-background.svg"
    png_path = theme_dir / f"wallpaper-{slug}.png"
    if slug.startswith("ghost-"):
        # the ghost themes draw their own room, with no splotches, pit or sun series
        if not sun_only:
            subprocess.run([sys.executable, str(Path(__file__).with_name("ghost-wallpaper.py")), str(theme_dir)],
                           check=True)
        return png_path
    if sun_only:
        render_sun(theme_dir)
        return png_path
    svg_path.write_text(build(theme_dir))
    subprocess.run(
        ["resvg", "--width", str(W), "--height", str(H), str(svg_path), str(png_path)],
        check=True,
    )
    # one layout per workspace slot (home/niri/wallpaper-card.py shows pos<N> for workspace N+1)
    for n in range(1, VARIANTS):
        alt_svg = theme_dir / f"wallpaper-background-pos{n}.svg"
        alt_svg.write_text(build(theme_dir, n))
        subprocess.run(
            ["resvg", "--width", str(W), "--height", str(H), str(alt_svg), str(theme_dir / f"wallpaper-{slug}-pos{n}.png")],
            check=True,
        )
        alt_svg.unlink()
    render_sun(theme_dir)
    pit_bg.render(theme_dir)
    return png_path


def render_sun(theme_dir):
    slug = theme_dir.name
    for step in range(1, SUN_STEPS + 1):
        sun_svg = theme_dir / f"wallpaper-background-sun{step:02d}.svg"
        sun_svg.write_text(build(theme_dir, sun_step=step))
        subprocess.run(
            ["resvg", "--width", str(W), "--height", str(H), str(sun_svg),
             str(theme_dir / f"wallpaper-{slug}-sun{step:02d}.png")],
            check=True,
        )
        sun_svg.unlink()


def generate_all(themes_root, sun_only=False):
    """Render every theme in parallel (the blur is single-threaded in resvg),
    printing each as it lands so a long run doesn't look hung."""
    _require_resvg()
    written = []
    with ProcessPoolExecutor() as pool:
        futures = [pool.submit(render, d, sun_only) for d in iter_theme_dirs(themes_root)]
        for fut in as_completed(futures):
            out = fut.result()
            print(f"🎨 wrote {out}", flush=True)
            written.append(out)
    return written


def main():
    sun_only = "--sun" in sys.argv
    args = [a for a in sys.argv[1:] if a != "--sun"]
    if "--all" in args:
        rest = [a for a in args if a != "--all"]
        themes_root = rest[0] if rest else DEFAULT_THEMES_ROOT
        generate_all(themes_root, sun_only)
        return

    if not args:
        print(__doc__)
        sys.exit(1)
    _require_resvg()
    out = render(args[0], sun_only)
    print(f"🎨 wrote {out}")


if __name__ == "__main__":
    main()
