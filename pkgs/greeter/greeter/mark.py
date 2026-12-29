"""The login and lock screens' picture: the horizn mark in a palette's colours, over
its own sky and land carried out to the screen's edges.

gi-free, so it unit-tests without GTK, and home/horizn-mark/mark.nix runs it to draw
the lock screens' copy: `python -m greeter.mark <mark.svg> <palette.sh> <w> <h> [size mid]`."""
from __future__ import annotations

import sys
from pathlib import Path

from .colors import lightness, set_lightness_keeping_hue
from .palette import Palette, load_theme


def themed_fills(p: Palette) -> dict[str, str]:
    """The mark's own fills -> theme colours: the accent's hue for the sky, the
    field's for the land. Lightness is fixed per part, so the flake and the
    mountain stand out whether the theme is light or dark."""
    def at(colour, light, max_s=0.5):
        return set_lightness_keeping_hue(colour, light, max_s)

    paper = at(max(p.ink, p.ground, key=lightness), 0.96)
    return {
        "#2b6cd4": at(p.sky, 0.36, 0.6),    # sky, top
        "#8cc8f5": at(p.sky, 0.70, 0.7),    # sky, at the horizon
        "#7fd15a": at(p.field, 0.44),       # grass, at the horizon
        "#2a6e2e": at(p.field, 0.20),       # grass, bottom
        "#7d8ea6": at(p.date, 0.48, 0.2),   # mountain, lit
        "#3d4a5f": at(p.date, 0.24, 0.2),   # mountain, shadow
        "#f6f9fc": paper,                   # snow, lit
        "#bccbe0": at(p.date, 0.80, 0.3),   # snow, shadow
        "#ffffff": paper,                   # flake
        "#e8f1ff": at(paper, 0.90, 0.3),    # flake, second lambda set
    }


def theme_svg(svg: str, p: Palette) -> str:
    # one pass over the source: a theme colour may equal a later key
    parts = svg.split("#")
    fills = themed_fills(p)
    out = [parts[0]]
    for part in parts[1:]:
        new = fills.get("#" + part[:6])
        out.append(new + part[6:] if new else "#" + part)
    return "".join(out)


MARK_SIZE = 0.61  # of the screen's height
MARK_MID = 0.43   # its centre, and so the horizon, from the top


def scene_svg(svg: str, p: Palette, w: int, h: int,
              size: float = MARK_SIZE, mid: float = MARK_MID) -> str:
    """Everything is a fraction of h, so a picture scaled to cover a screen no wider
    than w:h keeps the mark whole. A light theme's dark text needs a pale scene."""
    day = lightness(p.ink) < lightness(p.ground)
    air = (0.76, 0.90) if day else (0.15, 0.44)
    land = (0.74, 0.88) if day else (0.31, 0.10)

    def at(colour, light):
        return set_lightness_keeping_hue(colour, light, 0.5)

    def fade(name, colour, stops):
        return (f'<linearGradient id="{name}" x1="0" y1="0" x2="0" y2="1">'
                f'<stop offset="0" stop-color="{at(colour, stops[0])}"/>'
                f'<stop offset="1" stop-color="{at(colour, stops[1])}"/></linearGradient>')

    line, side = round(h * mid), h * size
    mark = theme_svg(svg, p).replace(
        "<svg ", f'<svg x="{(w - side) / 2:g}" y="{line - side / 2:g}" '
                 f'width="{side:g}" height="{side:g}" ', 1)
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}"><defs>'
        + fade("air", p.sky, air) + fade("land", p.field, land)
        + f'<radialGradient id="halo"><stop offset="0.78" stop-color="{p.ground}" stop-opacity="0.55"/>'
          f'<stop offset="1" stop-color="{p.ground}" stop-opacity="0"/></radialGradient></defs>'
          f'<rect width="{w}" height="{line}" fill="url(#air)"/>'
          f'<rect y="{line}" width="{w}" height="{h - line}" fill="url(#land)"/>'
          f'<circle cx="{w / 2:g}" cy="{line}" r="{side * 0.56:g}" fill="url(#halo)"/>'
        + mark + "</svg>")


if __name__ == "__main__":
    src, palette, w, h, *place = sys.argv[1:]
    sys.stdout.write(scene_svg(Path(src).read_text(), load_theme(palette),
                               int(w), int(h), *map(float, place)))
