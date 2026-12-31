#!/usr/bin/env python3
"""Tests for `drmis new`: theme_lib.pick and theme-new.py.
Run: python3 scripts/tests/test_theme_new.py (the session tests need readchar)"""
import importlib.util
import random
import sys
import tempfile
import unittest
from itertools import combinations
from pathlib import Path
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))

from theme_lib import pick, registry
from theme_lib.colormath import _theme_mode, delta_e_cie76
from theme_lib.legibility import MIN_TEXT_CONTRAST, legibility_problems, surfaces, worst_contrast
from theme_lib.palette import lch
from theme_lib.sky import to_sky

SLOTS = [slot for slot, _ in pick.ACCENT_STEPS]


def walk(light, seed, source=None):
    rng = random.Random(seed)
    night, picks = rng.choice(pick.ground_options(light, rng, source)), []
    while len(picks) < 6:
        options = pick.accent_options(night, picks, rng, source)
        assert len(options) == pick.OPTIONS, (seed, len(picks), options)
        picks.append(rng.choice(options))
    return night, picks


class Walks(unittest.TestCase):
    def test_any_route_gives_six_options_and_a_clean_palette(self):
        for light in (True, False):
            for seed in range(12):
                with self.subTest(light=light, seed=seed):
                    night, picks = walk(light, seed)
                    self.assertEqual(_theme_mode(night), "light" if light else "dark")
                    self.assertEqual(legibility_problems(pick.compose(night, picks)), [])

    def test_the_theme_gets_exactly_the_picks_in_order(self):
        for light in (True, False):
            night, picks = walk(light, 3)
            sky = to_sky(pick.compose(night, picks), pick.ACCENT_ORDER)
            self.assertEqual([sky["NIGHT"], *(sky[s] for s in SLOTS)], [night, *picks])
            self.assertEqual((sky["CHG_FULL"], sky["CHG_NEW"]), (sky["SPOT"], sky["FLARE"]))


class LightLadder(unittest.TestCase):
    def test_the_page_never_glares_and_surfaces_stay_near_it(self):
        for color in ("#ff0000", "#33111b", "#ffffff", "#00ffaa"):
            night = pick.fit_ground(color, light=True)
            page = lch(night)[0]
            self.assertLess(page, pick.LIGHT_NIGHT_L[1] + 0.5)
            for c in surfaces(pick.light_ladder(night)):
                L, C, _ = lch(c)
                self.assertGreater(L, page - pick.LIGHT_DEPTH - 0.5)
                self.assertLess(C, pick.LIGHT_MAX_CHROMA + 1)


class Options(unittest.TestCase):
    def test_the_pairs_own_colour_comes_first(self):
        source = {"NIGHT": "#33111b", "SUN": "#f96e6f"}
        rng = random.Random(1)
        night = pick.ground_options(True, rng, source)[0]
        self.assertEqual(night, pick.fit_ground("#33111b", light=True))
        self.assertEqual(pick.accent_options(night, [], rng, source)[0], pick.fit_accent(night, "#f96e6f"))

    def test_a_red_theme_may_reuse_its_red_for_errors(self):
        night = "#ecd6d6"
        rng = random.Random(2)
        red = pick.fit_accent(night, "#d02030")
        picks = [red]
        while len(picks) < 4:
            picks.append(pick.accent_options(night, picks, rng)[0])
        self.assertIn(red, pick.accent_options(night, picks, rng))

    def test_success_options_differ_even_when_green_is_taken(self):
        night, rng = "#e9d1d6", random.Random(5)
        picks = [pick.fit_accent(night, c) for c in ("#b8343d", "#8e5b00", "#8b4d9f", "#317155", "#c11a78")]
        options = pick.accent_options(night, picks, rng)
        self.assertEqual(len(options), pick.OPTIONS)
        self.assertGreater(min(delta_e_cie76(a, b) for a, b in combinations(options, 2)), 13)

    def test_a_typed_colour_is_made_readable(self):
        night = "#dedbd2"
        c = pick.fit_accent(night, "#ffee88")
        self.assertGreaterEqual(worst_contrast(c, surfaces(pick.light_ladder(night))), MIN_TEXT_CONTRAST)


class Suggest(unittest.TestCase):
    ROOT = SCRIPTS.parent / "themes/Dark"

    def _dark(self, slug):
        return registry._read_sh_palette(self.ROOT / slug / f"palette-{slug}.sh")

    def test_a_colourful_theme_comes_out_clean(self):
        for slug in ("navy-coral", "wfp", "the-work"):
            self.assertEqual(legibility_problems(pick.compose(*pick.suggest(self._dark(slug), True))), [], slug)

    def test_a_muted_theme_stays_muted(self):
        _, accents = pick.suggest(self._dark("ghost-sage"), True)
        self.assertLess(lch(accents[1])[1], 5)  # its grey is still grey


@unittest.skipUnless(importlib.util.find_spec("readchar"), "readchar not installed")
class SessionAndSave(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location("theme_new", SCRIPTS / "theme-new.py")
        cls.mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.mod)

    def test_back_restores_the_step_as_it_was(self):
        s = self.mod.Session(True, rng=random.Random(1))
        s.move(2)
        options = s.options
        s.pick()
        s.back()
        self.assertEqual((s.options, s.cursor, s.picks), (options, 2, []))

    def test_typed_colour_close_to_a_pick_is_flagged(self):
        s = self.mod.Session(True, rng=random.Random(1))
        s.pick()
        s.pick()
        s.add("#808080")
        self.assertIn("close", s.add(s.picks[1][:-1] + ("0" if s.picks[1][-1] != "0" else "1")))

    def test_save_writes_a_locked_theme(self):
        s = self.mod.Session(True, rng=random.Random(1))
        while not s.done:
            s.pick()
        with tempfile.TemporaryDirectory() as t, patch.object(registry, "MAKE_WALLPAPER", Path(t) / "none"):
            self.assertEqual(self.mod.save("dawn", True, s.picks, None, Path(t)), [])
            out = Path(t) / "Light" / "dawn"
            self.assertTrue((out / "LOCKED").exists())
            sh = registry._read_sh_palette(out / "palette-dawn.sh")
            self.assertEqual([sh["NIGHT"], *(sh[k] for k in SLOTS)], s.picks)
            self.assertIn("isLight = true;", (out / "palette-dawn.nix").read_text())

    def test_remade_and_kept_themes_leave_the_list(self):
        with tempfile.TemporaryDirectory() as t, patch.object(registry, "MAKE_WALLPAPER", Path(t) / "none"):
            root, picks = Path(t), ["#101010", "#f96e6f", "#fab45f", "#d693ea", "#96acfe", "#f96e6f", "#83e5bc"]
            for slug, light in (("a", "a-light"), ("b", "b-light"), ("c", "kid")):
                self.mod.save(slug, False, picks, None, root)
                self.mod.save(light, True, ["#fdf4f4", *picks[1:]], root / "Dark" / slug, root)
            self.assertEqual([d.name for d, _ in self.mod.to_remake(root)], ["a-light", "b-light"])
            night, accents = pick.suggest(registry._read_sh_palette(root / "Dark/a/palette-a.sh"), True)
            self.assertEqual(self.mod.save("a-light", True, [night, *accents], root / "Dark/a", root), [])
            self.assertEqual([d.name for d, _ in self.mod.to_remake(root)], ["b-light"])


if __name__ == "__main__":
    unittest.main()
