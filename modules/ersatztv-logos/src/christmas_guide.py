#!/usr/bin/env python3
"""ErsatzTV's XMLTV guide for Jellyfin, with every programme's poster dressed for Christmas.

Jellyfin reads the guide from here instead of from ErsatzTV. Each programme
icon is pointed back at this server, which fetches ErsatzTV's poster, puts snow
along its top edge, a string of lights under it and a drift along the bottom,
and caches the result. A programme without a poster gets a plain Christmas card.
Channel icons pass through: the logo server already swaps them per season.
With --plain the guide passes through untouched, for the rest of the year.

    python3 christmas_guide.py PORT UPSTREAM CACHE_DIR [--plain]  # the service
    python3 christmas_guide.py --try POSTER.jpg OUT.png   # look at one poster

Needs pillow and numpy.
"""
import hashlib
import http.server
import io
import math
import random
import sys
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
from christmas import lights

W, H = 600, 900
SNOW, SHADE = (250, 252, 255), (150, 172, 205)


def snow_edge(width, depth, rng, icicles=True):
    """A lumpy band of snow about depth deep, as an L mask, with a few icicles."""
    h = int(depth * 2.6)
    xs = np.arange(width)
    edge = depth * (0.75 + 0.12 * np.sin(xs / rng.uniform(18, 26) + rng.uniform(0, 6))
                    + 0.08 * np.sin(xs / rng.uniform(6, 9) + rng.uniform(0, 6)))
    mask = (np.arange(h)[:, None] < edge[None, :]).astype("uint8") * 255
    img = Image.fromarray(mask)
    if icicles:
        d = ImageDraw.Draw(img)
        for _ in range(max(2, width // 110)):
            cx = rng.uniform(depth, width - depth)
            top, r, ln = edge[int(cx)] - 2, rng.uniform(0.12, 0.2) * depth, rng.uniform(0.6, 1.5) * depth
            d.polygon([(cx - r, top), (cx + r, top), (cx + r * 0.15, top + ln), (cx - r * 0.15, top + ln)], fill=230)
    return img.filter(ImageFilter.GaussianBlur(1.1))


def paint_snow(img, mask, pos):
    """Snow from an L mask at pos, with a cool shadow underneath."""
    shadow = Image.new("RGBA", mask.size, (*SHADE, 0))
    shadow.putalpha(mask.filter(ImageFilter.GaussianBlur(4)).point(lambda v: int(v * 0.7)))
    img.alpha_composite(shadow, (pos[0], pos[1] + 4))
    white = Image.new("RGBA", mask.size, (*SNOW, 255))
    white.putalpha(mask)
    img.alpha_composite(white, pos)
    # a faint blue underside so it reads as snow, not paint
    grad = np.linspace(0, 1, mask.height)[:, None] ** 2 * 70
    tint = Image.new("RGBA", mask.size, (*SHADE, 0))
    tint.putalpha(Image.fromarray((np.asarray(mask) / 255 * grad).astype("uint8")))
    img.alpha_composite(tint, pos)


def flakes(size, rng, n):
    layer = Image.new("RGBA", size)
    d = ImageDraw.Draw(layer)
    for _ in range(n):
        x, y, r = rng.uniform(0, size[0]), rng.uniform(0, size[1]), rng.choice([1.5, 2, 2.5, 3.5])
        d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, rng.randint(90, 190)))
    return layer.filter(ImageFilter.GaussianBlur(0.6))


def festive(poster, seed=0):
    rng = random.Random(seed)
    img = poster.convert("RGBA").resize((W, H), Image.LANCZOS)
    img.alpha_composite(flakes(img.size, rng, 70))
    paint_snow(img, snow_edge(W, 28, rng), (0, 0))
    img.alpha_composite(lights(W + 30, 22, 12, glow=28), (-15, 22))
    drift = snow_edge(W, 26, rng, icicles=False).transpose(Image.FLIP_TOP_BOTTOM)
    paint_snow(img, drift, (0, H - drift.height))
    return img.convert("RGB")


def card():
    """For a programme with no poster: a night sky, snow and lights."""
    rng = random.Random(25)
    top, bottom = np.array([10, 22, 48]), np.array([22, 58, 52])
    sky = (top + (bottom - top) * np.linspace(0, 1, H)[:, None])[:, None, :].repeat(W, axis=1)
    img = Image.fromarray(sky.astype("uint8")).convert("RGBA")
    d = ImageDraw.Draw(img)
    for _ in range(120):
        x, y, r = rng.uniform(0, W), rng.uniform(0, H * 0.7), rng.choice([0.8, 1, 1.4])
        d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 250, 235, rng.randint(90, 220)))
    # a little tree in the middle
    cx, base = W / 2, H * 0.8
    for t in range(5):
        top_y = base - 420 + t * 70
        half = 60 + t * 42
        d.polygon([(cx, top_y), (cx + half, top_y + 150), (cx - half, top_y + 150)], fill=(24, 84, 52))
    d.rectangle([cx - 18, base - 0, cx + 18, base + 40], fill=(90, 56, 40))
    r = 26
    d.polygon([(cx + (r if k % 2 == 0 else r * 0.42) * math.sin(k * math.pi / 5),
                base - 440 - (r if k % 2 == 0 else r * 0.42) * math.cos(k * math.pi / 5)) for k in range(10)],
              fill=(255, 220, 110))
    bulbs = [(255, 70, 70), (255, 214, 64), (80, 200, 255), (110, 220, 110), (255, 140, 220)]
    for i in range(30):
        t = rng.uniform(0.1, 0.95)
        y = base - 420 + t * 420
        x = cx + rng.uniform(-1, 1) * (40 + t * 190) * 0.75
        d.ellipse([x - 7, y - 7, x + 7, y + 7], fill=bulbs[i % 5])
    paint_snow(img, snow_edge(W, 110, rng, icicles=False).transpose(Image.FLIP_TOP_BOTTOM), (0, H - 286))
    img.alpha_composite(flakes(img.size, rng, 160))
    img.alpha_composite(lights(W + 30, 30, 13), (-15, -4))
    return img.convert("RGB")


def jpeg(img):
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=88)
    return buf.getvalue()


def serve(port, upstream, cache, plain_guide=False):
    cache.mkdir(parents=True, exist_ok=True)
    plain = jpeg(card())

    class Handler(http.server.BaseHTTPRequestHandler):
        def reply(self, body, kind):
            self.send_response(200)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            url = urllib.parse.urlsplit(self.path)
            try:
                if url.path == "/xmltv.xml":
                    self.reply(self.guide(), "application/xml")
                elif url.path == "/art":
                    self.reply(self.art(urllib.parse.parse_qs(url.query)["u"][0]), "image/jpeg")
                elif url.path == "/card.jpg":
                    self.reply(plain, "image/jpeg")
                else:
                    self.send_error(404)
            except (OSError, ValueError, KeyError, ET.ParseError) as e:  # an upstream hiccup is a 502, not a dead server
                self.send_error(502, str(e))

        def guide(self):
            with urllib.request.urlopen(upstream + "/iptv/xmltv.xml", timeout=60) as r:
                if plain_guide:
                    return r.read()
                root = ET.parse(r).getroot()
            me = f"http://127.0.0.1:{port}"
            for p in root.iter("programme"):
                icon = p.find("icon")
                if icon is None:
                    ET.SubElement(p, "icon", src=f"{me}/card.jpg")
                else:
                    icon.set("src", f"{me}/art?" + urllib.parse.urlencode({"u": icon.get("src")}))
            return b'<?xml version="1.0" encoding="utf-8"?>\n' + ET.tostring(root, encoding="utf-8")

        def art(self, src):
            if urllib.parse.urlsplit(src).netloc != urllib.parse.urlsplit(upstream).netloc:
                raise ValueError("not an ErsatzTV image")
            key = hashlib.sha1(src.encode()).hexdigest()
            hit = cache / f"{key}.jpg"
            if not hit.exists():
                with urllib.request.urlopen(src, timeout=30) as r:
                    poster = Image.open(io.BytesIO(r.read()))
                tmp = hit.with_suffix(".tmp")
                tmp.write_bytes(jpeg(festive(poster, int(key[:8], 16))))
                tmp.replace(hit)
            return hit.read_bytes()

        def log_message(self, *a):
            pass

    http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


if __name__ == "__main__":
    if sys.argv[1] == "--try":
        src = Path(sys.argv[2])
        (card() if src.name == "card" else festive(Image.open(src))).save(sys.argv[3])
    else:
        serve(int(sys.argv[1]), sys.argv[2].rstrip("/"), Path(sys.argv[3]), "--plain" in sys.argv[4:])
