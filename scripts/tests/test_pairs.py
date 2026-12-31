#!/usr/bin/env python3
"""Tests for theme_lib.pairs. Run: python3 scripts/tests/test_pairs.py"""
import sys
import tempfile
import unittest
from pathlib import Path
from typing import ClassVar

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from theme_lib import pairs
from theme_lib.colormath import _hex_to_hsl
from theme_lib.legibility import legibility_problems


def _hue_close(a, b, tol=0.012):
    d = abs(a - b) % 1.0
    return min(d, 1.0 - d) <= tol


class WriteNixIsLight(unittest.TestCase):
    def _palette(self, hall):
        from theme_lib.sky import to_sky
        from theme_lib.palette import derive_full_palette
        seeds = {"NIGHT": hall, "MARS": "#d8451e", "VENUS": "#6a7a2a",
                 "NEPTUNE": "#c28a1c", "URANUS": "#8a5a78"}
        return to_sky(derive_full_palette(seeds, harmonize=False))

    def _written(self, hall):
        from theme_lib.palette_files import write_nix
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "palette-x.nix"
            write_nix(out, self._palette(hall), "x")
            return out.read_text()

    def test_light_ground_marks_the_palette_light(self):
        self.assertIn("isLight = true;", self._written("#f1ece4"))

    def test_dark_ground_writes_no_isLight(self):
        self.assertNotIn("isLight", self._written("#1d1415"))


class SetPair(unittest.TestCase):
    NIX = '{\n  ARC   = "12px";\n  HALO = "x";\n}\n'

    def _theme(self, root, family, slug, extra=""):
        d = root / family / slug
        d.mkdir(parents=True)
        (d / f"palette-{slug}.nix").write_text(self.NIX.replace('ARC   = "12px";\n', 'ARC   = "12px";\n' + extra))
        return d

    def test_inserts_after_tempo_and_is_idempotent(self):
        with tempfile.TemporaryDirectory() as t:
            d = self._theme(Path(t), "Dark", "a")
            self.assertTrue(pairs.set_pair(d, "a-light"))
            txt = (d / "palette-a.nix").read_text()
            self.assertIn('ARC   = "12px";\n  PAIR    = "a-light";\n', txt)
            self.assertFalse(pairs.set_pair(d, "a-light"))
            self.assertEqual(txt, (d / "palette-a.nix").read_text())

    def test_replaces_an_existing_pair(self):
        with tempfile.TemporaryDirectory() as t:
            d = self._theme(Path(t), "Dark", "a", extra='  PAIR    = "old";\n')
            self.assertTrue(pairs.set_pair(d, "new"))
            txt = (d / "palette-a.nix").read_text()
            self.assertIn('PAIR    = "new";', txt)
            self.assertNotIn("old", txt)

    def test_find_pairs_matches_suffixed_variants_in_both_families(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            self._theme(root, "Dark", "a"); self._theme(root, "Light", "a-light")
            self._theme(root, "Light", "c"); self._theme(root, "Dark", "c-dark")
            self._theme(root, "Dark", "lonely")
            found = {(x.name, y.name) for x, y in pairs.find_pairs(root)}
            self.assertEqual(found, {("a", "a-light"), ("c-dark", "c")})


    def test_a_new_partner_takes_the_old_ones_place(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            a, old = self._theme(root, "Dark", "a"), self._theme(root, "Light", "a-light")
            pairs.set_pair(a, "a-light")
            pairs.set_pair(old, "a")
            new = self._theme(root, "Light", "dawn")
            self.assertEqual(pairs.join_group(new, a, root), ["a-light"])
            self.assertEqual([pairs.get_pair(d) for d in (a, new, old)], ["dawn", "a", None])

    def test_replacing_a_partner_in_place_keeps_the_pair(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            a, b = self._theme(root, "Dark", "a"), self._theme(root, "Light", "a-light")
            pairs.set_pair(a, "a-light")
            self.assertEqual(pairs.join_group(b, a, root), [])
            self.assertEqual((pairs.get_pair(a), pairs.get_pair(b)), ("a-light", "a"))

    def test_joining_a_ring_of_the_other_mode_keeps_every_member(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            a, b = self._theme(root, "Dark", "a"), self._theme(root, "Dark", "b")
            pairs.set_pair(a, "b")
            pairs.set_pair(b, "a")
            new = self._theme(root, "Light", "c")
            self.assertEqual(pairs.join_group(new, a, root), [])
            self.assertEqual([pairs.get_pair(d) for d in (a, b, new)], ["b", "c", "a"])


class Harmonize(unittest.TestCase):
    SEEDS: ClassVar[dict] = {"NIGHT": "#1d1415", "MARS": "#d8451e", "VENUS": "#8c8c3a",
                             "NEPTUNE": "#d9a23c", "URANUS": "#9a6b86"}

    def test_off_keeps_seed_hues(self):
        from theme_lib.palette import derive_full_palette
        out = derive_full_palette(dict(self.SEEDS), harmonize=False)
        for key in ("MARS", "VENUS", "NEPTUNE", "URANUS"):
            self.assertTrue(_hue_close(_hex_to_hsl(out[key])[0], _hex_to_hsl(self.SEEDS[key])[0], 0.02), key)

    def test_default_is_unchanged(self):
        from theme_lib.palette import derive_full_palette
        self.assertEqual(derive_full_palette(dict(self.SEEDS)),
                         derive_full_palette(dict(self.SEEDS), harmonize=True))


class CheckPalette(unittest.TestCase):
    CLEAN: ClassVar[dict] = {"NIGHT": "#14100c", "LIGHT": "#f2e8dc", "MARS": "#e08a3c",
                             "VENUS": "#7ab6e0", "NEPTUNE": "#8fd48f", "URANUS": "#d46a9a",
                             "JUPITER": "#b79be0", "SATURN": "#e0c24a"}

    def test_clean_palette_reports_nothing(self):
        self.assertEqual(legibility_problems(self.CLEAN), [])

    def test_low_contrast_accent_is_named(self):
        p = dict(self.CLEAN, NEPTUNE="#1d1812")
        msgs = legibility_problems(p)
        self.assertTrue(any("NEPTUNE" in m and "contrast" in m for m in msgs), msgs)

    def test_indistinct_accent_pair_is_named(self):
        p = dict(self.CLEAN, VENUS="#e08c3e")  # near-identical to MARS
        msgs = legibility_problems(p)
        self.assertTrue(any("MARS" in m and "VENUS" in m and "ΔE" in m for m in msgs), msgs)

    def test_weak_ink_is_named(self):
        msgs = legibility_problems(dict(self.CLEAN, LIGHT="#4a4036"))
        self.assertTrue(any("LIGHT" in m for m in msgs), msgs)


if __name__ == "__main__":
    unittest.main()
