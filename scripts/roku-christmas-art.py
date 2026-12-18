#!/usr/bin/env python3
"""Images for the Christmas theme of our Jellyfin Roku build (roku-jellyfin.sh).

    nix-shell -p "python3.withPackages (ps: [ ps.pillow ps.numpy ])" --run \\
      "python3 scripts/roku-christmas-art.py"

Writes assets/jellyfin-roku/christmas/images/: the splash screens and channel
icons that replace upstream's, and christmas/ for the backdrop and guide. The
Jellyfin logo is lifted from upstream's channel poster, so run
`roku-jellyfin.sh build` once first to fetch the checkout. The *.9.png are
Roku 9-patches: a 1 px frame whose black runs mark the part that stretches.
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "modules/ersatztv-logos/src"))
from christmas import lights  # the same bulbs as the channel logos

IMAGES = REPO / "assets/jellyfin-roku/christmas/images"
OUT = IMAGES / "christmas"
UPSTREAM = Path.home() / ".cache/roku-jellyfin/jellyfin-roku/images"
SPLASH = REPO / "assets/jellyfin/splash-christmas.png"
GREEN, RED, GOLD, SNOW = (20, 64, 42), (170, 26, 40), (255, 214, 64), (238, 244, 252)


def nine_patch(body, corner):
    """Frame body (RGBA) for Roku: everything but `corner` px at each edge stretches."""
    w, h = body.size
    out = Image.new("RGBA", (w + 2, h + 2))
    out.paste(body, (1, 1))
    d = ImageDraw.Draw(out)
    d.line([1 + corner, 0, w - corner, 0], fill=(0, 0, 0, 255))
    d.line([0, 1 + corner, 0, h - corner], fill=(0, 0, 0, 255))
    return out


def background():
    """The splash scene, dimmed so guide text reads over it, with lights under the app's header."""
    img = Image.open(SPLASH).convert("RGB").resize((1920, 1080))
    img = ImageEnhance.Brightness(img).enhance(0.55).filter(ImageFilter.GaussianBlur(1.5)).convert("RGBA")
    img.alpha_composite(lights(1960, 30, 14), (-20, 140))
    return img.convert("RGB")


def app_background():
    """Behind every screen: darker than the guide's so posters and text stand out,
    with the lights just under the header (it ends near y=120, home rows start at 180)."""
    img = Image.open(SPLASH).convert("RGB").resize((1920, 1080))
    img = ImageEnhance.Brightness(img).enhance(0.42).filter(ImageFilter.GaussianBlur(2.5)).convert("RGBA")
    img.alpha_composite(lights(1960, 18, 10), (-20, 112))
    return img.convert("RGB")


def logo():
    """The Jellyfin logo off upstream's poster, with its flat background keyed out."""
    src = np.asarray(Image.open(UPSTREAM / "channel-poster_fhd.png").convert("RGB")).astype(float)
    bg = src[2, 2]
    a = np.clip((np.abs(src - bg).max(axis=2) - 6) / 150, 0, 1)  # ignore the faint noise in its flat background
    fg = (src - bg * (1 - a[..., None])) / np.maximum(a[..., None], 1e-3)
    rgba = np.dstack([np.clip(fg, 0, 255), a * 255]).astype("uint8")
    img = Image.fromarray(rgba, "RGBA")
    return img.crop(img.getbbox())


def fit(img, size):
    """Scale to cover size, cropping the overflow evenly."""
    w, h = size
    s = max(w / img.width, h / img.height)
    img = img.resize((round(img.width * s), round(img.height * s)), Image.LANCZOS)
    x, y = (img.width - w) // 2, (img.height - h) // 2
    return img.crop((x, y, x + w, y + h))


def with_logo(scene, width, y):
    mark = logo()
    mark = mark.resize((width, round(mark.height * width / mark.width)), Image.LANCZOS)
    pad = width // 10  # room for the glow to fade out, or it stops dead at the logo's box
    halo = Image.new("L", (mark.width + 2 * pad, mark.height + 2 * pad))
    halo.paste(mark.getchannel("A"), (pad, pad))
    glow = Image.new("RGBA", halo.size, (*SNOW, 0))
    glow.putalpha(halo.filter(ImageFilter.GaussianBlur(width / 40)).point(lambda v: v * 0.6))
    out = scene.convert("RGBA")
    pos = ((out.width - mark.width) // 2, y)
    out.alpha_composite(glow, (pos[0] - pad, pos[1] - pad))
    out.alpha_composite(mark, pos)
    return out.convert("RGB")


def splash():
    return with_logo(Image.open(SPLASH).convert("RGB").resize((1920, 1080)), 760, 300)


def channel_poster():
    """540x405: the tree and cabin, the logo in the sky, the lights along the top."""
    scene = Image.open(SPLASH).convert("RGB").resize((1920, 1080)).crop((660, 270, 1740, 1080))
    scene = scene.resize((540, 405), Image.LANCZOS).convert("RGBA")
    scene.alpha_composite(lights(580, 10, 7), (-20, 4))
    return with_logo(scene, 360, 70)


def cell():
    body = Image.new("RGBA", (40, 40), (*GREEN, 205))
    d = ImageDraw.Draw(body)
    d.rectangle([0, 0, 39, 39], outline=(*RED, 255), width=2)
    d.line([2, 2, 37, 2], fill=(255, 255, 255, 40))
    return nine_patch(body, 6)


def time_bar():
    body = Image.new("RGBA", (40, 40), (92, 10, 20, 235))
    ImageDraw.Draw(body).rectangle([0, 34, 39, 39], fill=(*SNOW, 255))
    return nine_patch(body, 8)


def now_bar():
    return nine_patch(Image.new("RGBA", (6, 20), (*GOLD, 255)), 1)


def drift():
    """Snow along the bottom of the grid (TimeGrid's overlay is bottom-aligned)."""
    w, h = 1920, 60
    xs = np.arange(w)
    top = h * (0.45 + 0.18 * np.sin(xs / 130) + 0.08 * np.sin(xs / 37 + 1))
    a = (np.arange(h)[:, None] > top[None, :]).astype("uint8") * 255
    mask = Image.fromarray(a).filter(ImageFilter.GaussianBlur(1.2))
    img = Image.new("RGBA", (w, h), (*SNOW, 255))
    img.putalpha(mask)
    return img


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    background().save(OUT / "guide-bg.jpg", quality=88)
    app_background().save(OUT / "app-bg.jpg", quality=88)
    big = splash()
    for res, size in (("fhd", (1920, 1080)), ("hd", (1280, 720)), ("sd", (720, 480))):
        fit(big, size).save(IMAGES / f"splash-screen_{res}.png", optimize=True)
    poster = channel_poster()
    for res, size in (("fhd", (540, 405)), ("hd", (290, 218)), ("sd", (246, 140))):
        fit(poster, size).save(IMAGES / f"channel-poster_{res}_dev.png", optimize=True)
    for name, im in (("cell.9.png", cell()), ("timebar.9.png", time_bar()), ("nowbar.9.png", now_bar()),
                     ("drift.png", drift())):
        im.save(OUT / name, optimize=True)
    print("wrote", IMAGES)


if __name__ == "__main__":
    main()
