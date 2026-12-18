#!/usr/bin/env python3
"""Christmas versions of the channel logos.

Snow settles on every upward-facing edge of a logo, a Santa hat sits on its
top-left corner and a string of lights hangs underneath, so each channel stays
recognisable. Channels with a drawn Christmas logo (1, 21) are left alone.

    nix-shell -p "python3.withPackages (ps: [ ps.pillow ps.numpy ])" --run \\
      "python3 src/christmas.py <channel>..."  # from modules/ersatztv-logos

With no channels, every logo. Writes christmas/<n>.png; Jellyfin's splash comes
from christmas-splash.py.
"""
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent.parent
OUT = HERE / "christmas"
DRAWN = {"1", "21"}
BULBS = [(255, 70, 70), (255, 214, 64), (80, 200, 255), (110, 220, 110), (255, 140, 220)]
SNOW, RED, FUR, INK = (250, 252, 255), (206, 30, 45), (248, 248, 246), (28, 18, 22)
SS = 3  # supersampling for the hand-drawn shapes


def snow_cap(alpha, depth):
    """White on every opaque pixel with open sky above it, a few px deep, then rounded."""
    a = alpha > 128
    open_above = np.ones_like(a)
    for k in range(1, depth + 1):
        shifted = np.zeros_like(a)
        shifted[k:] = a[:-k]
        open_above &= ~shifted | (np.arange(a.shape[0])[:, None] < k)
    top = a & np.roll(~a, depth, axis=0)
    cap = np.zeros_like(a)
    for k in range(depth):
        cap |= np.roll(top, -k, axis=0) & a
    cap &= open_above | cap
    img = Image.fromarray((cap * 255).astype("uint8")).filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.GaussianBlur(1.2))
    return img.point(lambda v: 255 if v > 90 else int(v * 2.8))


def drifts(alpha, depth, rng):
    """Lumps on the snow cap: little mounds where the surface is flat."""
    a = np.asarray(alpha) > 128
    h, w = a.shape
    tops = {}
    for x in range(w):
        col = np.flatnonzero(a[:, x])
        if col.size:
            tops[x] = col[0]
    out = Image.new("L", (w, h))
    d = ImageDraw.Draw(out)
    xs = sorted(tops)
    for x in xs[:: max(depth, 6)]:
        if rng.random() < 0.55 and x + depth in tops and abs(tops[x + depth] - tops[x]) <= 2:
            r = rng.uniform(0.7, 1.4) * depth
            d.ellipse([x - r * 1.6, tops[x] - r * 0.9, x + r * 1.6, tops[x] + r * 0.9], fill=255)
    return out, tops


def santa_hat(size):
    s = size * SS
    img = Image.new("RGBA", (int(s * 1.5), int(s * 1.25)))
    d = ImageDraw.Draw(img)
    base_y, x0, x1 = s * 1.0, s * 0.12, s * 1.08
    tip = (s * 1.32, s * 0.36)
    pts = [(x0, base_y)]
    for i in range(1, 21):
        t = i / 20
        pts.append((x0 + (s * 0.55 - x0) * t + math.sin(t * math.pi) * -s * 0.05, base_y - s * 0.95 * math.sin(t * math.pi / 2)))
    pts += [(s * 0.62, s * 0.08), (s * 0.95, s * 0.12), tip, (x1, base_y)]
    d.polygon(pts, fill=INK)
    inner = [(x + (s * 0.6 - x) * 0.06, y + (s * 0.6 - y) * 0.06) for x, y in pts]
    d.polygon(inner, fill=RED)
    d.rounded_rectangle([x0 - s * 0.1, base_y - s * 0.2, x1 + s * 0.1, base_y + s * 0.12], radius=s * 0.15, fill=INK)
    d.rounded_rectangle([x0 - s * 0.07, base_y - s * 0.17, x1 + s * 0.07, base_y + s * 0.09], radius=s * 0.13, fill=FUR)
    r = s * 0.15
    d.ellipse([tip[0] - r - 6, tip[1] - r - 6, tip[0] + r + 6, tip[1] + r + 6], fill=INK)
    d.ellipse([tip[0] - r, tip[1] - r, tip[0] + r, tip[1] + r], fill=FUR)
    return img.resize((img.width // SS, img.height // SS), Image.LANCZOS)


def lights(width, sag, bulb, glow=90):
    """A sagging wire of bulbs, width wide."""
    s = SS
    h = int((sag + bulb * 2.6) * s)
    img = Image.new("RGBA", (width * s, h))
    d = ImageDraw.Draw(img)
    n_swags = max(2, round(width / 260))
    pts = []
    for i in range(width * s + 1):
        t = i / (width * s) * n_swags
        pts.append((i, (bulb * 0.4 + sag * math.sin(math.pi * (t % 1))) * s))
    d.line(pts, fill=(30, 60, 36), width=max(2, int(bulb * 0.22 * s)))
    n = max(6, int(width / (bulb * 2.6)))
    for i in range(n):
        x = (i + 0.5) / n * width * s
        y = pts[min(int(x), len(pts) - 1)][1]
        c = BULBS[i % len(BULBS)]
        d.rectangle([x - bulb * 0.28 * s, y - bulb * 0.1 * s, x + bulb * 0.28 * s, y + bulb * 0.45 * s], fill=(60, 66, 60))
        halo = Image.new("RGBA", img.size)
        ImageDraw.Draw(halo).ellipse([x - bulb * 1.2 * s, y - bulb * 0.2 * s, x + bulb * 1.2 * s, y + bulb * 2.3 * s], fill=(*c, glow))
        img.alpha_composite(halo.filter(ImageFilter.GaussianBlur(bulb * 0.5 * s)))
        d = ImageDraw.Draw(img)
        d.ellipse([x - bulb * 0.5 * s, y + bulb * 0.3 * s, x + bulb * 0.5 * s, y + bulb * 1.75 * s], fill=c, outline=INK, width=s * 2)
        d.ellipse([x - bulb * 0.22 * s, y + bulb * 0.55 * s, x - bulb * 0.02 * s, y + bulb * 0.95 * s], fill=(255, 255, 255, 170))
    return img.resize((width, h // s), Image.LANCZOS)


def festive(logo, seed):
    rng = random.Random(seed)
    w, h = logo.size
    alpha = logo.getchannel("A")
    depth = max(5, round(h * 0.035))
    hat = santa_hat(round(h * 0.42))
    pad_top, pad_side, pad_bot = int(hat.height * 0.55), int(hat.width * 0.25), int(h * 0.32)
    W, H = w + pad_side * 2, h + pad_top + pad_bot
    out = Image.new("RGBA", (W, H))
    out.alpha_composite(logo, (pad_side, pad_top))
    cap = snow_cap(np.asarray(alpha), depth)
    lumps, tops = drifts(alpha, depth, rng)
    snow = Image.new("L", (W, H))
    snow.paste(cap, (pad_side, pad_top))
    lumps_full = Image.new("L", (W, H))
    lumps_full.paste(lumps, (pad_side, pad_top))
    snow = Image.fromarray(np.maximum(np.asarray(snow), np.asarray(lumps_full)))
    shade = Image.new("RGBA", (W, H), (150, 170, 200, 0))
    shade.putalpha(snow.filter(ImageFilter.GaussianBlur(2)).point(lambda v: v * 0.6))
    out.alpha_composite(shade, (0, 2))
    white = Image.new("RGBA", (W, H), (*SNOW, 255))
    white.putalpha(snow)
    out.alpha_composite(white)
    # the hat sits on the highest point in the left fifth of the logo
    left = [x for x in tops if x < w * 0.2] or list(tops)
    x = min(left, key=lambda k: tops[k])
    out.alpha_composite(hat.rotate(14, resample=Image.BICUBIC, expand=True),
                        (max(0, pad_side + x - int(hat.width * 0.35)), max(0, pad_top + tops[x] - int(hat.height * 0.82))))
    strand = lights(int(w * 0.92), h * 0.09, max(11, h * 0.075))
    out.alpha_composite(strand, (pad_side + int(w * 0.04), pad_top + h - int(h * 0.02)))
    return out.crop(out.getbbox())


def main():
    OUT.mkdir(exist_ok=True)
    on_air = sys.argv[1:] or sorted((p.stem for p in HERE.glob("*.png")), key=int)
    for n in on_air:
        logo = Image.open(HERE / f"{n}.png").convert("RGBA")
        if n not in DRAWN:
            festive(logo, int(n)).save(OUT / f"{n}.png", optimize=True)
            print("wrote", n)


if __name__ == "__main__":
    main()
