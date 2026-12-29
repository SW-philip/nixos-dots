#!/usr/bin/env python3
"""A dusk-sky backdrop for Jellyfin's splash screen, matching assets/jellyfin/dusk.css.

A quiet scene rather than a poster: the Roku app lays its rows over the splash
(and can use it as the home background), so the middle stays dark and empty and
the warmth sits low on the horizon.

    nix-shell -p "python3.withPackages (ps: [ ps.pillow ps.numpy ])" --run \\
      "python3 src/dusk-splash.py"  # from modules/ersatztv-logos

Writes ../../assets/jellyfin/splash-dusk.png. Colours are the dusk palette keys
(a snapshot of olive-plum), the same block as dusk.css.
"""
import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent.parent
SPLASH = HERE.parent.parent / "assets/jellyfin/splash-dusk.png"
W, H = 1920, 1080
S = 2  # supersampling

# dusk palette (olive-plum), as RGB
NIGHT = (0x20, 0x24, 0x0f)
MURK = (0x28, 0x2d, 0x17)
DUSK = (0x2e, 0x33, 0x1b)
SUN = (0xe0, 0x9d, 0xf5)
STAR = (0xf6, 0xc1, 0x6b)
METEOR = (0xfe, 0x9a, 0x9d)
MOON = (0x65, 0xd2, 0xd2)
LIGHT = (0xed, 0xf0, 0xe7)
STARCOLORS = [LIGHT, STAR, SUN, MOON, LIGHT]


def gradient(stops):
    """Vertical gradient through (position, rgb) stops, full size."""
    ys = np.linspace(0, 1, H * S)
    pos = [p for p, _ in stops]
    rgb = np.stack([np.interp(ys, pos, [c[i] for _, c in stops]) for i in range(3)], axis=1)
    return np.repeat(rgb[:, None, :], W * S, axis=1).astype(np.uint8)


def glow(img, box, color, blur, alpha=255):
    layer = Image.new("RGBA", img.size)
    ImageDraw.Draw(layer).ellipse(box, fill=(*color, alpha))
    img.alpha_composite(layer.filter(ImageFilter.GaussianBlur(blur)))


def main():
    sky = Image.fromarray(gradient([(0.0, NIGHT), (0.55, MURK), (1.0, DUSK)]), "RGB").convert("RGBA")

    # a warm glow sitting just below the horizon line, low and wide
    glow(sky, (-W * S * 0.3, H * S * 0.92, W * S * 1.3, H * S * 1.4), STAR, 240 * S, 70)
    glow(sky, (W * S * 0.2, H * S * 1.0, W * S * 1.1, H * S * 1.45), METEOR, 300 * S, 40)

    # a still scatter of stars: denser and brighter up high, thinning toward the glow
    rng = random.Random(20)
    stars = Image.new("RGBA", sky.size)
    d = ImageDraw.Draw(stars)
    for _ in range(320):
        x = rng.uniform(0, W * S)
        y = rng.uniform(0, H * S * 0.82) ** 1.0
        r = rng.uniform(0.6, 2.4) * S
        a = int(rng.uniform(70, 235) * (1 - y / (H * S)))
        c = rng.choice(STARCOLORS)
        d.ellipse((x - r, y - r, x + r, y + r), fill=(*c, a))
    stars = stars.filter(ImageFilter.GaussianBlur(0.4 * S))
    sky.alpha_composite(stars)

    sky.convert("RGB").resize((W, H), Image.LANCZOS).save(SPLASH)
    print("wrote", SPLASH)


if __name__ == "__main__":
    main()
