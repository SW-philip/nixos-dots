#!/usr/bin/env python3
"""Images for the Christmas theme of our Jellyfin Roku build (roku-jellyfin.sh).

    nix-shell -p "python3.withPackages (ps: [ ps.pillow ps.numpy ps.fonttools ps.brotli ])" --run \\
      "python3 scripts/roku-christmas-art.py"

Writes assets/jellyfin-roku/christmas/images/: the splash screens and channel
icons that replace upstream's, and christmas/ for the backdrop and guide. The
Jellyfin logo is lifted from upstream's channel poster, so run
`roku-jellyfin.sh build` once first to fetch the checkout. The *.9.png are
Roku 9-patches: a 1 px frame whose black runs mark the part that stretches.
"""
import re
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
CSS = (REPO / "assets/jellyfin/christmas.css").read_text()
FONT = REPO / "assets/jellyfin/mountains-of-christmas-700.woff2"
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


# ---- the web theme (assets/jellyfin/christmas.css), drawn as pictures ----

def css_var(name):
    h = re.search(rf"--{name}:\s*#([0-9a-fA-F]{{6}})", CSS).group(1)
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def css_block(selector):
    return re.search(re.escape(selector) + r" \{(.*?)\n\}", CSS, re.DOTALL).group(1)


def parse_color(c):
    if c == "transparent":
        return (0, 0, 0, 0)
    if c.startswith("var("):
        return (*css_var(c[6:-1]), 1)
    nums = [float(v) for v in re.findall(r"[\d.]+", c)]
    return (*nums[:3], nums[3] if len(nums) > 3 else 1)


def radial(w, h, layer):
    """One CSS radial-gradient() over a w x h box, as an RGBA float array."""
    head, *stops = [p.strip() for p in re.split(r",(?![^()]*\))", layer)]
    shape, *size, _, x, y = head.split()
    cx = float(x[:-1]) / 100 * w if x.endswith("%") else float(x[:-2])
    cy = float(y[:-1]) / 100 * h if y.endswith("%") else float(y[:-2])
    yy, xx = np.mgrid[0:h, 0:w].astype(float)
    if shape == "circle":
        radius = float(size[0][:-2])
        d = np.hypot(xx - cx, yy - cy)
        pos = lambda s: float(s[:-2]) if s.endswith("px") else float(s[:-1]) / 100 * radius
    else:
        rx, ry = (float(v[:-1]) / 100 * n for v, n in zip(size, (w, h)))
        d = np.hypot((xx - cx) / rx, (yy - cy) / ry)
        pos = lambda s: float(s[:-1]) / 100 if s.endswith("%") else 0.0
    pts = []
    for s in stops:
        c, _, at = s.rpartition(" ") if s.split()[-1][0].isdigit() else (s, "", "0")
        pts.append((parse_color(c.strip()), pos(at) if at != "0" else 0.0))
    out = np.zeros((h, w, 4))
    xs = [p for _, p in pts]
    for ch in range(4):
        # transparent is the next stop's colour at no alpha, as browsers premultiply
        vals = [c[ch] if (ch == 3 or c[3]) else pts[min(i + 1, len(pts) - 1)][0][ch]
                for i, (c, _) in enumerate(pts)]
        out[..., ch] = np.interp(d, xs, vals, right=0 if ch == 3 else vals[-1])
    return out


def over(dst, src):
    a = src[..., 3:4]
    dst[..., :3] = src[..., :3] * a + dst[..., :3] * (1 - a)


def tree(w, h):
    """.homeSectionsContainer's glow tree: star, bokeh lights, widening mist."""
    layers = re.split(r",\s*\n\s*(?=radial-gradient)", css_block(".homeSectionsContainer").split("background:", 1)[1].split(";")[0].strip())
    img = np.zeros((h, w, 4))
    for layer in reversed(layers):  # CSS lists the top layer first
        src = radial(w, h, layer[len("radial-gradient("):-1])
        a = src[..., 3:4]
        img[..., :3] = src[..., :3] * a + img[..., :3] * (1 - a)
        img[..., 3:4] = a + img[..., 3:4] * (1 - a)
    return img


BAR = 150  # the red bar baked into the background; overhang text sits at y 54-118


def app_background():
    """Behind every screen, as the web's: the night sky with snow, the red top
    bar with its lights and snow line, and the glow tree on the home screen's
    side of it. Screens draw over it, so nothing it shows can hide content."""
    w, h = 1920, 1080
    t = np.linspace(0, 1, h)[:, None, None]
    top, mid, low = (np.array(css_var(n), float) for n in ("night-top", "night-mid", "night-low"))
    sky = np.where(t < .55, top + (mid - top) * t / .55, mid + (low - mid) * (t - .55) / .45)
    img = np.repeat(sky, w, axis=1)
    snow = np.array(css_var("snow"), float)
    for m in re.finditer(r"radial-gradient\(([\d.]+)px [\d.]+px at ([\d.]+)% ([\d.]+)%.*?/ (\d+)px", css_block(".backgroundContainer")):
        size, fx, fy, tile = float(m[1]), float(m[2]) / 100, float(m[3]) / 100, int(m[4])
        for ty in range(0, h, tile):
            for tx in range(0, w, tile):
                cx, cy = tx + fx * tile, ty + fy * tile
                y0, y1, x0, x1 = int(cy - 3), int(cy + 4), int(cx - 3), int(cx + 4)
                if y0 < 0 or x0 < 0 or y1 > h or x1 > w:
                    continue
                yy, xx = np.mgrid[y0:y1, x0:x1]
                a = np.clip(size / 2 + .5 - np.hypot(xx - cx, yy - cy), 0, 1)[..., None]
                img[y0:y1, x0:x1] = snow * a + img[y0:y1, x0:x1] * (1 - a)
    over(img[BAR:], tree(w, h - BAR) * [1, 1, 1, 1])
    dark, red = np.array(css_var("red-dark"), float), np.array(css_var("red"), float)
    img[:BAR] = (dark + (red - dark) * np.linspace(0, 1, BAR)[:, None, None]).repeat(w, axis=1)
    glow = np.linspace(.2, 0, 12)[:, None, None]
    img[BAR:BAR + 12] = snow * glow + img[BAR:BAR + 12] * (1 - glow)
    img[BAR - 5:BAR] = snow
    out = Image.fromarray(np.clip(img, 0, 255).astype("uint8")).convert("RGBA")
    out.alpha_composite(lights(1960, 12, 9), (-20, BAR - 46))
    return out.convert("RGB")


# Roku scales an FHD layout to an HD screen but draws a 9-patch's borders at
# their own pixel size, so each ring comes in a 2/3 size for HD screens too.
# HomeItem places them by the FHD margins (29 and 34 px), which scale with it.

def ringed(pad, ring, bands, radius, halo, s):
    """A 9-patch of rings (outermost first) round a hole, with a soft halo
    (colour, alpha, grow, blur, drop) behind them; s = 1 for FHD, 2/3 for HD."""
    pad, ring, radius = round(pad * s), round(ring * s), radius * s
    n = 40 + 2 * (pad + ring)
    color, alpha, grow, blur, drop = halo
    g = round(grow * s)
    shape = Image.new("L", (n, n))
    ImageDraw.Draw(shape).rectangle([pad - g, pad - g + round(drop * s), n - pad - 1 + g, n - pad - 1 + g + round(drop * s)], fill=alpha)
    body = Image.new("RGBA", (n, n), (*color, 0))
    body.putalpha(shape.filter(ImageFilter.GaussianBlur(blur * s)))
    d = ImageDraw.Draw(body)
    for inset, name in bands:
        i = round(inset * s)
        d.rounded_rectangle([pad + i, pad + i, n - pad - 1 - i, n - pad - 1 - i],
                            radius=max(1, radius - i), fill=(*css_var(name), 255))
    d.rectangle([pad + ring, pad + ring, n - pad - ring - 1, n - pad - ring - 1], fill=(0, 0, 0, 0))
    return nine_patch(body, pad + ring + round(radius) + 2)


def frame(s=1):
    """A home tile's ribbon frame (pine, a gold thread, red) and its drop
    shadow; drawn behind the poster, so only the ring shows."""
    return ringed(22, 7, ((0, "red-bright"), (3, "gold"), (4, "pine")), 8, ((0, 0, 0), 140, 0, 8, 6), s)


def peppermint(s=1):
    """The selected tile: cream and red rings and a gold glow, as the web's."""
    return ringed(26, 8, ((0, "red-bright"), (2, "cream"), (4, "red-bright"), (6, "cream")), 10,
                  (css_var("gold"), 150, 4, 10, 0), s)


def title_font():
    """The web's title face as a TTF (Roku reads TrueType, not WOFF2)."""
    from fontTools.ttLib import TTFont
    font = TTFont(FONT)
    font.flavor = None
    font.save(OUT / "title.ttf")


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
    title_font()
    for name, im in (("frame.9.png", frame()), ("frame-hd.9.png", frame(2 / 3)),
                     ("peppermint.9.png", peppermint()), ("peppermint-hd.9.png", peppermint(2 / 3)), ("cell.9.png", cell()), ("timebar.9.png", time_bar()), ("nowbar.9.png", now_bar()),
                     ("drift.png", drift())):
        im.save(OUT / name, optimize=True)
    print("wrote", IMAGES)


if __name__ == "__main__":
    main()
