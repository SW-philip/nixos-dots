import importlib.util
import math
import os
import pathlib
import xml.etree.ElementTree as ET

HERE = pathlib.Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location("render", HERE / "render.py")
render = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(render)

MARK = pathlib.Path(os.environ.get("HORIZN_MARK", HERE.parents[1] / "assets/horizn/horizn-mark-light.svg"))


def test_lift_finds_every_part():
    parts = render.lift(MARK.read_text())
    assert set(parts) == {"sky", "grass", "mountain", "flake"}
    assert "<polygon" in parts["mountain"]
    assert parts["flake"].count("<path") == 2


def _rounded(lines):
    return sorted((round(x1, 6), round(y1, 6), round(x2, 6), round(y2, 6), c, w) for x1, y1, x2, y2, c, w in lines)


def test_tick_ring_repeats_after_one_period():
    # the spin frames cover one period and are reused for any angle
    assert _rounded(render.tick_lines(0)) == _rounded(render.tick_lines(render.PERIOD))


def test_ticks_take_the_colour_of_their_side_of_the_horizon():
    for turn in (0, 6, 7.5, 13):
        for x1, y1, x2, y2, colour, _ in render.tick_lines(turn):
            above = round((y1 + y2) / 2, 9) < 64  # a tick on the horizon is grass
            assert colour == (render.BLUE if above else render.GREEN)


def test_tick_ring_fits_the_padded_layer():
    assert render.TICK_MAJOR + 1 < 64 + render.PAD


def _inside_disc(x, y, r):
    cx, cy, R = render.DISC
    return math.hypot(x - cx, y - cy) + r <= R


def test_sun_starts_below_the_horizon_and_ends_inside_the_disc():
    assert render.SUN_FROM - render.GLOW_R > 64
    assert _inside_disc(render.SUN_X, render.SUN_TO, render.SUN_R)


def test_moon_sits_inside_the_disc():
    assert _inside_disc(render.MOON_X, render.MOON_Y, render.MOON_R)


def test_only_the_dot_on_the_i_and_os_are_gold():
    fills = [p.get("fill") for p in ET.fromstring(render.name()).iter("{http://www.w3.org/2000/svg}path")]
    # H o r, the i's stem and dot in either order, z n, O S
    assert sorted(fills[3:5]) == sorted([render.MOON, render.SUN])
    assert fills[:3] + fills[5:] == [render.MOON] * 5 + [render.SUN] * 2


def test_name_is_narrower_than_the_disc():
    assert float(ET.fromstring(render.name()).get("width")) < render.D


def test_script_template_is_fully_filled():
    out = render.fill((HERE / "horizn.script").read_text())
    assert "@" not in out


def test_every_layer_is_well_formed_svg():
    for svg in render.layers(MARK.read_text()).values():
        ET.fromstring(svg)


def test_sprite_halves_match_layer_sizes():
    sun_half, moon_half = (float(v) for v in render.fill("@SUN_HALF@ @MOON_HALF@").split())
    assert float(ET.fromstring(render.sun()).get("width")) == 2 * sun_half
    assert float(ET.fromstring(render.moon()).get("width")) == 2 * moon_half
