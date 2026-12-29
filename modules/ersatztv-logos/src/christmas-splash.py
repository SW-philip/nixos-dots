#!/usr/bin/env python3
"""A Christmas night backdrop for Jellyfin's splash screen.

A quiet scene rather than a poster: the Roku app lays its rows over the splash,
so the middle stays dark and empty and the detail sits low and to the sides.

    nix-shell -p "python3.withPackages (ps: [ ps.pillow ps.numpy ])" --run \\
      "python3 src/christmas-splash.py"  # from modules/ersatztv-logos

Writes ../../assets/jellyfin/splash-christmas.png.
"""
import math
import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent.parent
SPLASH = HERE.parent.parent / "assets/jellyfin/splash-christmas.png"
W, H = 1920, 1080
S = 2  # supersampling
BULBS = [(255, 80, 70), (255, 206, 90), (110, 200, 255), (120, 230, 140), (255, 150, 220)]
WARM = (255, 196, 110)


def gradient(stops):
    """Vertical gradient through (position, rgb) stops, full size."""
    ys = np.linspace(0, 1, H * S)
    pos = [p for p, _ in stops]
    rgb = np.stack([np.interp(ys, pos, [c[i] for _, c in stops]) for i in range(3)], axis=1)
    return np.repeat(rgb[:, None, :], W * S, axis=1)


def glow(img, box, color, blur, alpha=255):
    layer = Image.new("RGBA", img.size)
    ImageDraw.Draw(layer).ellipse(box, fill=(*color, alpha))
    img.alpha_composite(layer.filter(ImageFilter.GaussianBlur(blur)))


def ridge(rng, base, amp, freqs, step=6):
    """Points along a wavy horizon at height base."""
    phase = [rng.uniform(0, 6.3) for _ in freqs]
    return [(x, base + sum(a * math.sin(x / f + p) for (f, a), p in zip(freqs, phase)) * amp)
            for x in range(0, W * S + step, step)]


def pine(d, x, y, h, body, snow, rng, girth=0.42):
    """A spruce standing at (x, y), h tall: jagged tiers with snow on the tips."""
    tiers = 6
    w = h * girth
    d.rectangle([x - h * 0.025, y - h * 0.08, x + h * 0.025, y], fill=body)
    for t in range(tiers):
        top = y - h + h * t / tiers * 0.82
        bot = top + h * 0.34
        half = w * (0.28 + 0.72 * (t + 1) / tiers) / 2
        jag = rng.uniform(0.04, 0.09) * h
        d.polygon([(x, top), (x + half, bot), (x + half * 0.5, bot - jag), (x, bot),
                   (x - half * 0.5, bot - jag), (x - half, bot)], fill=body)
        if snow:
            sh = h * 0.035
            d.polygon([(x + half, bot), (x + half * 0.55, bot - jag - sh * 0.4), (x + half * 0.5, bot - jag + sh * 0.2)], fill=snow)
            d.polygon([(x - half, bot), (x - half * 0.55, bot - jag - sh * 0.4), (x - half * 0.5, bot - jag + sh * 0.2)], fill=snow)
            d.polygon([(x, top), (x + half * 0.18, top + h * 0.06), (x - half * 0.18, top + h * 0.06)], fill=snow)


def forest(img, rng, base, n, hmin, hmax, body, snow, x0=0, x1=None):
    layer = Image.new("RGBA", img.size)
    d = ImageDraw.Draw(layer)
    x1 = x1 or W * S
    xs = sorted(rng.uniform(x0, x1) for _ in range(n))
    for x in xs:
        pine(d, x, base(x) + rng.uniform(0, 8 * S), rng.uniform(hmin, hmax) * S, body, snow, rng)
    img.alpha_composite(layer)


def cabin(img, x, y):
    """A log cabin with its bottom-left corner at (x, y), lit from inside."""
    s = S
    cw, ch = 300 * s, 150 * s
    d = ImageDraw.Draw(img)
    wall, roof, snow = (58, 34, 30), (34, 26, 32), (236, 242, 252)
    # chimney, then walls and roof
    d.rectangle([x + cw * 0.7, y - ch - 120 * s, x + cw * 0.8, y - ch - 20 * s], fill=(70, 46, 44))
    d.rectangle([x, y - ch, x + cw, y], fill=wall)
    for k in range(1, 8):
        d.line([x, y - ch * k / 8, x + cw, y - ch * k / 8], fill=(44, 26, 24), width=2 * s)
    d.polygon([(x - 30 * s, y - ch + 4 * s), (x + cw / 2, y - ch - 120 * s), (x + cw + 30 * s, y - ch + 4 * s)], fill=roof)
    d.polygon([(x - 34 * s, y - ch + 6 * s), (x + cw / 2, y - ch - 126 * s), (x + cw + 34 * s, y - ch + 6 * s),
               (x + cw + 20 * s, y - ch - 10 * s), (x + cw / 2, y - ch - 108 * s), (x - 20 * s, y - ch - 10 * s)], fill=snow)
    d.rectangle([x + cw * 0.68, y - ch - 128 * s, x + cw * 0.82, y - ch - 112 * s], fill=snow)
    # windows and door, glowing
    wins = [(x + 30 * s, y - ch + 40 * s, x + 100 * s, y - ch + 100 * s),
            (x + cw - 100 * s, y - ch + 40 * s, x + cw - 30 * s, y - ch + 100 * s)]
    door = (x + cw / 2 - 30 * s, y - 100 * s, x + cw / 2 + 30 * s, y)
    for bx in wins + [door]:
        glow(img, [bx[0] - 60 * s, bx[1] - 50 * s, bx[2] + 60 * s, bx[3] + 70 * s], WARM, 40 * s, 170)
    d = ImageDraw.Draw(img)
    for bx in wins:
        d.rectangle(bx, fill=(255, 208, 128), outline=(40, 24, 22), width=5 * s)
        mx, my = (bx[0] + bx[2]) / 2, (bx[1] + bx[3]) / 2
        d.line([mx, bx[1], mx, bx[3]], fill=(40, 24, 22), width=4 * s)
        d.line([bx[0], my, bx[2], my], fill=(40, 24, 22), width=4 * s)
        d.rectangle([bx[0] - 6 * s, bx[3], bx[2] + 6 * s, bx[3] + 9 * s], fill=snow)
    d.rectangle(door, fill=(120, 54, 40), outline=(40, 24, 22), width=4 * s)
    cx, cy = (door[0] + door[2]) / 2, door[1] + 32 * s
    d.ellipse([cx - 18 * s, cy - 18 * s, cx + 18 * s, cy + 18 * s], outline=(40, 120, 60), width=8 * s)
    d.ellipse([cx - 6 * s, cy + 12 * s, cx + 6 * s, cy + 24 * s], fill=(210, 30, 40))
    # lights along the eaves
    eave = [(x - 30 * s + t * (cw / 2 + 30 * s), y - ch + 4 * s - t * 124 * s) for t in np.linspace(0, 1, 9)]
    eave += [(x + cw / 2 + t * (cw / 2 + 30 * s), y - ch - 120 * s + t * 124 * s) for t in np.linspace(0, 1, 9)[1:]]
    for i, (bx, by) in enumerate(eave):
        c = BULBS[i % len(BULBS)]
        glow(img, [bx - 16 * s, by - 6 * s, bx + 16 * s, by + 26 * s], c, 8 * s, 170)
        ImageDraw.Draw(img).ellipse([bx - 5 * s, by + 3 * s, bx + 5 * s, by + 17 * s], fill=c)
    # smoke
    rng = random.Random(7)
    smoke = Image.new("RGBA", img.size)
    sd = ImageDraw.Draw(smoke)
    for k in range(14):
        t = k / 13
        sx = x + cw * 0.75 + math.sin(t * 5) * 26 * s + t * 90 * s
        sy = y - ch - 130 * s - t * 260 * s
        r = (14 + 30 * t) * s
        sd.ellipse([sx - r, sy - r, sx + r, sy + r], fill=(190, 200, 220, int(70 * (1 - t) + rng.uniform(0, 10))))
    img.alpha_composite(smoke.filter(ImageFilter.GaussianBlur(10 * s)))


def xmas_tree(img, x, y, h, rng):
    """A decorated spruce: lights, baubles and a star."""
    layer = Image.new("RGBA", img.size)
    pine(ImageDraw.Draw(layer), x, y, h, (20, 70, 46), (232, 240, 250), rng, 0.7)
    img.alpha_composite(layer)
    for i in range(60):
        t = rng.uniform(0.12, 0.92)
        half = h * 0.7 * (0.28 + 0.72 * t) / 2 * 0.85
        bx, by = x + rng.uniform(-half, half), y - h + t * h * 0.9
        c = BULBS[i % len(BULBS)]
        glow(img, [bx - 9 * S, by - 9 * S, bx + 9 * S, by + 9 * S], c, 4 * S, 110)
        ImageDraw.Draw(img).ellipse([bx - 4 * S, by - 4 * S, bx + 4 * S, by + 4 * S], fill=(*c, 255))
    sx, sy, r = x, y - h - 6 * S, 26 * S
    glow(img, [sx - 90 * S, sy - 90 * S, sx + 90 * S, sy + 90 * S], (255, 220, 120), 30 * S, 140)
    pts = [(sx + (r if k % 2 == 0 else r * 0.42) * math.sin(k * math.pi / 5),
            sy - (r if k % 2 == 0 else r * 0.42) * math.cos(k * math.pi / 5)) for k in range(10)]
    ImageDraw.Draw(img).polygon(pts, fill=(255, 226, 120))


def snowfall(img, rng, n, rmin, rmax, blur, amin, amax):
    layer = Image.new("RGBA", img.size)
    d = ImageDraw.Draw(layer)
    for _ in range(n):
        x, y, r = rng.uniform(0, W * S), rng.uniform(0, H * S), rng.uniform(rmin, rmax) * S
        d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, rng.randint(amin, amax)))
    img.alpha_composite(layer.filter(ImageFilter.GaussianBlur(blur * S)) if blur else layer)


def scene(day=False, snow=True):
    """The night scene, or the same place on Christmas morning; snow=False leaves the air clear."""
    rng = random.Random(1225)
    sky = gradient([(0, (74, 118, 178)), (0.4, (150, 180, 214)), (0.62, (250, 206, 178)), (0.76, (255, 226, 178)), (1, (255, 236, 210))]
                   if day else
                   [(0, (5, 9, 26)), (0.45, (14, 26, 58)), (0.72, (34, 58, 96)), (1, (60, 86, 120))])
    img = Image.fromarray(sky.astype("uint8")).convert("RGBA")

    if not day:
        # stars, a few with a twinkle cross
        d = ImageDraw.Draw(img)
        for _ in range(420):
            x, y = rng.uniform(0, W * S), rng.uniform(0, H * S * 0.6)
            r = rng.choice([0.6, 0.8, 1, 1.3]) * S
            a = int(255 * rng.uniform(0.3, 0.9) * (1 - y / (H * S * 0.75)))
            d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 250, 235, a))
        for _ in range(14):
            x, y = rng.uniform(0, W * S), rng.uniform(0, H * S * 0.4)
            glow(img, [x - 10 * S, y - 10 * S, x + 10 * S, y + 10 * S], (220, 230, 255), 5 * S, 160)
            d = ImageDraw.Draw(img)
            for dx, dy in ((14, 0), (0, 14)):
                d.line([x - dx * S, y - dy * S, x + dx * S, y + dy * S], fill=(255, 255, 255, 150), width=S)

        # moon, upper right
        mx, my, mr = W * S * 0.84, H * S * 0.17, 58 * S
        glow(img, [mx - mr * 5, my - mr * 5, mx + mr * 5, my + mr * 5], (120, 150, 210), 90 * S, 90)
        glow(img, [mx - mr * 1.8, my - mr * 1.8, mx + mr * 1.8, my + mr * 1.8], (220, 230, 255), 30 * S, 120)
        moon = Image.new("RGBA", img.size)
        md = ImageDraw.Draw(moon)
        md.ellipse([mx - mr, my - mr, mx + mr, my + mr], fill=(246, 244, 232))
        for cx, cy, cr in ((-0.3, -0.2, 0.22), (0.25, 0.3, 0.16), (0.1, -0.4, 0.1), (-0.15, 0.45, 0.12)):
            md.ellipse([mx + (cx - cr) * mr, my + (cy - cr) * mr, mx + (cx + cr) * mr, my + (cy + cr) * mr], fill=(222, 222, 212))
        img.alpha_composite(moon.filter(ImageFilter.GaussianBlur(S)))
    else:
        sx, sy = W * S * 0.3, H * S * 0.68
        glow(img, [sx - 420 * S, sy - 300 * S, sx + 420 * S, sy + 300 * S], (255, 224, 150), 140 * S, 150)
        glow(img, [sx - 70 * S, sy - 70 * S, sx + 70 * S, sy + 70 * S], (255, 250, 226), 10 * S, 255)

    # mountains and hills, hazier the farther they are
    layers = [
        (0.66, 90, [(260, 1), (97, 0.35)], (166, 170, 200) if day else (52, 74, 110), None),
        (0.74, 50, [(340, 1), (120, 0.3)], (190, 192, 214) if day else (70, 92, 128), None),
    ]
    for frac, amp, freqs, tone, cap in layers:
        pts = ridge(rng, H * S * frac, amp * S, [(f * S, a) for f, a in freqs])
        layer = Image.new("RGBA", img.size)
        ld = ImageDraw.Draw(layer)
        ld.polygon([(0, H * S)] + pts + [(W * S, H * S)], fill=tone)
        if cap:
            ld.line(pts, fill=cap, width=5 * S)
        img.alpha_composite(layer)

    # far forest on a snowy rise, then the foreground snowfield
    far = ridge(rng, H * S * 0.8, 18 * S, [(300 * S, 1), (90 * S, 0.3)])
    snap = lambda x: far[min(len(far) - 1, int(x // 6))][1]
    forest(img, rng, snap, 70, 60, 120, (78, 108, 112) if day else (30, 48, 70), (240, 242, 248) if day else (150, 168, 196))
    layer = Image.new("RGBA", img.size)
    ImageDraw.Draw(layer).polygon([(0, H * S)] + far + [(W * S, H * S)], fill=(236, 232, 238) if day else (176, 192, 216))
    img.alpha_composite(layer)

    near = ridge(rng, H * S * 0.9, 16 * S, [(420 * S, 1), (150 * S, 0.25)])
    nsnap = lambda x: near[min(len(near) - 1, int(x // 6))][1]
    # side forests frame the scene and leave the middle open
    forest(img, rng, lambda x: nsnap(x) + 10 * S, 9, 210, 330, (30, 70, 60) if day else (14, 30, 40), (220, 230, 244), 0, W * S * 0.17)
    forest(img, rng, lambda x: nsnap(x) + 10 * S, 6, 230, 360, (30, 70, 60) if day else (14, 30, 40), (220, 230, 244), W * S * 0.9, W * S)

    snowfield = gradient([(0, (255, 250, 244)), (0.9, (236, 236, 246)), (1, (206, 214, 234))] if day else
                         [(0, (226, 234, 246)), (0.9, (196, 212, 234)), (1, (150, 170, 204))])
    ground = Image.fromarray(snowfield.astype("uint8")).convert("RGBA")
    mask = Image.new("L", img.size)
    ImageDraw.Draw(mask).polygon([(0, H * S)] + near + [(W * S, H * S)], fill=255)
    img.paste(ground, (0, 0), mask)
    # moonlight on the snow, cool blue shade towards the edges
    glow(img, [W * S * 0.45, H * S * 0.86, W * S * 1.05, H * S * 1.1], (255, 255, 255), 60 * S, 90)

    base = nsnap(W * S * 0.74)
    cabin(img, W * S * 0.66, base + 16 * S)
    xmas_tree(img, W * S * 0.585, base + 24 * S, 260 * S, rng)
    # footprints from the door towards the viewer
    d = ImageDraw.Draw(img)
    for k in range(9):
        t = k / 8
        fx = W * S * 0.66 + 150 * S - t * 260 * S + (12 if k % 2 else -12) * S
        fy_ = base + 30 * S + t * 80 * S
        d.ellipse([fx - 7 * S, fy_ - 4 * S, fx + 7 * S, fy_ + 4 * S], fill=(168, 186, 214))

    # falling snow: far, mid, and a few big out-of-focus flakes
    if snow:
        snowfall(img, rng, 900, 0.8, 1.6, 0, 90, 200)
        snowfall(img, rng, 260, 2, 3.4, 0.8, 120, 220)
        snowfall(img, rng, 26, 7, 14, 6, 50, 110)

    # vignette
    yy, xx = np.mgrid[0:H * S, 0:W * S].astype("float32")
    v = ((xx / (W * S) - 0.5) ** 2 * 1.2 + (yy / (H * S) - 0.45) ** 2 * 1.6)
    shade = np.clip(v * (0.3 if day else 0.9), 0, 0.5)
    arr = np.asarray(img.convert("RGB")).astype("float32") * (1 - shade[..., None])
    return Image.fromarray(arr.astype("uint8")).resize((W, H), Image.LANCZOS)


if __name__ == "__main__":
    SPLASH.parent.mkdir(parents=True, exist_ok=True)
    scene().save(SPLASH, optimize=True)
    print("wrote", SPLASH)
