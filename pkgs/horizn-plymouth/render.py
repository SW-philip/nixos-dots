#!/usr/bin/env python3
"""Layers of the horizn Plymouth theme, cut from the horizn mark and drawn at final size.

Each layer is an SVG in the mark's 128-unit space, padded by PAD so the tick ring
fits, and rasterised by resvg at its final pixel size: the script never scales
or rotates an image, which is what made the old dsa-rose splash crawl. The mark
stays the one source; mountain, flake and gradients are lifted out of it.

usage: render.py <horizn-mark-light.svg> <out-dir> <horizn.script template>
"""
import math
import os
import pathlib
import re
import subprocess
import sys

D = 540                     # side of every disc-sized layer, px: half a 1080p screen
PAD = 8                     # mark units round the 128 viewBox, for the tick ring
SPAN = 128 + 2 * PAD
SCALE = D / SPAN            # px per mark unit
TICKS = 60
PERIOD = 360 / TICKS * 5    # a major every 5th tick, so the ring repeats every 30°
SPIN_FRAMES = 60            # tick ring renders across one PERIOD, 0.5° apart
RING_R, RING_W = 59, 3
TICK_IN, TICK_MINOR, TICK_MAJOR = 62, 64.5, 67
DISC = (64, 64, 57.5)
BLUE, GREEN, HORIZON = "#2b6cd4", "#2a6e2e", "#dfe8d0"
SUN, SUN_GLOW, MOON = "#ffc44d", "#ffb02e", "#f6f9fc"
TILE, TILE_SHADOW = "#2c3646", "#000000"
SUN_R, GLOW_R, MOON_R = 9, 16, 6.4    # 2 * MOON_R * SCALE is a whole 48 px
SUN_X, SUN_FROM, SUN_TO = 48, 64 + GLOW_R + 1, 19  # sun's path, mark units: glow wholly below the horizon to behind the peak
MOON_X, MOON_Y = 80, 16
FIELD_W, FIELD_H, DOT = 360, 48, 10      # password tile and its bullets, px
SUNSET = float(os.environ.get("SUNSET", 3.5))    # length of the poweroff animation, s
HOLD = float(os.environ.get("HOLD", 0))    # wait before it starts, s

CLIP = f'<clipPath id="disc"><circle cx="64" cy="64" r="{DISC[2]:g}"/></clipPath>'


def lift(svg):
    """The parts of the light mark the layers reuse."""
    def grab(pattern):
        found = re.search(pattern, svg, re.DOTALL)
        if not found:
            raise SystemExit(f"horizn mark has no {pattern!r}")
        return found.group(0)
    return {
        "sky": grab(r'<linearGradient id="sky".*?</linearGradient>'),
        "grass": grab(r'<linearGradient id="grass".*?</linearGradient>'),
        "mountain": grab(r'<g id="mountain".*?</g>'),
        "flake": grab(r'<g id="flake".*?</g>'),
    }


def doc(body, defs="", size=D, view=(-PAD, -PAD, SPAN, SPAN)):
    vb = " ".join(f"{v:g}" for v in view)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size:g}" height="{size:g}" viewBox="{vb}">'
            f"<defs>{CLIP}{defs}</defs>{body}</svg>")


def px(units):
    """Side in px of a square layer `units` mark units across."""
    return math.ceil(units * SCALE)


def sky(m):
    return doc('<rect width="128" height="64" fill="url(#sky)" clip-path="url(#disc)"/>', m["sky"])


def land(m):
    # grass and mountain cover the sun while it is below the horizon
    return doc('<rect y="64" width="128" height="64" fill="url(#grass)" clip-path="url(#disc)"/>'
               + m["mountain"]
               + f'<rect y="63.4" width="128" height="1.2" fill="{HORIZON}" clip-path="url(#disc)"/>', m["grass"])


def mask():
    # black outside the disc: keeps the sun's glow off the ring and the corners, so the
    # script stacks, bottom to top: sky, sun/moon, land, mask, ring/ticks, flake, field/dots
    r = DISC[2]
    hole = f"M{64 - r:g} 64A{r:g} {r:g} 0 1 0 {64 + r:g} 64A{r:g} {r:g} 0 1 0 {64 - r:g} 64Z"
    return doc(f'<path fill="{TILE_SHADOW}" fill-rule="evenodd" d="M{-PAD} {-PAD}h{SPAN}v{SPAN}h{-SPAN}Z{hole}"/>')


def ring():
    defs = (f'<clipPath id="top"><rect x="{-PAD}" y="{-PAD}" width="{SPAN}" height="{64 + PAD}"/></clipPath>'
            f'<clipPath id="bot"><rect x="{-PAD}" y="64" width="{SPAN}" height="{64 + PAD}"/></clipPath>')
    def arc(colour, clip):
        return (f'<circle cx="64" cy="64" r="{RING_R}" fill="none" stroke="{colour}" '
                f'stroke-width="{RING_W}" clip-path="url(#{clip})"/>')
    return doc(arc(BLUE, "top") + arc(GREEN, "bot"), defs)


def tick_lines(turn):
    """The tick ring turned clockwise by `turn` degrees, as (x1, y1, x2, y2, colour, width)."""
    out = []
    for k in range(TICKS):
        a = math.radians(k * 360 / TICKS + turn)
        c, s = math.cos(a), math.sin(a)
        major = k % 5 == 0
        outer = TICK_MAJOR if major else TICK_MINOR
        mid_y = 64 + s * (TICK_IN + outer) / 2
        out.append((64 + c * TICK_IN, 64 + s * TICK_IN, 64 + c * outer, 64 + s * outer,
                    BLUE if round(mid_y, 9) < 64 else GREEN, 1.8 if major else 1.1))
    return out


def ticks(i):
    lines = "".join(f'<line x1="{x1:.3f}" y1="{y1:.3f}" x2="{x2:.3f}" y2="{y2:.3f}" stroke="{c}" '
                    f'stroke-width="{w}" stroke-linecap="round"/>'
                    for x1, y1, x2, y2, c, w in tick_lines(i * PERIOD / SPIN_FRAMES))
    return doc(lines)


def sun():
    g = GLOW_R
    defs = (f'<radialGradient id="glow"><stop offset="0.5" stop-color="{SUN_GLOW}" stop-opacity="0.5"/>'
            f'<stop offset="1" stop-color="{SUN_GLOW}" stop-opacity="0"/></radialGradient>')
    return doc(f'<circle r="{g}" fill="url(#glow)"/><circle r="{SUN_R}" fill="{SUN}"/>',
               defs, px(2 * g), (-g, -g, 2 * g, 2 * g))


def moon():
    r = MOON_R
    defs = (f'<mask id="phase"><circle r="{r}" fill="#fff"/>'
            f'<circle cx="{r * 0.55:g}" cy="{-r * 0.25:g}" r="{r}" fill="#000"/></mask>')
    return doc(f'<circle r="{r}" fill="{MOON}" mask="url(#phase)"/>', defs, px(2 * r), (-r, -r, 2 * r, 2 * r))


def flake(m):
    return doc(m["flake"])


def field():
    # a raised tile, like Horizon's buttons: drop shadow, edge, a sheen on top
    w, h, r = FIELD_W, FIELD_H, 12
    body = (f'<rect x="2" y="5" width="{w - 4}" height="{h - 7}" rx="{r}" fill="{TILE_SHADOW}" opacity="0.45"/>'
            f'<rect x="2" y="1" width="{w - 4}" height="{h - 7}" rx="{r}" fill="{TILE}" '
            f'stroke="{HORIZON}" stroke-opacity="0.32"/>'
            f'<rect x="{r}" y="2" width="{w - 2 * r}" height="1" fill="{MOON}" opacity="0.18"/>')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">'
            f"{body}</svg>")


def dot():
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{DOT}" height="{DOT}" viewBox="0 0 2 2">'
            f'<circle cx="1" cy="1" r="1" fill="{MOON}"/></svg>')


def layers(mark):
    m = lift(mark)
    out = {"sky": sky(m), "land": land(m), "mask": mask(), "ring": ring(), "flake": flake(m),
           "sun": sun(), "moon": moon(), "field": field(), "dot": dot()}
    out.update({f"ticks-{i}": ticks(i) for i in range(SPIN_FRAMES)})
    return out


def fill(template):
    values = {
        "D": D, "PAD": PAD, "SCALE": f"{SCALE:.6f}", "PERIOD": f"{PERIOD:g}", "SPIN_FRAMES": SPIN_FRAMES,
        "SUN_X": SUN_X, "SUN_FROM": SUN_FROM, "SUN_TO": SUN_TO, "SUN_HALF": f"{px(2 * GLOW_R) / 2:g}",
        "MOON_X": MOON_X, "MOON_Y": MOON_Y, "MOON_HALF": f"{px(2 * MOON_R) / 2:g}",
        "FIELD_W": FIELD_W, "FIELD_H": FIELD_H, "DOT": DOT, "SUNSET": f"{SUNSET:g}", "HOLD": f"{HOLD:g}",
    }
    for key, value in values.items():
        template = template.replace(f"@{key}@", str(value))
    return template


def main(mark_path, out_dir, template_path):
    out = pathlib.Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    for name, svg in layers(pathlib.Path(mark_path).read_text()).items():
        src = out / f"{name}.svg"
        src.write_text(svg)
        subprocess.run(["resvg", str(src), str(out / f"{name}.png")], check=True)
        src.unlink()
    (out / "horizn.script").write_text(fill(pathlib.Path(template_path).read_text()))


if __name__ == "__main__":
    main(*sys.argv[1:])
