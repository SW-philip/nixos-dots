#!/usr/bin/env python3
"""ghost-wallpaper — the ghost themes' wallpaper: one dusk room in flat vector.

Hard edges only (no blur, gradients or grain): the sky is stepped bands, light is flat
low-alpha polygons. The room is drawn once in world units and framed twice:
  wallpaper-<slug>.png              3:2 desk corner (surface; lock screen and greeter)
  wallpaper-<slug>-{left,right}.png one 3840x1080 panorama split across desktop's pair,
                                    window on the left output, desk on the right
Colors come from the theme's palette-<slug>.sh. Seeded, so a theme always renders the same.

  ghost-wallpaper.py [<theme-dir>...]   default: every themes/*/ghost-*
"""
import math
import random
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
P = {}


def load_palette(theme_dir):
    sh = next(theme_dir.glob("palette-*.sh"))
    P.clear()
    for line in sh.read_text().splitlines():
        if line.startswith("export ") and "=" in line:
            k, _, v = line[7:].partition("=")
            P[k] = v.strip().strip('"')


def mix(a, b, t):
    a, b = P.get(a, a), P.get(b, b)
    ca = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    cb = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    return "#" + "".join(f"{round(x + (y - x) * t):02x}" for x, y in zip(ca, cb))


WORLD_W, WORLD_H = 4000, 2100
CEIL, FLOOR = 300, 1560          # ceiling line, floor line
WIN = (260, 600, 1700, 1300)     # window x0, y0, x1, y1 (left monitor on desktop)
DESK_Y = 1220                    # desk top surface


def c(k):
    return P.get(k, k)


def scene():
    o = []
    add = o.append
    rnd = random.Random(7)

    # room
    add(f'<rect x="0" y="0" width="{WORLD_W}" height="{WORLD_H}" fill="{mix("PIT", "DUSK", .45)}"/>')
    add(f'<rect x="0" y="0" width="{WORLD_W}" height="{CEIL}" fill="{c("NIGHT")}"/>')
    add(f'<line x1="0" y1="{CEIL}" x2="{WORLD_W}" y2="{CEIL}" stroke="{c("FADE")}" stroke-width="2"/>')
    # wall panel seams
    for x in range(1900, WORLD_W, 420):
        add(f'<line x1="{x}" y1="{CEIL}" x2="{x}" y2="{FLOOR}" stroke="{mix("PIT", "DUSK", .6)}" stroke-width="2"/>')
    add(f'<rect x="0" y="{FLOOR}" width="{WORLD_W}" height="{WORLD_H - FLOOR}" fill="{c("NIGHT")}"/>')
    add(f'<rect x="0" y="{FLOOR - 36}" width="{WORLD_W}" height="36" fill="{c("DUSK")}"/>')
    add(f'<line x1="0" y1="{FLOOR}" x2="{WORLD_W}" y2="{FLOOR}" stroke="{c("HORIZON")}" stroke-width="2"/>')
    # floorboards in perspective-free hairlines
    for i, y in enumerate((FLOOR + 90, FLOOR + 210, FLOOR + 380)):
        add(f'<line x1="0" y1="{y}" x2="{WORLD_W}" y2="{y}" stroke="{mix("NIGHT", "DUSK", .7)}" stroke-width="2"/>')

    # ---- window: sky in hard-edged bands
    x0, y0, x1, y1 = WIN
    add(f'<clipPath id="win"><rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}"/></clipPath>')
    add('<g clip-path="url(#win)">')
    bands = 9
    horizon = y1 - 170
    for i in range(bands):
        t = i / (bands - 1)
        top = y0 + (horizon - y0) * i / bands
        col = mix(mix("NIGHT", "FADE", t), "SUN", t * t * .38)
        add(f'<rect x="{x0}" y="{top:.1f}" width="{x1 - x0}" height="{(horizon - y0) / bands + 1:.1f}" fill="{col}"/>')
    add(f'<rect x="{x0}" y="{horizon}" width="{x1 - x0}" height="{y1 - horizon}" fill="{mix("SUN", "FADE", .55)}"/>')
    # moon: disc + concentric hairline rings
    mx, my = 1460, 760
    for r, a in ((260, .10), (200, .16), (150, .24)):
        add(f'<circle cx="{mx}" cy="{my}" r="{r}" fill="none" stroke="{c("SUN")}" stroke-opacity="{a}" stroke-width="2"/>')
    add(f'<circle cx="{mx}" cy="{my}" r="92" fill="{mix("SUN", "LIGHT", .25)}"/>')
    add(f'<path d="M {mx - 92} {my} A 92 92 0 0 0 {mx + 92} {my} Z" fill="{c("SUN")}"/>')
    # a few stars
    for _ in range(26):
        sx, sy = rnd.uniform(x0, x1), rnd.uniform(y0 + 20, horizon - 320)
        if (sx - mx) ** 2 + (sy - my) ** 2 < 300 ** 2:
            continue
        add(f'<rect x="{sx:.0f}" y="{sy:.0f}" width="3" height="3" fill="{c("DAWN")}" fill-opacity="{rnd.uniform(.25, .6):.2f}"/>')
    # skyline, three depths
    for depth, (col, hmin, hmax, wmin, wmax, lit) in enumerate((
        (mix("SUN", "FADE", .78), 60, 190, 50, 120, 0),
        (mix("FADE", "DUSK", .45), 90, 300, 70, 160, .05),
        (c("DUSK"), 120, 420, 90, 210, .09),
    )):
        x = x0 - 40
        base = y1
        while x < x1 + 40:
            w, h = rnd.uniform(wmin, wmax), rnd.uniform(hmin, hmax)
            top = horizon + 40 * depth - h + 60
            add(f'<rect x="{x:.0f}" y="{top:.0f}" width="{w:.0f}" height="{base - top:.0f}" fill="{col}"/>')
            if depth == 2 and rnd.random() < .3 and abs(x + w / 2 - mx) > 200:
                add(f'<line x1="{x + w / 2:.0f}" y1="{top:.0f}" x2="{x + w / 2:.0f}" y2="{top - 70:.0f}" stroke="{col}" stroke-width="4"/>')
            if lit:
                for wy in range(int(top) + 24, int(base) - 10, 34):
                    for wx in range(int(x) + 16, int(x + w) - 16, 26):
                        if rnd.random() < lit:
                            add(f'<rect x="{wx}" y="{wy}" width="9" height="13" fill="{c("DAWN")}" fill-opacity=".35"/>')
            x += w + rnd.uniform(-8, 18)
    add('</g>')
    # frame + mullions
    fr = c("NIGHT")
    add(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" fill="none" stroke="{fr}" stroke-width="28"/>')
    for k in (1, 2):
        mxl = x0 + (x1 - x0) * k / 3
        add(f'<line x1="{mxl:.0f}" y1="{y0}" x2="{mxl:.0f}" y2="{y1}" stroke="{fr}" stroke-width="16"/>')
    add(f'<line x1="{x0}" y1="{y0 + 190}" x2="{x1}" y2="{y0 + 190}" stroke="{fr}" stroke-width="12"/>')
    add(f'<rect x="{x0 - 50}" y="{y1 + 14}" width="{x1 - x0 + 100}" height="26" fill="{c("FADE")}"/>')
    add(f'<line x1="{x0 - 50}" y1="{y1 + 14}" x2="{x1 + 50}" y2="{y1 + 14}" stroke="{c("HORIZON")}" stroke-width="2"/>')
    # moonlight on the floor: flat parallelogram, no blur
    add(f'<path d="M {x0 + 120} {FLOOR} L {x1 - 260} {FLOOR} L {x1 + 140} {WORLD_H} L {x0 + 380} {WORLD_H} Z" '
        f'fill="{c("SUN")}" fill-opacity=".06"/>')
    for k in (1, 2):
        fx = x0 + 120 + (x1 - 260 - x0 - 120) * k / 3
        add(f'<line x1="{fx:.0f}" y1="{FLOOR}" x2="{fx + 330:.0f}" y2="{WORLD_H}" stroke="{c("PIT")}" stroke-width="14"/>')

    # ---- sill plant (left of window)
    px = 180
    add(f'<path d="M {px - 50} {FLOOR - 36} L {px + 50} {FLOOR - 36} L {px + 40} {FLOOR - 200} L {px - 40} {FLOOR - 200} Z" fill="{c("FADE")}"/>')
    for ang, ln in ((-40, 420), (-14, 560), (8, 500), (30, 380), (-26, 300)):
        a = math.radians(ang)
        ex, ey = px + math.sin(a) * ln, FLOOR - 200 - math.cos(a) * ln
        add(f'<line x1="{px}" y1="{FLOOR - 200}" x2="{ex:.0f}" y2="{ey:.0f}" stroke="{c("HORIZON")}" stroke-width="5" stroke-linecap="round"/>')
        add(f'<ellipse cx="{ex:.0f}" cy="{ey:.0f}" rx="22" ry="62" transform="rotate({ang} {ex:.0f} {ey:.0f})" fill="{mix("HORIZON", "SUN", .2)}"/>')

    # ---- shelf above desk
    sy = 470
    add(f'<rect x="2350" y="{sy}" width="1300" height="16" fill="{c("FADE")}"/>')
    add(f'<line x1="2350" y1="{sy}" x2="3650" y2="{sy}" stroke="{c("HORIZON")}" stroke-width="2"/>')
    for bx in (2420, 3560):
        add(f'<path d="M {bx} {sy + 16} L {bx} {sy + 70} L {bx + 40} {sy + 16}" fill="none" stroke="{c("FADE")}" stroke-width="6"/>')
    # books
    bx = 2440
    for w, h, col in ((34, 190, "FADE"), (26, 170, "HORIZON"), (40, 210, "DUSK"), (30, 160, "FADE"), (22, 180, mix("HORIZON", "SUN", .5))):
        add(f'<rect x="{bx}" y="{sy - h}" width="{w}" height="{h}" fill="{c(col)}" stroke="{c("NIGHT")}" stroke-width="2"/>')
        bx += w + 2
    add(f'<rect x="{bx + 8}" y="{sy - 190}" width="28" height="190" fill="{c("FADE")}" transform="rotate(18 {bx + 36} {sy})"/>')
    # framed print: horizon lines
    add(f'<rect x="2840" y="{sy - 250}" width="230" height="250" fill="{c("NIGHT")}" stroke="{c("HORIZON")}" stroke-width="4"/>')
    add(f'<rect x="2872" y="{sy - 218}" width="166" height="186" fill="{c("DUSK")}"/>')
    add(f'<circle cx="2955" cy="{sy - 140}" r="34" fill="none" stroke="{c("SUN")}" stroke-width="3"/>')
    for i in range(5):
        add(f'<line x1="2884" y1="{sy - 90 + i * 12}" x2="3026" y2="{sy - 90 + i * 12}" stroke="{c("HORIZON")}" stroke-width="2"/>')
    # sphere + cone objects
    add(f'<circle cx="3190" cy="{sy - 60}" r="60" fill="{c("FADE")}"/>')
    add(f'<path d="M 3130 {sy - 60} A 60 60 0 0 0 3250 {sy - 60} Z" fill="{c("DUSK")}"/>')
    # the ghost: little sheet figurine
    gx = 3420
    add(f'<path d="M {gx - 55} {sy} L {gx - 55} {sy - 110} A 55 55 0 0 1 {gx + 55} {sy - 110} L {gx + 55} {sy} '
        f'L {gx + 33} {sy - 20} L {gx + 11} {sy} L {gx - 11} {sy - 20} L {gx - 33} {sy} Z" fill="{c("DAWN")}"/>')
    add(f'<rect x="{gx - 26}" y="{sy - 128}" width="12" height="22" rx="6" fill="{c("PIT")}"/>')
    add(f'<rect x="{gx + 14}" y="{sy - 128}" width="12" height="22" rx="6" fill="{c("PIT")}"/>')

    # ---- pendant lamp (seen mostly on the surface framing)
    lx = 3530
    add(f'<line x1="{lx}" y1="0" x2="{lx}" y2="780" stroke="{c("HORIZON")}" stroke-width="3"/>')
    add(f'<path d="M {lx - 110} 900 L {lx - 40} 780 L {lx + 40} 780 L {lx + 110} 900 Z" fill="{c("FADE")}"/>')
    add(f'<path d="M {lx - 110} 900 L {lx + 110} 900 L {lx + 320} {DESK_Y} L {lx - 320} {DESK_Y} Z" fill="{c("LIGHT")}" fill-opacity=".035"/>')
    add(f'<rect x="{lx - 50}" y="896" width="100" height="10" fill="{c("SUN")}"/>')

    # ---- desk
    dx0, dx1 = 2150, 3850
    add(f'<rect x="{dx0}" y="{DESK_Y}" width="{dx1 - dx0}" height="34" fill="{c("FADE")}"/>')
    add(f'<line x1="{dx0}" y1="{DESK_Y}" x2="{dx1}" y2="{DESK_Y}" stroke="{c("HAZE")}" stroke-width="2"/>')
    for lgx in (dx0 + 60, dx1 - 80):
        add(f'<rect x="{lgx}" y="{DESK_Y + 34}" width="18" height="{FLOOR - DESK_Y - 34}" fill="{c("DUSK")}"/>')
    add(f'<rect x="{dx1 - 470}" y="{DESK_Y + 34}" width="340" height="250" fill="{c("DUSK")}" stroke="{c("NIGHT")}" stroke-width="3"/>')
    for k in range(2):
        yy = DESK_Y + 34 + 125 * k
        add(f'<line x1="{dx1 - 470}" y1="{yy}" x2="{dx1 - 130}" y2="{yy}" stroke="{c("NIGHT")}" stroke-width="3"/>')
        add(f'<rect x="{dx1 - 330}" y="{yy + 56}" width="60" height="6" rx="3" fill="{c("HORIZON")}"/>')

    # monitor
    mx0, mw, mh = 2560, 820, 480
    mtop = DESK_Y - 120 - mh
    add(f'<rect x="{mx0 + mw / 2 - 14}" y="{mtop + mh}" width="28" height="104" fill="{c("FADE")}"/>')
    add(f'<rect x="{mx0 + mw / 2 - 120}" y="{DESK_Y - 16}" width="240" height="16" fill="{c("FADE")}"/>')
    add(f'<rect x="{mx0}" y="{mtop}" width="{mw}" height="{mh}" rx="6" fill="{c("NIGHT")}" stroke="{c("HORIZON")}" stroke-width="8"/>')
    # screen: a tiled session in hairlines
    sx0, sy0 = mx0 + 26, mtop + 26
    add(f'<rect x="{sx0}" y="{sy0}" width="{mw - 52}" height="16" fill="{c("DUSK")}"/>')
    add(f'<rect x="{sx0}" y="{sy0}" width="10" height="16" fill="{c("SUN")}"/>')
    paneW = (mw - 52 - 14) / 2
    for k in range(2):
        px0 = sx0 + k * (paneW + 14)
        add(f'<rect x="{px0:.0f}" y="{sy0 + 30}" width="{paneW:.0f}" height="{mh - 82}" fill="{c("PIT")}" '
            f'stroke="{c("SUN") if k == 0 else c("FADE")}" stroke-width="3"/>')
        for ln in range(11):
            w = rnd.uniform(.2, .85) * (paneW - 40)
            col = c("SUN") if (k == 0 and ln in (0, 6)) else c("HORIZON")
            add(f'<rect x="{px0 + 20 + (24 if ln % 4 in (1, 2) else 0):.0f}" y="{sy0 + 56 + ln * 30}" width="{w:.0f}" height="8" fill="{col}"/>')
    add(f'<rect x="{sx0 + 20}" y="{sy0 + 56 + 11 * 30}" width="16" height="22" fill="{c("DAWN")}"/>')

    # desk lamp (left end)
    bx, by = 2250, DESK_Y
    add(f'<rect x="{bx - 70}" y="{by - 18}" width="140" height="18" rx="4" fill="{c("FADE")}"/>')
    j1, j2 = (bx + 30, by - 330), (bx + 170, by - 450)
    add(f'<polyline points="{bx},{by - 18} {j1[0]},{j1[1]} {j2[0]},{j2[1]}" fill="none" stroke="{c("HORIZON")}" stroke-width="10" stroke-linejoin="round"/>')
    for jx, jy in ((bx, by - 18), j1, j2):
        add(f'<circle cx="{jx}" cy="{jy}" r="11" fill="{c("FADE")}" stroke="{c("HAZE")}" stroke-width="2"/>')
    add(f'<path d="M {j2[0] - 20} {j2[1] - 30} L {j2[0] + 80} {j2[1] - 10} L {j2[0] + 40} {j2[1] + 110} L {j2[0] - 80} {j2[1] + 70} Z" fill="{c("FADE")}"/>')
    add(f'<path d="M {j2[0] - 80} {j2[1] + 70} L {j2[0] + 40} {j2[1] + 110} L {j2[0] + 160} {by} L {j2[0] - 160} {by} Z" '
        f'fill="{c("SUN")}" fill-opacity=".07"/>')
    add(f'<line x1="{j2[0] - 80}" y1="{j2[1] + 70}" x2="{j2[0] + 40}" y2="{j2[1] + 110}" stroke="{c("SUN")}" stroke-width="4"/>')

    # keyboard, mug, notebook
    add(f'<rect x="2700" y="{DESK_Y - 14}" width="380" height="14" rx="3" fill="{c("HORIZON")}"/>')
    for k in range(12):
        add(f'<line x1="{2718 + k * 30}" y1="{DESK_Y - 10}" x2="{2718 + k * 30}" y2="{DESK_Y - 4}" stroke="{c("FADE")}" stroke-width="2"/>')
    add(f'<rect x="3360" y="{DESK_Y - 110}" width="84" height="110" rx="6" fill="{c("DAWN")}"/>')
    add(f'<path d="M 3444 {DESK_Y - 88} A 30 30 0 0 1 3444 {DESK_Y - 28}" fill="none" stroke="{c("DAWN")}" stroke-width="12"/>')
    add(f'<rect x="3360" y="{DESK_Y - 80}" width="84" height="8" fill="{c("SUN")}"/>')
    for k, col in enumerate(("FADE", "HORIZON", "DUSK")):
        add(f'<rect x="{3530 - k * 6}" y="{DESK_Y - 22 - k * 22}" width="{260 - k * 20}" height="22" fill="{c(col)}" stroke="{c("NIGHT")}" stroke-width="2"/>')

    # chair in profile
    cx0 = 2900
    add(f'<rect x="{cx0}" y="{DESK_Y + 110}" width="360" height="30" rx="8" fill="{c("DUSK")}" stroke="{c("FADE")}" stroke-width="3"/>')
    add(f'<path d="M {cx0 + 20} {DESK_Y + 110} L {cx0 - 10} {DESK_Y - 40}" stroke="{c("FADE")}" stroke-width="14" stroke-linecap="round"/>')
    add(f'<rect x="{cx0 - 50}" y="{DESK_Y - 90}" width="70" height="200" rx="20" fill="{c("DUSK")}" stroke="{c("FADE")}" stroke-width="3" transform="rotate(-7 {cx0} {DESK_Y})"/>')
    add(f'<line x1="{cx0 + 180}" y1="{DESK_Y + 140}" x2="{cx0 + 180}" y2="{FLOOR - 40}" stroke="{c("FADE")}" stroke-width="14"/>')
    add(f'<line x1="{cx0 + 40}" y1="{FLOOR - 20}" x2="{cx0 + 320}" y2="{FLOOR - 20}" stroke="{c("FADE")}" stroke-width="10" stroke-linecap="round"/>')
    for wx in (cx0 + 40, cx0 + 320):
        add(f'<circle cx="{wx}" cy="{FLOOR - 8}" r="10" fill="{c("HORIZON")}"/>')

    return "\n".join(o)


VIEWS = {
    "wide": (3840, 1080, (0, 560, 4000, 4000 * 1080 / 3840)),
    "main": (2736, 1824, (1240, 160, 2475, 1650)),
}


def render(view, out):
    w, h, (vx, vy, vw, vh) = VIEWS[view]
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
           f'viewBox="{vx} {vy} {vw:.2f} {vh:.2f}" preserveAspectRatio="xMidYMid slice">\n{scene()}\n</svg>')
    with tempfile.NamedTemporaryFile("w", suffix=".svg") as tmp:
        tmp.write(svg)
        tmp.flush()
        subprocess.run(["resvg", "-w", str(w), "-h", str(h), tmp.name, str(out)], check=True)


def build(theme_dir):
    slug = theme_dir.name
    load_palette(theme_dir)
    render("main", theme_dir / f"wallpaper-{slug}.png")
    wide = theme_dir / "wide.tmp.png"
    render("wide", wide)
    for side, x in (("left", 0), ("right", 1920)):
        subprocess.run(["magick", str(wide), "-crop", f"1920x1080+{x}+0", "+repage",
                        str(theme_dir / f"wallpaper-{slug}-{side}.png")], check=True)
    wide.unlink()
    print(slug)


if __name__ == "__main__":
    dirs = [Path(a) for a in sys.argv[1:]] or sorted(ROOT.glob("themes/*/ghost-*"))
    for d in dirs:
        build(d)
