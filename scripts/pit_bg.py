"""pit_bg — recursive, half-forgotten workspaces for the niri overview backdrop.

A workspace holds eight panes and a smaller copy of itself; every pane is in
turn a fractal of nested panes, built from the waybar/eww kit: FADE and DUSK
fills, leaf corners, MOON edges with an inset mat line, LIGHT hairlines, accents
small and rare. Light falls from the top left: most shapes are slabs standing off
whatever they hang on, PIT ones are wells cut into it. The shapes are written
to wallpaper-pit.json for pit-fall to zoom through and dissolve; the PNG is a
still of the same thing (the swaybg fallback). Seeded, so a theme always
renders the same pattern. Imported by make-splotch-bg.py; also runnable alone:

  pit_bg.py <theme-dir>
"""
import json
import random
import re
import shutil
import subprocess
import sys
from pathlib import Path

W, H = 1920, 1080
LEVELS = 6  # distinct workspaces; the endless zoom cycles through them
# The spine pane has the screen's aspect, so it can hold the whole picture again.
# Its fixed point sits far left, in the strip the overview cards leave uncovered.
SPINE = (0.035, 0.30, 0.46)  # x, y, scale
PANES = [(.035, .035, .28, .235), (.335, .035, .16, .235), (.515, .035, .205, .50), (.515, .565, .205, .40),
         (.74, .035, .225, .30), (.74, .365, .225, .60), (.035, .79, .20, .175), (.255, .79, .24, .175)]
# accents are notes, not surfaces: SUN is waybar's active chip, the rest its icons
NOTES = ("SUN", "SUN", "AURORA", "HAZE", "METEOR", "MOON")


def _palette(theme_dir):
    out = {}
    for f in Path(theme_dir).glob("palette-*.sh"):
        for m in re.finditer(r'export (\w+)="(#[0-9a-fA-F]{6})"', f.read_text()):
            out[m.group(1)] = m.group(2)
        for m in re.finditer(r'export (UMBRA_(?:RGB|A_\w+))="([0-9.,]+)"', f.read_text()):
            out[m.group(1)] = m.group(2)
    return out


class _Art:
    """Emits shapes [x, y, w, h, r_leaf, r_tip, fill, stroke, stroke_op, width, mat, lift]:
    r_leaf rounds top-left and bottom-right, r_tip the other two; mat is the inset
    of a second line in the stroke colour (0 for none); lift is how far it stands off
    (or, if negative, sinks into) the surface behind it; outlines have none."""

    def __init__(self, pal):
        self.ground = pal.get("NIGHT", "#080808")  # palette-lint: ok (fallback when the palette lacks the var)
        self.ink = pal.get("LIGHT", "#e8e8e8")  # palette-lint: ok
        self.wing = pal.get("FADE", self.ground)
        self.stage = pal.get("DUSK", self.ground)
        self.pit = pal.get("PIT", self.ground)
        self.edge = pal.get("MOON", self.ink)
        self.notes = [pal[k] for k in NOTES if k in pal] or [self.ink]
        rgb = [int(v) for v in pal.get("UMBRA_RGB", "0,0,0").split(",")]
        dark = float(pal.get("UMBRA_A_DROP", 0.5))
        if _luma(self.ground) > 128:
            # light themes tint UMBRA_RGB, and a shadow this long glows unless it's darkened
            rgb = [round(v * 0.55 + int(self.ink[i:i + 2], 16) * 0.45) for v, i in zip(rgb, (1, 3, 5))]
            dark *= 0.6
        self.shadow = [*rgb, dark]
        # LIGHT is the text colour, so on a light theme the paper is the light
        self.light = max((self.ink, self.ground), key=_luma)

    @staticmethod
    def lift(w, h):
        return round(max(1.5, min(14, min(w, h) * 0.09)), 2)

    def leaf(self, w, h, big):
        """13/3 for chips, 24/6 for panels, scaled down with the smallest squares."""
        a, b = (24, 6) if big else (13, 3)
        k = min(1.0, min(w, h) * 0.3 / a)
        return a * k, max(1.0, b * k)

    def panel(self, out, x, y, w, h, under):
        fill = self.stage if under == self.wing else self.wing
        mat = 5 if min(w, h) > 60 else 3 if min(w, h) > 30 else 0
        out.append([x, y, w, h, *self.leaf(w, h, True), fill, self.edge, 0.8, 1.1, mat, self.lift(w, h)])
        return fill

    def chip(self, out, x, y, w, h, under):
        fill = self.pit if under == self.stage else self.stage
        out.append([x, y, w, h, *self.leaf(w, h, False), fill, self.ink, 0.15, 1, 0,
                    self.lift(w, h) * (-1 if fill == self.pit else 0.6)])
        return fill

    def note(self, out, x, y, w, h, rng):
        out.append([x, y, w, h, *self.leaf(w, h, False), rng.choice(self.notes), self.ink, 0.15, 1, 0, self.lift(w, h)])

    def pane(self, out, x, y, w, h, under, rng, depth=0):
        if w < 8 or h < 8:
            return
        small = max(w, h) < 75
        if depth and small and rng.random() < 0.13:
            self.note(out, x, y, w, h, rng)
            return
        style = rng.random()
        if depth and style < 0.10:
            # only the edge is remembered
            out.append([x, y, w, h, *self.leaf(w, h, False), None, self.ink, 0.22, 1, 0, 0])
            fill = under
        elif depth and style < 0.20:
            # double exposure: the same chip, hung slightly wrong
            o = min(6, min(w, h) * 0.08)
            out.append([x - o, y + o, w, h, *self.leaf(w, h, False), None, self.edge, 0.35, 1, 0, 0])
            fill = self.chip(out, x, y, w, h, under)
        elif not depth or style < 0.52:
            fill = self.panel(out, x, y, w, h, under)
        else:
            fill = self.chip(out, x, y, w, h, under)
        if depth > 5 or min(w, h) < 26:
            return
        m = min(w, h) * rng.uniform(0.05, 0.08) + (8 if min(w, h) > 60 else 2)
        ix, iy, iw, ih = x + m, y + m, w - 2 * m, h - 2 * m
        kind = rng.random()
        if kind < 0.14:
            # a frame in a frame in a frame
            f, k = fill, 0
            while min(iw, ih) > 14 and k < 4:
                f = self.panel(out, ix, iy, iw, ih, f) if k % 2 else self.chip(out, ix, iy, iw, ih, f)
                g = min(iw, ih) * 0.14
                ix, iy, iw, ih, k = ix + g, iy + g, iw - 2 * g, ih - 2 * g, k + 1
            if rng.random() < 0.35 and min(iw, ih) < 60:
                self.note(out, ix, iy, iw, ih, rng)
        elif kind < 0.28 and depth:
            return  # a blank: nothing left inside
        elif kind < 0.50:
            self.shards(out, ix, iy, iw, ih, fill, rng, 0)
        else:
            self.columns(out, ix, iy, iw, ih, fill, rng, depth + 1)

    def columns(self, out, x, y, w, h, under, rng, depth):
        """A niri strip in any box: columns, some of them stacked."""
        n = rng.choice((1, 2, 2, 3)) if w > h * 0.8 else 1
        widths = [rng.choice((1, 1.5, 2)) for _ in range(n)]
        g = min(w, h) * 0.04 + 2
        for cw in widths:
            bw = w * cw / sum(widths)
            rows = rng.choice((1, 2, 2, 3)) if h > bw * 0.6 else 1
            for i in range(rows):
                if rng.random() < 0.9:
                    self.pane(out, x + g / 2, y + i * h / rows + g / 2, bw - g, h / rows - g, under, rng, depth)
            x += bw

    def shards(self, out, x, y, w, h, under, rng, depth):
        """Sierpinski decay: quarter the pane, lose a quarter, repeat."""
        lost = rng.randrange(4)
        for i in range(4):
            if i == lost:
                continue
            qx, qy, qw, qh = x + (i % 2) * w / 2, y + (i // 2) * h / 2, w / 2, h / 2
            if depth < 3 and min(qw, qh) > 13 and rng.random() < 0.72:
                self.shards(out, qx, qy, qw, qh, under, rng, depth + 1)
                continue
            g = min(qw, qh) * 0.08
            box = (qx + g, qy + g, qw - 2 * g, qh - 2 * g)
            if max(qw, qh) < 60 and rng.random() < 0.09:
                self.note(out, *box, rng)
            elif rng.random() < 0.2:
                out.append([*box, *self.leaf(qw, qh, False), None, self.ink, 0.2, 1, 0, 0])
            else:
                fill = self.pit if under == self.stage else self.stage
                if rng.random() < 0.25:
                    fill = self.wing if under != self.wing else self.pit
                out.append([*box, *self.leaf(qw, qh, False), fill, self.ink, 0.15, 1, 0,
                            self.lift(qw, qh) * (-1 if fill == self.pit else 0.8)])

    def level(self, n):
        rng = random.Random(n * 7919 + 13)
        bg = (self.ground, self.pit)[n % 2]
        hang = random.Random(n * 31 + 7)  # separate stream, so heights don't disturb the pattern
        panes = []
        for _, _, pw, ph in PANES:
            shapes = []
            # a third of the top panes hang as DUSK, the rest as FADE
            self.pane(shapes, 0, 0, pw * W, ph * H, self.wing if rng.random() < 0.4 else bg, rng)
            # the top panes hang at different distances from the wall
            shapes[0][-1] = hang.choice((10, 16, 24, 32))
            panes.append([[round(v, 2) if isinstance(v, float) else v for v in s] for s in shapes])
        return {"hue": self.edge, "bg": bg, "panes": panes}


def _luma(hexcol):
    r, g, b = (int(hexcol[i:i + 2], 16) for i in (1, 3, 5))
    return 0.299 * r + 0.587 * g + 0.114 * b


def _leaf_path(x, y, w, h, a, b):
    return (f"M{x + a:.2f} {y:.2f}H{x + w - b:.2f}A{b} {b} 0 0 1 {x + w:.2f} {y + b:.2f}V{y + h - a:.2f}"
            f"A{a} {a} 0 0 1 {x + w - a:.2f} {y + h:.2f}H{x + b:.2f}A{b} {b} 0 0 1 {x:.2f} {y + h - b:.2f}"
            f"V{y + a:.2f}A{a} {a} 0 0 1 {x + a:.2f} {y:.2f}Z")


def build(levels, art):
    """SVG still: the levels nested into the spine, some panes half gone."""
    *rgb, alpha = art.shadow
    cast = "#" + "".join(f"{v:02x}" for v in rgb)

    def paths(shapes):
        for x, y, w, h, a, b, fill, stroke, sop, sw, mat, lift in shapes:
            if lift > 0:
                for i in range(6, 0, -1):
                    g = lift * (i / 6 * 1.1 - 0.3)
                    yield (f'<path d="{_leaf_path(x - g + lift * 0.45, y - g + lift * 0.85, w + 2 * g, h + 2 * g, max(1, a + g), max(1, b + g))}" '
                           f'fill="{cast}" opacity="{alpha * 0.26:.3f}"/>')
                t = lift * 0.28
                side = _leaf_path(x + t * 0.5, y + t, w, h, a, b)
                yield f'<path d="{side}" fill="{fill}"/><path d="{side}" fill="{cast}" opacity="0.45"/>'
            yield (f'<path d="{_leaf_path(x, y, w, h, a, b)}" fill="{fill or "none"}" '
                   f'stroke="{stroke}" stroke-opacity="{sop}" stroke-width="{sw}"/>')
            if fill and lift:
                face = _leaf_path(x, y, w, h, a, b)
                yield f'<path d="{face}" fill="url(#{"lit" if lift > 0 else "well"})"/>'
                yield f'<path d="{face}" fill="none" stroke="url(#{"rim" if lift > 0 else "lip"})" stroke-width="1.2"/>'
            if mat:
                yield (f'<path d="{_leaf_path(x + mat, y + mat, w - 2 * mat, h - 2 * mat, max(1, a - mat), max(1, b - mat))}" '
                       f'fill="none" stroke="{stroke}" stroke-opacity="0.35"/>')

    def ramp(name, *stops):
        s = "".join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{p}"/>' for o, c, p in stops)
        return f'<linearGradient id="{name}" x1="0" y1="0" x2="1" y2="1">{s}</linearGradient>'

    lt = art.light
    defs = (ramp("lit", (0, lt, 0.11), (0.45, lt, 0), (0.55, cast, 0), (1, cast, 0.34))
            + ramp("rim", (0, lt, 0.5), (0.5, lt, 0.05), (1, cast, 0.5))
            + ramp("well", (0, cast, 0.6), (0.6, cast, 0.1), (1, lt, 0.03))
            + ramp("lip", (0, cast, 0.6), (0.5, lt, 0), (1, lt, 0.3)))
    sx, sy, sc = SPINE
    rng = random.Random(5)
    body = ""
    for lv in reversed(levels):
        panes = "".join(f'<g transform="translate({px * W} {py * H})" opacity="{rng.uniform(0.35, 1):.2f}">{"".join(paths(p))}</g>'
                        for (px, py, _, _), p in zip(PANES, lv["panes"]))
        inner = f'<g transform="translate({sx * W} {sy * H}) scale({sc})">{body}</g>' if body else ""
        body = (f'<path d="{_leaf_path(0, 0, W, H, 48, 12)}" fill="{lv["bg"]}" stroke="{lv["hue"]}" '
                f'stroke-opacity="0.5" stroke-width="2"/>'
                f'<path d="{_leaf_path(0, 0, W, H, 48, 12)}" fill="url(#well)"/>{panes}{inner}')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}">'
            f'<defs>{defs}</defs><rect width="{W}" height="{H}" fill="{art.ground}"/>{body}</svg>')


def render(theme_dir):
    theme_dir = Path(theme_dir)
    if shutil.which("resvg") is None:
        sys.exit("pit_bg: 'resvg' not found on PATH")
    svg = theme_dir / "wallpaper-pit.svg"
    png = theme_dir / "wallpaper-pit.png"
    art = _Art(_palette(theme_dir))
    levels = [art.level(n) for n in range(LEVELS)]
    svg.write_text(build(levels, art))
    (theme_dir / "wallpaper-pit.json").write_text(json.dumps(
        {"W": W, "H": H, "ground": art.ground, "shadow": art.shadow, "light": art.light,
         "spine": SPINE, "panes": PANES, "levels": levels}))
    subprocess.run(["resvg", "--width", str(W), "--height", str(H), str(svg), str(png)], check=True)
    svg.unlink()
    return png


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    print(f"wrote {render(sys.argv[1])}")
