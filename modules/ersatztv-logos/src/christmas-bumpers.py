#!/usr/bin/env python3
"""The Christmas Eve and Christmas Day bumpers for channels 1 and 21.

12-second clips: the splash's cabin by night for Eve, the same place at sunrise
for the day, with falling snow, Santa's sleigh and a music-box carol (public domain).

    nix-shell -p ffmpeg "python3.withPackages (ps: [ ps.pillow ps.numpy ])" --run \\
      "python3 src/christmas-bumpers.py <fonts-dir> <emoji.ttf> <out-dir> [pool...]"

Writes <out-dir>/<pool>/<title>.mp4; the pools are clip folders in ersatztv-lineup.json.
"""
import importlib.util
import math
import random
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

spec = importlib.util.spec_from_file_location("splash", Path(__file__).with_name("christmas-splash.py"))
splash = importlib.util.module_from_spec(spec)
spec.loader.exec_module(splash)


def glow(img, box, color, blur, alpha=255):
    """splash.glow without its dark fringe, which shows against a morning sky."""
    mask = Image.new("L", img.size)
    ImageDraw.Draw(mask).ellipse(box, fill=alpha)
    layer = Image.new("RGBA", img.size, (*color, 0))
    layer.putalpha(mask.filter(ImageFilter.GaussianBlur(blur)))
    img.alpha_composite(layer)


splash.glow = glow

W, H, FPS, SECS = 1920, 1080, 30, 12
RATE = 48000
KIDS, GROWN = "MountainsofChristmas-Bold.ttf", "Limelight-Regular.ttf"

# note name + octave : beats
SILENT = "G4:1.5 A4:.5 G4:1 E4:3 G4:1.5 A4:.5 G4:1 E4:3 D5:2 D5:1 B4:3 C5:2 C5:1 G4:3"
JINGLE = "E5:1 E5:1 E5:2 E5:1 E5:1 E5:2 E5:1 G5:1 C5:1.5 D5:.5 E5:4 F5:1 F5:1 F5:1.5 F5:.5 F5:1 E5:1 E5:1 E5:.5 E5:.5 G5:1 G5:1 F5:1 D5:1 C5:4"
DECK = "G5:1.5 F5:.5 E5:1 D5:1 C5:1 D5:1 E5:1 C5:1 D5:.5 E5:.5 F5:.5 D5:.5 E5:1.5 D5:.5 C5:1 B4:1 C5:4"
WISH = "G4:1 C5:1 C5:.5 D5:.5 C5:.5 B4:.5 A4:1 A4:1 A4:1 D5:1 D5:.5 E5:.5 D5:.5 C5:.5 B4:1 G4:1 G4:1 E5:1 E5:.5 F5:.5 E5:.5 D5:.5 C5:1 A4:1 G4:.5 G4:.5 A4:1 D5:1 B4:1 C5:3"

POOLS = {
    "kids/xmas-eve": (False, KIDS, [
        ("Santa Is On His Way", ["Santa is", "on his way!"], SILENT),
        ("Cookies and Milk", ["Don't forget the", "cookies and milk!"], JINGLE),
        ("One More Sleep", ["Only one more sleep", "until Christmas!"], WISH)]),
    "kids/xmas-day": (True, KIDS, [
        ("Merry Christmas", ["Merry", "Christmas!"], JINGLE),
        ("Santa Was Here", ["Ho ho ho!", "Santa was here!"], DECK),
        ("Happy Christmas Morning", ["It's", "Christmas Day!"], WISH)]),
    "adults/xmas-eve": (False, GROWN, [
        ("Christmas Eve", ["Merry", "Christmas Eve"], SILENT),
        ("Not a Creature Was Stirring", ["Not a creature", "was stirring"], SILENT),
        ("All Is Calm", ["All is calm,", "all is bright"], SILENT)]),
    "adults/xmas-day": (True, GROWN, [
        ("Merry Christmas", ["Merry", "Christmas"], DECK),
        ("Peace on Earth", ["Peace on earth,", "good will to all"], SILENT),
        ("Tis the Season", ["'Tis the season", "to be jolly"], DECK)]),
}


def music(notes, path):
    """The tune as a music box, stretched to end just before the clip does."""
    seq = [(n.split(":")[0], float(n.split(":")[1])) for n in notes.split()]
    beat = (SECS - 2.2) / sum(b for _, b in seq)
    out = np.zeros(RATE * SECS)
    at = 0.5
    for name, beats in seq:
        semis = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}[name[0]] + 12 * int(name[1])
        f = 440 * 2 ** ((semis - 57) / 12)
        t = np.arange(int(RATE * 1.6)) / RATE
        for mult, amp, decay in ((1, .5, 2.6), (2, .3, 3.6), (4, .12, 6), (.5, .22, 2.2)):
            i = int(at * RATE)
            tone = amp * np.sin(2 * math.pi * f * mult * t) * np.exp(-t * decay) * np.minimum(1, t / .004)
            out[i:i + len(tone)] += tone[:len(out) - i]
        at += beats * beat
    echo = np.zeros_like(out)
    d = int(.19 * RATE)
    echo[d:] = out[:-d] * .28
    out = out + echo
    out *= np.minimum(1, (SECS - np.arange(len(out)) / RATE) / .8) * .32 / np.abs(out).max()
    pcm = (np.stack([out, out], 1) * 32767).astype("<i2")
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())


def sleigh(emoji, tone):
    """Reindeer and sleigh in one glowing colour, heading left."""
    img = Image.new("RGBA", (620, 170))
    deer = Image.new("RGBA", (150, 150))
    ImageDraw.Draw(deer).text((5, 5), "\N{DEER}", font=ImageFont.truetype(emoji, 109), embedded_color=True)
    deer = deer.crop(deer.getbbox()).resize((84, 84), Image.LANCZOS)
    dark = Image.new("RGBA", deer.size, (*tone, 255))
    for k in range(4):
        img.paste(dark, (6 + k * 98, 52 - k * 5), deer.getchannel("A"))
    d = ImageDraw.Draw(img)
    d.line([(50, 92), (440, 84)], fill=(*tone, 255), width=3)
    d.polygon([(436, 66), (452, 104), (556, 108), (584, 40), (560, 50), (540, 76), (470, 78), (452, 60)], fill=tone)
    d.line([(436, 126), (580, 126)], fill=tone, width=6)
    d.arc([416, 96, 456, 128], 90, 260, fill=tone, width=6)
    for x in (474, 540):
        d.line([(x, 104), (x, 126)], fill=tone, width=5)
    d.ellipse([474, 38, 520, 88], fill=tone)
    d.ellipse([482, 14, 510, 44], fill=tone)
    d.polygon([(480, 24), (512, 24), (528, 6)], fill=tone)
    d.ellipse([522, 0, 534, 12], fill=tone)
    d.ellipse([518, 22, 572, 80], fill=tone)
    halo = Image.new("RGBA", (img.width + 80, img.height + 80), (*tone, 0))
    halo.paste((*tone, 255), (40, 40), img.getchannel("A"))
    soft = halo.getchannel("A").filter(ImageFilter.GaussianBlur(14)).point(lambda v: int(v * .7))
    out = Image.new("RGBA", halo.size, (*tone, 0))
    out.putalpha(soft)
    out.alpha_composite(halo)
    return out


def card(fonts, face, lines, day):
    """The greeting on a clear layer, centred in the open sky."""
    size = 150 if face == KIDS else 118
    font = ImageFont.truetype(str(fonts / face), size)
    fill, edge = ((190, 24, 44), (255, 250, 240)) if day else ((255, 246, 224), (120, 16, 34))
    if face == GROWN:
        fill, edge = ((122, 20, 34), (255, 244, 220)) if day else ((240, 200, 104), (40, 12, 24))
    def write(d, stroke, ink, outline):
        for i, s in enumerate(lines):
            d.text((W / 2, 230 + i * size * 1.12), s, font=font, anchor="mm", stroke_width=stroke, fill=ink, stroke_fill=outline)

    halo = Image.new("L", (W, H))
    write(ImageDraw.Draw(halo), 16, 255, 255)
    img = Image.new("RGBA", (W, H), (*edge, 0))
    img.putalpha(halo.filter(ImageFilter.GaussianBlur(18)))
    text = Image.new("RGBA", (W, H), (*edge, 0))
    write(ImageDraw.Draw(text), 9, fill, edge)
    img.alpha_composite(text)
    return img


def ease(x):
    x = min(1, max(0, x))
    return x * x * (3 - 2 * x)


def render(base, words, team, tune, out, seed):
    rng = random.Random(seed)
    # whole falls per clip, so the last frame's snow meets the first's
    flakes = [(rng.uniform(0, W), rng.uniform(0, H), r, rng.choice(laps), rng.uniform(8, 30), rng.uniform(0, 6.3), a)
              for n, r, laps, a in ((260, 2, (1,), 170), (120, 3, (1, 2), 210), (26, 6, (2, 3), 120)) for _ in range(n)]
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / "a.wav"
        music(tune, wav)
        ff = subprocess.Popen(
            ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
             "-i", str(wav), "-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p",
             "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-vf", "scale=out_color_matrix=bt709",
             "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-t", str(SECS), str(out)], stdin=subprocess.PIPE)
        for n in range(FPS * SECS):
            t = n / FPS
            img = base.copy()
            if team:
                p = (t - 1) / (SECS - 2.5)
                if 0 < p < 1:
                    img.paste(team, (int(W - p * (W + team.width)), int(500 - 70 * math.sin(p * math.pi))), team)
            a = ease((t - .6) / 1.2)
            if a:
                layer = words if a == 1 else Image.merge("RGBA", (*words.split()[:3], words.getchannel("A").point(lambda v, k=a: int(v * k))))
                img.alpha_composite(layer)
            snow = Image.new("L", (W, H))
            d = ImageDraw.Draw(snow)
            for x, y, r, laps, sway, ph, al in flakes:
                fx = (x + sway * math.sin(2 * math.pi * t / SECS * laps + ph)) % W
                fy = (y + (H + 20) * laps * t / SECS) % (H + 20) - 10
                d.ellipse([fx - r, fy - r, fx + r, fy + r], fill=al)
            img.paste((255, 255, 255), (0, 0), snow)
            fade = ease(t / .6) * ease((SECS - t) / .8)
            rgb = img.convert("RGB")
            ff.stdin.write((rgb if fade == 1 else rgb.point(lambda v, k=fade: int(v * k))).tobytes())
        ff.stdin.close()
        if ff.wait():
            sys.exit(f"ffmpeg failed on {out}")


if __name__ == "__main__":
    fonts, emoji, dest, *only = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3]), *sys.argv[4:]
    scenes = {}
    for pool, (day, face, clips) in POOLS.items():
        if only and pool not in only:
            continue
        if day not in scenes:
            scenes[day] = splash.scene(day=day, snow=False).convert("RGBA")
        (dest / pool).mkdir(parents=True, exist_ok=True)
        for i, (title, lines, tune) in enumerate(clips):
            team = None if day else sleigh(emoji, (255, 226, 158))
            render(scenes[day], card(fonts, face, lines, day), team, tune, dest / pool / f"{title}.mp4", i)
            print("wrote", pool, title, flush=True)
