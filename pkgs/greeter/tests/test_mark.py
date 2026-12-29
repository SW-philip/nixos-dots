import os
import re
import xml.etree.ElementTree as ET
from pathlib import Path

from greeter.mark import scene_svg, theme_svg, themed_fills
from greeter.palette import load_dsa, load_theme

MARK = Path(os.environ.get(
    "HORIZN_MARK", Path(__file__).parents[3] / "assets/horizn/horizn-mark-light.svg"))


def test_every_fill_in_the_mark_is_themed():
    fills = set(re.findall(r"#[0-9a-f]{6}", MARK.read_text(), re.IGNORECASE))
    assert fills == set(themed_fills(load_dsa()))


def test_only_colours_change():
    svg, p = MARK.read_text(), load_dsa()
    out = theme_svg(svg, p)
    blank = lambda s: re.sub(r"#[0-9a-f]{6}", "#", s)
    assert blank(out) == blank(svg)
    assert set(re.findall(r"#[0-9a-f]{6}", out)) == set(themed_fills(p).values())


def test_sky_follows_the_accent(tmp_path):
    def sky(accent):
        f = tmp_path / "palette.sh"
        f.write_text(f'export NIGHT="#101010"\nexport LIGHT="#f0f0f0"\nexport SUN="{accent}"\n')
        return themed_fills(load_theme(f))["#8cc8f5"]
    assert sky("#ff0000") != sky("#00ff00")


def test_palette_without_an_accent_still_draws():
    assert theme_svg(MARK.read_text(), load_theme("/no/such/palette.sh"))


def test_scene_centres_the_mark_on_its_horizon():
    root = ET.fromstring(scene_svg(MARK.read_text(), load_dsa(), 1920, 1080))
    ns = "{http://www.w3.org/2000/svg}"
    mark, land = root.find(f"{ns}svg"), root.findall(f"{ns}rect")[1]
    assert float(mark.get("x")) + float(mark.get("width")) / 2 == 960
    assert abs(float(mark.get("y")) + float(mark.get("height")) / 2 - float(land.get("y"))) < 0.01
