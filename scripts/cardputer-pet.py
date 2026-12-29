#!/usr/bin/env python3
"""Make the Cardputer pet's /pet folder from eggclock's animals.

Usage: cardputer-pet.py <out dir> <NotoColorEmoji.ttf>

Needs Pillow. The animals' names and lines go on the card, not into the firmware.
"""
import colorsys
import importlib.util
import pathlib
import sys

from PIL import Image, ImageDraw, ImageFont

SIZE = 96
FONT_SIZE = 109  # the only size Noto Color Emoji has


def load_eggclock():
    path = pathlib.Path(__file__).resolve().parent.parent / "home/waybar/scripts/eggclock.py"
    spec = importlib.util.spec_from_file_location("eggclock", path)
    module = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return module


def file_id(emoji):
    return "-".join(f"{ord(c):x}" for c in emoji if c != "\ufe0f")


def color(picture):
    """The picture's main colour as rrggbb, at full brightness so the LED shows it."""
    bins = [[0.0, 0.0, 0.0] for _ in range(12)]  # weight, weighted hue, weighted saturation
    data = picture.convert("RGBA").tobytes()
    for i in range(0, len(data), 4):
        r, g, b, a = data[i:i + 4]
        h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
        if a < 128 or s < 0.25 or v < 0.2:  # outlines, whites and greys
            continue
        turn = (h * 12 + 0.5) % 12  # half a bin round, so that reds don't split in two
        slot = bins[int(turn)]
        slot[0] += s * v
        slot[1] += s * v * turn
        slot[2] += s * v * s
    weight, turns, saturation = max(bins)
    if not weight:
        return "ffffff"
    hue = ((turns / weight - 0.5) / 12) % 1
    saturation = 1.0 if saturation / weight > 0.5 else saturation / weight
    # an LED's light is linear, a screen's is not: without this a lime shows as yellow
    return "".join(f"{round(c ** 1.6 * 255):02x}" for c in colorsys.hsv_to_rgb(hue, saturation, 1.0))


def draw(font, emoji, path):
    canvas = Image.new("RGBA", (300, 200))
    ImageDraw.Draw(canvas).text((20, 20), emoji, font=font, embedded_color=True)
    picture = canvas.crop(canvas.getbbox())
    picture.thumbnail((SIZE, SIZE))
    square = Image.new("RGBA", (SIZE, SIZE))
    square.paste(picture, ((SIZE - picture.width) // 2, (SIZE - picture.height) // 2))
    square.quantize(64).save(path, optimize=True)
    return color(square)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    font = ImageFont.truetype(sys.argv[2], FONT_SIZE)
    eggclock = load_eggclock()
    eggs, extra = eggclock.load_eggs()
    rarity = eggclock.json.loads(eggclock.RARITY_FILE.read_text())["animals"]
    animals = [(animal, rarity.get(egg, "common"), line) for egg, (animal, line) in eggs.items()]
    animals += [(animal, "common", line) for animal, line in extra.items()]
    rows = []
    for animal, tier, line in animals:
        shade = draw(font, animal, out / f"{file_id(animal)}.png")
        rows.append((file_id(animal), tier, eggclock.NAMES.get(animal, animal), shade, line))
    draw(font, "✨", out / f"{file_id(eggclock.GOLDEN)}.png")
    rows.append((file_id(eggclock.GOLDEN), "golden", "Golden Egg", "ffc000", eggclock.GOLDEN_CRY))
    draw(font, "🥚", out / "egg.png")
    text = "".join("\t".join(field.replace("\t", " ").replace("’", "'").replace("…", "...") for field in row) + "\n"
                   for row in rows)
    (out / "animals.txt").write_text(text, encoding="utf-8")
    print(f"{len(rows)} animals in {out}")


if __name__ == "__main__":
    main()
