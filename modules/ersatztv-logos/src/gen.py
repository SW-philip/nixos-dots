# Fonts (Google Fonts, OFL/Apache): Bungee, Fredoka (wght 700), Bangers, Luckiest Guy,
# Righteous, Audiowide, Monoton, Limelight, Mountains of Christmas, Cinzel Decorative, in <fontdir> as their upstream .ttf names.
# Run: nix-shell -p "python3.withPackages (ps: [ ps.fonttools ])" librsvg --run "python3 gen.py <fontdir> <outdir> [n...]",
# then rsvg-convert -w 800 each SVG and trim (magick -trim) into ../<n>.png.
#!/usr/bin/env python3
"""ErsatzTV channel logos 1-9, 21-24: one distinct typeface, palette and
icon each. Text is converted to outlines so the SVGs need no fonts.

    gen.py <fontdir> <outdir> [n...]     # only those channels, else all
"""
import math
import random
import sys
from pathlib import Path

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

FONTS, OUT = Path(sys.argv[1]), Path(sys.argv[2])
_cache = {}


def font(name):
    if name not in _cache:
        f = TTFont(FONTS / name)
        _cache[name] = (f.getGlyphSet(), f.getBestCmap(), f["head"].unitsPerEm)
    return _cache[name]


def text(fname, s, size, x, base, track=0.0, anchor="start"):
    """Return (path d, x0, x1, top, bottom) for s set at baseline `base`."""
    gs, cmap, upm = font(fname)
    k = size / upm
    width = sum(gs[cmap[ord(c)]].width * k + track for c in s) - track
    if anchor == "middle":
        x -= width / 2
    d, cx, top, bot = [], x, base, base
    for c in s:
        g = gs[cmap[ord(c)]]
        pen = SVGPathPen(gs)
        g.draw(TransformPen(pen, (k, 0, 0, -k, cx, base)))
        d.append(pen.getCommands())
        bp = BoundsPen(gs)
        g.draw(bp)
        if bp.bounds:
            top = min(top, base - bp.bounds[3] * k)
            bot = max(bot, base - bp.bounds[1] * k)
        cx += g.width * k + track
    return " ".join(d), x, x + width, top, bot


def layered(d, fills, outline=None, ow=0, shadow=None, dx=0, dy=0):
    """Text path with optional offset shadow and outline under the fill."""
    out = []
    if shadow:
        out.append(f'<path d="{d}" transform="translate({dx} {dy})" fill="{shadow}" '
                   f'stroke="{shadow}" stroke-width="{ow}" stroke-linejoin="round"/>')
    if outline:
        out.append(f'<path d="{d}" fill="{outline}" stroke="{outline}" stroke-width="{ow}" stroke-linejoin="round"/>')
    out.append(f'<path d="{d}" fill="{fills}"/>')
    return "".join(out)


def svg(w, h, body, defs=""):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w:.0f}" height="{h:.0f}" '
            f'viewBox="0 0 {w:.0f} {h:.0f}">{f"<defs>{defs}</defs>" if defs else ""}{body}</svg>')


def per_letter(fname, s, size, x, base, colors, track=0.0):
    """Each glyph its own colour; returns (list of (d, colour), x1, top)."""
    out, cx, top = [], x, base
    for i, c in enumerate(s):
        d, _, x1, t, _ = text(fname, c, size, cx, base)
        out.append((d, colors[i % len(colors)]))
        top = min(top, t)
        cx = x1 + track
    return out, cx - track, top


# 4 Kids Movies: theatre marquee with chase lights
def kids_movies():
    F = "Bungee-Regular.ttf"
    l1 = text(F, "KIDS", 120, 0, 0, 4, "middle")
    l2 = text(F, "MOVIES", 120, 0, 0, 4, "middle")
    tw = max(l1[2] - l1[1], l2[2] - l2[1])
    bw, bh = tw + 110, 300
    W, H = bw + 40, bh + 40
    cx = W / 2
    l1 = text(F, "KIDS", 120, cx, 165, 4, "middle")
    l2 = text(F, "MOVIES", 120, cx, 290, 4, "middle")
    body = [f'<rect x="20" y="20" width="{bw}" height="{bh}" rx="28" fill="#b3122e" stroke="#2a0a12" stroke-width="12"/>',
            f'<rect x="58" y="58" width="{bw - 76}" height="{bh - 76}" rx="12" fill="#7a0c20"/>']
    # bulbs along the border
    per = 2 * (bw + bh)
    n = int(per / 40)
    for i in range(n):
        t = i / n * per
        if t < bw:
            x, y = 20 + t, 20
        elif t < bw + bh:
            x, y = 20 + bw, 20 + t - bw
        elif t < 2 * bw + bh:
            x, y = 20 + bw - (t - bw - bh), 20 + bh
        else:
            x, y = 20, 20 + bh - (t - 2 * bw - bh)
        body.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="11" fill="#ffe27a" stroke="#f08a00" stroke-width="4"/>')
    for d, *_ in (l1, l2):
        body.append(layered(d, "#fff6e0", shadow="#2a0a12", ow=6, dx=6, dy=6))
    return svg(W, H, "".join(body))


# 2 Little Kids: pastel blocks, lowercase rounded type
def little_kids():
    F = "Fredoka-Bold.ttf"
    pastel = ["#ff9aa2", "#ffc46b", "#86d9a5", "#7ec8f2", "#b9a3f5", "#ff9ed1"]
    plum = "#5b4a6b"
    body = []
    blocks = [(40, 150, "#ff9aa2", "a"), (150, 150, "#7ec8f2", "b"), (95, 45, "#86d9a5", "c")]
    for x, y, col, ch in blocks:
        body.append(f'<rect x="{x}" y="{y}" width="100" height="100" rx="22" fill="{col}" stroke="{plum}" stroke-width="8"/>')
        body.append(f'<rect x="{x + 12}" y="{y + 12}" width="76" height="76" rx="14" fill="#ffffff" fill-opacity="0.35"/>')
        d, *_ = text(F, ch, 78, x + 50, y + 76, 0, "middle")
        body.append(f'<path d="{d}" fill="#ffffff" stroke="{plum}" stroke-width="5" paint-order="stroke"/>')
    g1, x1, _ = per_letter(F, "little", 132, 290, 128, pastel, -2)
    g2, x2, _ = per_letter(F, "kids", 132, 290, 250, pastel[3:] + pastel[:3], -2)
    for d, c in g1 + g2:
        body.append(f'<path d="{d}" fill="{plum}" stroke="{plum}" stroke-width="18" stroke-linejoin="round"/>')
    for d, c in g1 + g2:
        body.append(f'<path d="{d}" fill="{c}" stroke="#ffffff" stroke-width="5" paint-order="stroke"/>')
    return svg(max(x1, x2) + 30, 275, "".join(body))


# 3 Cartoons: comic starburst, Bangers, rocket
def cartoons():
    F = "Bangers-Regular.ttf"
    cx, cy, R = 150, 150, 135
    pts = []
    for i in range(32):
        r = R if i % 2 == 0 else R * 0.68
        a = i / 32 * 2 * math.pi
        pts.append(f"{cx + r * math.cos(a):.1f},{cy + r * math.sin(a):.1f}")
    body = [f'<polygon points="{" ".join(pts)}" fill="#ffd400" stroke="#111" stroke-width="10" stroke-linejoin="round"/>']
    # halftone dots inside the burst
    for i in range(-6, 7):
        for j in range(-6, 7):
            x, y = cx + i * 18 + (j % 2) * 9, cy + j * 18
            dist = math.hypot(x - cx, y - cy)
            if dist < R * 0.6:
                body.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{3.5 + dist / R * 3:.1f}" fill="#ff9f1c"/>')
    # rocket, tilted up-right
    body.append(f'<g transform="translate({cx} {cy}) rotate(40)">'
                '<path d="M0 -95 C38 -60 38 20 26 50 L-26 50 C-38 20 -38 -60 0 -95 Z" fill="#f4f4f4" stroke="#111" stroke-width="9" stroke-linejoin="round"/>'
                '<path d="M-26 20 L-56 62 L-24 52 Z M26 20 L56 62 L24 52 Z" fill="#e63946" stroke="#111" stroke-width="8" stroke-linejoin="round"/>'
                '<circle cx="0" cy="-22" r="17" fill="#3a86ff" stroke="#111" stroke-width="8"/>'
                '<path d="M-16 52 Q0 105 16 52 Z" fill="#ff7b00" stroke="#111" stroke-width="7" stroke-linejoin="round"/></g>')
    x0 = 310
    d, _, x2, *_ = text(F, "CARTOONS!", 170, x0 + 20, 212, 6)
    body.append(f'<g transform="skewX(-8)">{layered(d, "#e63946", outline="#111", ow=14, shadow="#1d4ed8", dx=9, dy=9)}</g>')
    return svg(x2 + 30, 310, "".join(body))


# Retro Toons (channel 4 until 2026-12): slime splat
def retro_toons():
    F = "LuckiestGuy-Regular.ttf"
    rng = random.Random(4)
    l1 = text(F, "RETRO", 118, 0, 0, 2)
    l2 = text(F, "TOONS", 118, 0, 0, 2)
    tw = max(l1[2] - l1[1], l2[2] - l2[1])
    W, H = tw + 160, 330
    cx, cy = W / 2, 160
    pts = []
    n = 26
    for i in range(n):
        a = i / n * 2 * math.pi
        rx, ry = (tw / 2 + 60), 135
        jit = rng.uniform(0.86, 1.08) if i % 2 else rng.uniform(0.95, 1.12)
        pts.append((cx + rx * jit * math.cos(a), cy + ry * jit * math.sin(a)))
    # smooth closed curve through the points
    dpath = f"M{(pts[0][0] + pts[-1][0]) / 2:.1f},{(pts[0][1] + pts[-1][1]) / 2:.1f} "
    for i in range(n):
        p, q = pts[i], pts[(i + 1) % n]
        dpath += f"Q{p[0]:.1f},{p[1]:.1f} {(p[0] + q[0]) / 2:.1f},{(p[1] + q[1]) / 2:.1f} "
    body = [f'<path d="{dpath}Z" fill="#7ac943" stroke="#244d12" stroke-width="10" stroke-linejoin="round"/>']
    for dx_, ln in ((-0.25, 55), (0.1, 75), (0.32, 40)):
        x = cx + dx_ * (tw + 120)
        body.append(f'<path d="M{x - 14:.1f},{cy + 120} L{x - 14:.1f},{cy + 120 + ln} a14,14 0 0 0 28,0 L{x + 14:.1f},{cy + 120} Z" '
                    f'fill="#7ac943" stroke="#244d12" stroke-width="8" stroke-linejoin="round"/>')
    body.append(f'<path d="{dpath}Z" fill="#7ac943" transform="translate(0 -4)"/>')
    for i, (sx, sy, r) in enumerate([(cx - tw / 2 - 40, 50, 14), (cx + tw / 2 + 50, 60, 10), (cx + tw / 2 + 30, 285, 12)]):
        body.append(f'<circle cx="{sx:.1f}" cy="{sy}" r="{r}" fill="#7ac943" stroke="#244d12" stroke-width="6"/>')
    for s_, base in (("RETRO", 150), ("TOONS", 262)):
        d, *_ = text(F, s_, 118, cx, base, 2, "middle")
        body.append(layered(d, "#7b2cbf", outline="#ffffff", ow=16, shadow="#240046", dx=0, dy=7))
    return svg(W, H + 40, "".join(body))


# 5 Music Videos: neon equalizer on a dark screen, Righteous
def music_videos():
    F = "Righteous-Regular.ttf"
    ink, pink, violet, cyan, sun = "#160b2e", "#ff2e88", "#8b3dff", "#22d3ff", "#ffe14d"
    rng = random.Random(5)
    d1, _, a1, *_ = text(F, "MUSIC", 150, 300, 160, 6)
    d2, _, a2, *_ = text(F, "VIDEOS", 92, 304, 262, 10)
    W, H = max(a1, a2) + 40, 300
    defs = ('<linearGradient id="eq" x1="0" y1="1" x2="0" y2="0">'
            f'<stop offset="0" stop-color="{violet}"/><stop offset="0.55" stop-color="{pink}"/>'
            f'<stop offset="1" stop-color="{sun}"/></linearGradient>'
            '<linearGradient id="word" x1="0" y1="0" x2="1" y2="0">'
            f'<stop offset="0" stop-color="{cyan}"/><stop offset="1" stop-color="{pink}"/></linearGradient>')
    # TV screen with an equalizer and two notes
    body = [f'<rect x="12" y="22" width="262" height="256" rx="40" fill="{ink}" stroke="{cyan}" stroke-width="10"/>']
    for i in range(7):
        h = 40 + rng.random() * 130 if i not in (2, 4) else 170 - i * 8
        x = 40 + i * 31
        body.append(f'<rect x="{x}" y="{250 - h:.0f}" width="22" height="{h:.0f}" rx="6" fill="url(#eq)"/>')
    for nx, ny, sc in ((198, 92, 1.0), (88, 74, 0.8)):
        body.append(f'<g transform="translate({nx} {ny}) scale({sc})" fill="{sun}" stroke="{ink}" stroke-width="5">'
                    '<ellipse cx="0" cy="44" rx="20" ry="15" transform="rotate(-20 0 44)"/>'
                    '<rect x="13" y="-26" width="9" height="70" rx="3"/>'
                    '<path d="M18 -26 Q50 -14 40 22 Q36 2 18 -6 Z"/></g>')
    body.append(layered(d1, "url(#word)", outline=ink, ow=16, shadow=violet, dx=7, dy=7))
    body.append(layered(d2, "#ffffff", outline=ink, ow=12, shadow=pink, dx=5, dy=5))
    return svg(W, H, "".join(body), defs)


# 6 Kids Live Action: clapperboard, Luckiest Guy
def live_action():
    F = "LuckiestGuy-Regular.ttf"
    ink, sun, coral, sky = "#1b1f3b", "#ffd23f", "#ff5a5f", "#22b8f0"
    body = [f'<rect x="20" y="120" width="250" height="160" rx="18" fill="{sky}" stroke="{ink}" stroke-width="12"/>']
    bar = "".join(f'<path d="M{20 + i * 62} 0 h31 l-22 44 h-31 Z" fill="#ffffff"/>' for i in range(1, 4))
    for tf in ("translate(20 76)", "translate(20 74) rotate(-14 0 44)"):
        body.append(f'<g transform="{tf}"><rect width="250" height="44" rx="8" fill="{ink}" stroke="{ink}" stroke-width="12"/>{bar}</g>')
    body.append(f'<path d="M118 165 L188 202 L118 239 Z" fill="{sun}" stroke="{ink}" stroke-width="10" stroke-linejoin="round"/>')
    d1, _, a1, *_ = text(F, "KIDS LIVE", 110, 310, 150, 3)
    d2, _, a2, *_ = text(F, "ACTION", 130, 310, 275, 4)
    body.append(layered(d1, sun, outline=ink, ow=16, shadow=coral, dx=6, dy=6))
    body.append(layered(d2, coral, outline=ink, ow=16, shadow=sky, dx=6, dy=6))
    return svg(max(a1, a2) + 30, 310, "".join(body))


# 7 Anime: blue speed lines around a yellow disc, Bangers
def anime():
    F = "Bangers-Regular.ttf"
    ink, red, pink, cream, sky, sun = "#1a1030", "#e6263f", "#ff6fa8", "#fff4e0", "#22b8f0", "#ffd84d"
    cx, cy = 150, 150
    body = [f'<circle cx="{cx}" cy="{cy}" r="132" fill="{cream}" stroke="{ink}" stroke-width="11"/>']
    for i in range(16):
        a, b = (i / 16 * 2 * math.pi, (i + 0.5) / 16 * 2 * math.pi)
        body.append(f'<polygon points="{cx},{cy} {cx + 126 * math.cos(a):.1f},{cy + 126 * math.sin(a):.1f} '
                    f'{cx + 126 * math.cos(b):.1f},{cy + 126 * math.sin(b):.1f}" fill="{sky}"/>')
    body.append(f'<circle cx="{cx}" cy="{cy}" r="66" fill="{sun}" stroke="{ink}" stroke-width="10"/>')
    d, _, x1, *_ = text(F, "ANIME", 210, 340, 225, 8)
    body.append(f'<g transform="skewX(-8)">{layered(d, red, outline=ink, ow=18, shadow=pink, dx=9, dy=9)}</g>')
    return svg(x1 + 30, 300, "".join(body))


# 8 Science!: flask + Audiowide
def science():
    F = "Audiowide-Regular.ttf"
    navy, teal, lime = "#0b2545", "#13c4a3", "#b5e61d"
    body = [
        # flask
        '<path d="M80 40 L140 40 L140 115 L205 240 Q215 265 190 270 L30 270 Q5 265 15 240 L80 115 Z" fill="#e8fbff" stroke="#0b2545" stroke-width="12" stroke-linejoin="round"/>',
        '<path d="M52 180 L168 180 L198 242 Q204 256 188 258 L32 258 Q16 256 22 242 Z" fill="#13c4a3"/>',
        '<rect x="66" y="26" width="88" height="22" rx="8" fill="#0b2545"/>',
    ]
    for x, y, r in ((95, 215, 12), (130, 232, 8), (115, 160, 9), (100, 120, 6), (128, 95, 11), (108, 62, 7)):
        body.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{lime if y < 180 else "#e8fbff"}" stroke="{navy}" stroke-width="4"/>')
    d, _, x1, *_ = text(F, "SCIENCE!", 128, 250, 205, 4)
    body.append(layered(d, teal, outline=navy, ow=16, shadow=lime, dx=7, dy=7))
    return svg(x1 + 30, 290, "".join(body))


# 9 Retro: VHS-label stripes, Monoton
def retro():
    F = "Monoton-Regular.ttf"
    d, x0, x1, top, bot = text(F, "RETRO", 170, 70, 215, 4)
    W = x1 + 260
    stripes = ["#ff3c6f", "#ff8a3d", "#ffd23f", "#3ddc97", "#3aa7ff"]
    body = [f'<rect x="10" y="10" width="{W - 20:.0f}" height="270" rx="26" fill="#1a1033"/>']
    for i, c in enumerate(stripes):
        x = W - 250 + i * 34
        body.append(f'<polygon points="{x:.0f},10 {x + 26:.0f},10 {x + 126:.0f},280 {x + 100:.0f},280" fill="{c}" clip-path="url(#label)"/>')
    body.append(f'<rect x="10" y="10" width="{W - 20:.0f}" height="270" rx="26" fill="none" stroke="#ff5fa2" stroke-width="8"/>')
    defs = (f'<clipPath id="label"><rect x="10" y="10" width="{W - 20:.0f}" height="270" rx="26"/></clipPath>'
            '<linearGradient id="sun" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="#ffd23f"/><stop offset="0.5" stop-color="#ff5fa2"/>'
            '<stop offset="1" stop-color="#9b5de5"/></linearGradient>')
    body.append(f'<path d="{d}" fill="url(#sun)"/>')
    return svg(W, 290, "".join(body), defs)


# 24 Movies: art deco gold + film reel
def movie_night():
    F = "Limelight-Regular.ttf"
    gold, wine, char = "#e9b949", "#6b1420", "#222226"
    body = []
    cx, cy, R = 140, 150, 118
    strip = f'M{cx} {cy + R - 10} C{cx + 60} {cy + R + 10} {cx + 150} {cy + R - 30} {cx + 230} {cy + R + 20}'
    body.append(f'<path d="{strip}" fill="none" stroke="{gold}" stroke-width="54"/>')
    body.append(f'<path d="{strip}" fill="none" stroke="{char}" stroke-width="42"/>')
    for i in range(6):
        x = cx + 30 + i * 36
        y = cy + R - 10 + (i * 8) - 6
        body.append(f'<rect x="{x}" y="{y - 26}" width="16" height="10" rx="2" fill="{gold}" transform="rotate(8 {x} {y})"/>')
    body.append(f'<circle cx="{cx}" cy="{cy}" r="{R}" fill="{char}" stroke="{gold}" stroke-width="10"/>')
    for i in range(5):
        a = i / 5 * 2 * math.pi - math.pi / 2
        body.append(f'<circle cx="{cx + 62 * math.cos(a):.1f}" cy="{cy + 62 * math.sin(a):.1f}" r="30" fill="{gold}" fill-opacity="0.18" stroke="{gold}" stroke-width="5"/>')
    body.append(f'<circle cx="{cx}" cy="{cy}" r="20" fill="{gold}"/>')
    x0 = cx + R + 50
    d1, _, a1, *_ = text(F, "MOVIE", 128, x0, 140, 8)
    d2, _, a2, *_ = text(F, "NIGHT", 128, x0, 272, 8)
    for d in (d1, d2):
        body.append(layered(d, gold, outline=wine, ow=10))
    body.append(f'<rect x="{x0}" y="160" width="{max(a1, a2) - x0:.0f}" height="6" fill="{gold}"/>')
    return svg(max(a1, a2) + 30, 300, "".join(body))


# 1 Kids Christmas: the Kids Movies marquee in red and green, fairy lights, snow caps
def kids_christmas():
    F = "MountainsofChristmas-Bold.ttf"
    w = text(F, "CHRISTMAS", 150, 0, 0, 4, "middle")
    W, H = w[2] - w[1] + 150, 380
    cx = W / 2
    lights = ["#ffd23f", "#ff5a5f", "#4fc3f7", "#8bd450"]
    body = [f'<rect x="20" y="30" width="{W - 40}" height="{H - 60}" rx="30" fill="#12613a" stroke="#0a2f1d" stroke-width="12"/>',
            f'<rect x="56" y="66" width="{W - 112}" height="{H - 132}" rx="14" fill="#b3122e"/>']
    n = 16
    for i in range(n):
        x = 45 + i * (W - 90) / (n - 1)
        for y in (48, H - 48):
            body.append(f'<circle cx="{x:.1f}" cy="{y}" r="11" fill="{lights[i % 4]}" stroke="#0a2f1d" stroke-width="3"/>')
    for s, size, base in (("KIDS", 92, 160), ("CHRISTMAS", 150, 298)):
        d, *_ = text(F, s, size, cx, base, 4, "middle")
        body.append(layered(d, "#fff8ea", shadow="#4a0713", ow=6, dx=5, dy=5))
    body.append(f'<path d="M34 46 Q34 12 78 14 H{W - 78:.0f} Q{W - 34:.0f} 12 {W - 34:.0f} 46 '
                + " ".join(f'Q{W - 34 - (i + .5) * (W - 68) / 12:.1f} {20 if i % 2 else 52} {W - 34 - (i + 1) * (W - 68) / 12:.1f} 34' for i in range(12))
                + ' Z" fill="#ffffff"/>')
    return svg(W, H, "".join(body))


# 21 Christmas: Movie Night's deco lettering, the reel turned into a wreath
def christmas_movies():
    F = "Limelight-Regular.ttf"
    gold, wine, char = "#e9b949", "#6b1420", "#222226"
    rng = random.Random(21)
    cx, cy, R = 150, 160, 112
    body = []
    for ring, r in ((0, R + 8), (1, R - 14)):
        for i in range(34):
            a = i / 34 * 2 * math.pi + ring * .09
            x, y = cx + r * math.cos(a), cy + r * math.sin(a)
            body.append(f'<ellipse cx="{x:.1f}" cy="{y:.1f}" rx="26" ry="10" fill="{rng.choice(["#1f7a45", "#2b9457", "#17613a"])}" '
                        f'transform="rotate({math.degrees(a) + (55 if ring else 120):.0f} {x:.1f} {y:.1f})"/>')
    for i in range(9):
        a = i / 9 * 2 * math.pi + .2
        body.append(f'<circle cx="{cx + R * math.cos(a):.1f}" cy="{cy + R * math.sin(a):.1f}" r="10" fill="#d7263d" stroke="{wine}" stroke-width="2"/>')
    body.append(f'<circle cx="{cx}" cy="{cy}" r="82" fill="{char}" stroke="{gold}" stroke-width="7"/>')
    for i in range(5):
        a = i / 5 * 2 * math.pi - math.pi / 2
        body.append(f'<circle cx="{cx + 47 * math.cos(a):.1f}" cy="{cy + 47 * math.sin(a):.1f}" r="21" fill="{gold}" fill-opacity="0.18" stroke="{gold}" stroke-width="4"/>')
    body.append(f'<circle cx="{cx}" cy="{cy}" r="13" fill="{gold}"/>')
    by = cy + R + 4
    for s in (-1, 1):
        body.append(f'<path d="M{cx} {by} q{s * 58} -42 {s * 62} 0 q{s * -4} 40 {s * -62} 0 Z" fill="#d7263d" stroke="{wine}" stroke-width="4"/>')
    body.append(f'<circle cx="{cx}" cy="{by}" r="13" fill="#d7263d" stroke="{wine}" stroke-width="4"/>')
    x0 = cx + R + 60
    d, _, a1, *_ = text(F, "CHRISTMAS", 130, x0, 192, 4)
    body.append(layered(d, gold, outline=wine, ow=10))
    for y in (62, 222):
        body.append(f'<rect x="{x0}" y="{y}" width="{a1 - x0:.0f}" height="6" fill="{gold}"/>')
    return svg(a1 + 30, 320, "".join(body))


# 22 Westeros: steel lettering on a longsword, ice one side and fire the other
def westeros():
    F = "CinzelDecorative-Bold.ttf"
    d, x0, x1, top, bot = text(F, "WESTEROS", 150, 60, 190, 6)
    W, cy = x1 + 60, 250
    defs = ('<linearGradient id="b" x1="0" x2="1"><stop offset="0" stop-color="#8fd3f4"/><stop offset=".45" stop-color="#eef3f7"/>'
            '<stop offset=".6" stop-color="#f7d488"/><stop offset="1" stop-color="#e2541b"/></linearGradient>'
            '<linearGradient id="s" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stop-color="#f4f7fa"/><stop offset=".5" stop-color="#9aa7b3"/>'
            '<stop offset="1" stop-color="#dfe6ec"/></linearGradient>')
    body = [f'<path d="M210 {cy - 12} H{W - 70:.0f} L{W - 20:.0f} {cy} L{W - 70:.0f} {cy + 12} H210 Z" fill="url(#s)" stroke="#20262c" stroke-width="5" stroke-linejoin="round"/>',
            f'<path d="M214 {cy} H{W - 60:.0f}" stroke="#6d7a86" stroke-width="3"/>',
            f'<rect x="92" y="{cy - 10}" width="106" height="20" rx="6" fill="#5a3a22" stroke="#20262c" stroke-width="5"/>',
            *(f'<path d="M{x} {cy - 9} l10 18" stroke="#c99a4a" stroke-width="4"/>' for x in range(102, 190, 18)),
            f'<rect x="194" y="{cy - 40}" width="20" height="80" rx="8" fill="#c99a4a" stroke="#20262c" stroke-width="5"/>',
            f'<circle cx="80" cy="{cy}" r="18" fill="#c99a4a" stroke="#20262c" stroke-width="5"/>',
            layered(d, "url(#b)", outline="#14181c", ow=14)]
    return svg(W, 310, "".join(body), defs)


# Comedy (was 23): stand-up club, brick wall, neon sign and a microphone
def comedy():
    F = "Bungee-Regular.ttf"
    d, x0, x1, *_ = text(F, "COMEDY", 150, 190, 218, 4)
    W, H = x1 + 60, 320
    rng = random.Random(23)
    body = ['<clipPath id="c"><rect x="14" y="14" width="%.0f" height="%d" rx="26"/></clipPath>' % (W - 28, H - 28),
            f'<rect x="14" y="14" width="{W - 28:.0f}" height="{H - 28}" rx="26" fill="#2a1512"/><g clip-path="url(#c)">']
    for r in range(9):
        for c in range(-1, int(W / 80) + 1):
            body.append(f'<rect x="{c * 80 + (40 if r % 2 else 0)}" y="{14 + r * 34}" width="74" height="28" rx="3" '
                        f'fill="{rng.choice(["#7a2f22", "#86372a", "#6c281d", "#7f3325"])}"/>')
    body.append("</g>")
    body.append(f'<rect x="14" y="14" width="{W - 28:.0f}" height="{H - 28}" rx="26" fill="none" stroke="#1a0d0b" stroke-width="10"/>')
    for w, o in ((34, .16), (22, .28)):
        body.append(f'<path d="{d}" fill="none" stroke="#ffd23f" stroke-opacity="{o}" stroke-width="{w}" stroke-linejoin="round"/>')
    body.append(layered(d, "#fff3b8", outline="#f08a00", ow=10))
    body.append('<g transform="rotate(-18 110 160)"><rect x="97" y="140" width="26" height="130" rx="10" fill="#20242a" stroke="#0d0f12" stroke-width="5"/>'
                '<rect x="86" y="126" width="48" height="20" rx="6" fill="#59636e" stroke="#0d0f12" stroke-width="5"/>'
                '<circle cx="110" cy="90" r="42" fill="#c9d2da" stroke="#0d0f12" stroke-width="6"/>'
                + "".join(f'<path d="M{110 - 36} {90 + k} H{110 + 36} M{110 + k} {90 - 36} V{90 + 36}" stroke="#7d8994" stroke-width="3"/>' for k in (-20, 0, 20))
                + "</g>")
    return svg(W, H, "".join(body))


# 23 Big Kids: Little Kids' blocks grown up, neon on dark, stacked X Y Z
def big_kids():
    F = "Bungee-Regular.ttf"
    neon = ["#ff4f8b", "#ffb52e", "#2fd6c3", "#5aa2ff", "#b07cff"]
    ink = "#17132b"
    body = []
    for x, y, col, ch in [(40, 150, neon[0], "X"), (150, 150, neon[3], "Y"), (95, 45, neon[1], "Z")]:
        body.append(f'<rect x="{x}" y="{y}" width="100" height="100" rx="14" fill="{ink}" stroke="{ink}" stroke-width="16"/>'
                    f'<rect x="{x + 4}" y="{y + 4}" width="92" height="92" rx="11" fill="#2b2450" stroke="{col}" stroke-width="7"/>')
        d, *_ = text(F, ch, 70, x + 50, y + 75, 0, "middle")
        body.append(f'<path d="{d}" fill="{col}"/>')
    g1, x1, _ = per_letter(F, "BIG", 138, 292, 138, neon, 2)
    g2, x2, _ = per_letter(F, "KIDS", 138, 292, 252, neon[3:] + neon[:3], 2)
    for d, _ in g1 + g2:
        body.append(f'<path d="{d}" fill="{ink}" stroke="{ink}" stroke-width="20" stroke-linejoin="round"/>')
    for d, c in g1 + g2:
        body.append(f'<path d="{d}" fill="{c}"/>')
    return svg(max(x1, x2) + 30, 275, "".join(body))


OUT.mkdir(parents=True, exist_ok=True)
LOGOS = {"1": kids_christmas, "2": little_kids, "3": cartoons, "4": kids_movies,
         "5": music_videos, "6": live_action, "7": anime, "8": science, "9": retro, "21": christmas_movies,
         "22": westeros, "23": big_kids, "24": movie_night}
for n, fn in LOGOS.items():
    if sys.argv[3:] and n not in sys.argv[3:]:
        continue
    (OUT / f"{n}.svg").write_text(fn())
    print("wrote", n)
