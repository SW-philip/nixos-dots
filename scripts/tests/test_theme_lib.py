import json
import sys
import unittest
from pathlib import Path
from typing import ClassVar

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))

from theme_lib.sky import to_sky
from theme_lib.palette import derive_full_palette


class TestAccentRanking(unittest.TestCase):
    DUNES: ClassVar[dict] = {"MARS": "#f6b83c", "VENUS": "#d5a66d", "NEPTUNE": "#ffeddb",
                             "URANUS": "#c8723c", "JUPITER": "#cea736", "SATURN": "#ffffff"}

    def test_vividness_orders_vivid_above_grey(self):
        from theme_lib.sky import vividness
        self.assertGreater(vividness("#f6b83c"), vividness("#ffffff"))  # gold > white
        self.assertGreater(vividness("#ca2541"), vividness("#f0a3c0"))  # vivid red > pale pink

    def test_rank_accents_dunes_top_is_love(self):
        from theme_lib.sky import rank_accents
        ranked = rank_accents(self.DUNES)
        self.assertEqual(ranked[0], "#f6b83c")   # SUN  = MARS
        self.assertEqual(ranked[3], "#d5a66d")   # METEOR = VENUS
        self.assertEqual(len(ranked), 6)


class TestColorMath(unittest.TestCase):
    def test_lab_landmarks(self):
        from theme_lib.colormath import srgb_to_lab
        L, a, b = srgb_to_lab("#000000")
        self.assertAlmostEqual(L, 0.0, places=1)
        L, a, b = srgb_to_lab("#ffffff")
        self.assertAlmostEqual(L, 100.0, places=1)
        self.assertAlmostEqual(a, 0.0, delta=0.5)
        self.assertAlmostEqual(b, 0.0, delta=0.5)
        # mid grey sits near L*≈53.6 (well-known sRGB #808080 value)
        L, _, _ = srgb_to_lab("#808080")
        self.assertAlmostEqual(L, 53.6, delta=1.0)

    def test_delta_e_cie76(self):
        from theme_lib.colormath import delta_e_cie76
        self.assertEqual(delta_e_cie76("#123456", "#123456"), 0.0)
        self.assertAlmostEqual(delta_e_cie76("#000000", "#ffffff"), 100.0, delta=0.5)
        # accepts bare hex too
        self.assertEqual(delta_e_cie76("112233", "112233"), 0.0)
        # the pair that motivated this work: navy-teal HAZE vs MOON is modest,
        # onyx-mauve HAZE vs MOON is tiny — assert the ordering the review found
        nt = delta_e_cie76("#ac93ad", "#6775b6")   # navy-teal HAZE, MOON
        self.assertGreater(nt, 25)


class TestToSky(unittest.TestCase):
    def _derived(self):
        from theme_lib.palette import derive_full_palette
        return derive_full_palette(
            {"NIGHT": "#1a1a1a", "MARS": "#f6b83c", "VENUS": "#d5a66d",
             "NEPTUNE": "#ffeddb", "URANUS": "#c8723c"})

    def test_exactly_44_keys_all_sky(self):
        from theme_lib.sky import to_sky
        m = to_sky(self._derived())
        self.assertEqual(len(m), 44)
        for rp in ("BASE", "LOVE", "IRIS", "SURFACE", "HIGHLIGHT_MED", "HOVER_BG", "TINT_PINE_DARK"):
            self.assertNotIn(rp, m)
        for new in ("NIGHT", "DUSK", "SUN", "FLARE", "ECLIPSE", "HORIZON", "PIT", "CHG_FULL", "UMBRA_RGB"):
            self.assertIn(new, m)

    def test_signals_preserve_derived_values(self):
        from theme_lib.sky import to_sky
        p = self._derived(); m = to_sky(p)
        self.assertEqual(m["FLARE"], p["FLARE"])
        self.assertEqual(m["SPOT"], p["SPOT"])
        self.assertEqual(m["ECLIPSE"], m["STAR"])

    def test_root_is_most_vivid_accent(self):
        from theme_lib.sky import rank_accents, to_sky
        p = self._derived(); m = to_sky(p)
        self.assertEqual(m["SUN"], rank_accents(p)[0])


class TestSeedRoundTrip(unittest.TestCase):
    SEEDS: ClassVar[dict] = {"NIGHT": "#1a1a1a", "MARS": "#f6b83c", "VENUS": "#d5a66d",
                             "NEPTUNE": "#ffeddb", "URANUS": "#c8723c"}

    def test_write_sh_emits_seed_block(self):
        import tempfile
        from pathlib import Path

        from theme_lib.sky import to_sky
        from theme_lib.palette import derive_full_palette
        from theme_lib.palette_files import write_sh
        from theme_lib.registry import _read_sh_palette
        p = derive_full_palette(dict(self.SEEDS))  # derive_full_palette mutates its arg
        with tempfile.TemporaryDirectory() as d:
            sh = Path(d) / "palette-x.sh"
            write_sh(sh, to_sky(p), "x", seeds=dict(self.SEEDS))
            raw = _read_sh_palette(sh)
            for k in ("NIGHT", "MARS", "VENUS", "NEPTUNE", "URANUS"):
                self.assertEqual(raw[f"SEED_{k}"], self.SEEDS[k])

    def test_seeds_reproduce_palette(self):
        from theme_lib.sky import to_sky
        from theme_lib.palette import derive_full_palette
        a = to_sky(derive_full_palette(dict(self.SEEDS)))
        b = to_sky(derive_full_palette(dict(self.SEEDS)))
        self.assertEqual(a, b)  # deterministic — re-derive is idempotent

    def test_write_sh_without_seeds_has_no_block(self):
        import tempfile
        from pathlib import Path

        from theme_lib.sky import to_sky
        from theme_lib.palette import derive_full_palette
        from theme_lib.palette_files import write_sh
        p = derive_full_palette(dict(self.SEEDS))
        with tempfile.TemporaryDirectory() as d:
            sh = Path(d) / "palette-x.sh"
            write_sh(sh, to_sky(p), "x")
            self.assertNotIn("SEED_NIGHT", sh.read_text())


class TestGoldenInvariant(unittest.TestCase):
    """Refactors must not change any generated palette. Fixed seed hexes ->
    byte-identical 44-key horizn palette output. Regenerate golden_palettes.json only
    in the same commit as a deliberate change to derivation output."""

    # Keyed by the seed names CURRENTLY in force. Hexes are frozen.
    SEED_INPUTS: ClassVar[dict] = {
        "rose_pine_main": {"NIGHT": "#191724", "MARS": "#eb6f92", "VENUS": "#ebbcba", "NEPTUNE": "#31748f", "URANUS": "#9ccfd8"},
        "light_set":      {"NIGHT": "#faf4ed", "MARS": "#b4637a", "VENUS": "#d7827e", "NEPTUNE": "#286983", "URANUS": "#56949f"},
        "vivid_set":      {"NIGHT": "#1a1b26", "MARS": "#f7768e", "VENUS": "#ff9e64", "NEPTUNE": "#9ece6a", "URANUS": "#7dcfff"},
    }

    def test_sky_output_matches_golden(self):
        golden = json.loads((Path(__file__).resolve().parents[1] / "golden_palettes.json").read_text())
        for name, seeds in self.SEED_INPUTS.items():
            got = to_sky(derive_full_palette(dict(seeds)))
            self.assertEqual(got, golden[name], f"palette output drifted for {name}")


class TestHarmonizeAccentsByRank(unittest.TestCase):
    # scarab's real derived accents (pre-harmonization) — all six clustered
    # in a ~30deg warm/green band. This is the actual muddy case from the design doc.
    CLUSTERED: ClassVar[dict] = {
        "MARS": "#7e9e6b", "VENUS": "#c2d6c2", "NEPTUNE": "#d4b6a1",
        "URANUS": "#b4574b", "JUPITER": "#ba7c45", "SATURN": "#decdbf",
    }
    KEYS = ("MARS", "VENUS", "NEPTUNE", "URANUS", "JUPITER", "SATURN")
    ANCHORS: ClassVar[list] = [0/360, 40/360, 130/360, 185/360, 230/360, 300/360]

    @staticmethod
    def _min_gap(colors, keys):
        from theme_lib.colormath import _hex_to_hsl
        hues = sorted(_hex_to_hsl(colors[k])[0] for k in keys)
        n = len(hues)
        gaps = [min(abs(hues[i] - hues[(i + 1) % n]) % 1.0,
                     1.0 - abs(hues[i] - hues[(i + 1) % n]) % 1.0) * 360
                for i in range(n)]
        return min(gaps)

    def test_clustered_fixture_is_actually_clustered(self):
        # Sanity check on the fixture itself: confirms this reproduces the muddy case.
        self.assertLess(self._min_gap(self.CLUSTERED, self.KEYS), 10)

    def test_harmonize_separates_clustered_accents(self):
        from theme_lib.palette import harmonize_accents_by_rank
        out = harmonize_accents_by_rank(dict(self.CLUSTERED), self.KEYS, self.ANCHORS,
                                         strength=0.6, min_sat=0.35)
        self.assertGreaterEqual(self._min_gap(out, self.KEYS), 20)

    def test_zero_strength_is_identity(self):
        from theme_lib.palette import harmonize_accents_by_rank
        out = harmonize_accents_by_rank(dict(self.CLUSTERED), self.KEYS, self.ANCHORS, strength=0.0)
        self.assertEqual(out, self.CLUSTERED)

    def test_missing_keys_are_ignored(self):
        from theme_lib.palette import harmonize_accents_by_rank
        partial = {"MARS": "#7e9e6b", "VENUS": "#c2d6c2"}
        out = harmonize_accents_by_rank(dict(partial), self.KEYS, self.ANCHORS, strength=0.6, min_sat=0.35)
        self.assertEqual(set(out.keys()), {"MARS", "VENUS"})


class TestDeriveFullPaletteFamilyGate(unittest.TestCase):
    SEEDS: ClassVar[dict] = {"NIGHT": "#4c7b5e", "MARS": "#7e9e6b", "VENUS": "#c2d6c2",
                             "NEPTUNE": "#d4b6a1", "URANUS": "#b4574b"}

    def test_default_family_none_calls_universal_harmonize(self):
        from unittest.mock import patch

        from theme_lib import palette
        with patch.object(palette, "harmonize_accents_by_rank",
                          wraps=palette.harmonize_accents_by_rank) as spy:
            palette.derive_full_palette(dict(self.SEEDS))
        spy.assert_called_once()

    def test_non_rose_pine_family_calls_universal_harmonize(self):
        from unittest.mock import patch

        from theme_lib import palette
        with patch.object(palette, "harmonize_accents_by_rank",
                          wraps=palette.harmonize_accents_by_rank) as spy:
            palette.derive_full_palette(dict(self.SEEDS), family="Lix")
        spy.assert_called_once()

    def test_rose_pine_family_skips_universal_harmonize(self):
        from unittest.mock import patch

        from theme_lib import palette
        with patch.object(palette, "harmonize_accents_by_rank") as spy:
            palette.derive_full_palette(dict(self.SEEDS), family="Rose-Pine")
        spy.assert_not_called()

    def test_universal_harmonize_actually_separates_scarab_seeds(self):
        from theme_lib.colormath import _hex_to_hsl
        from theme_lib.palette import derive_full_palette
        keys = ("MARS", "VENUS", "NEPTUNE", "URANUS", "JUPITER", "SATURN")
        out = derive_full_palette(dict(self.SEEDS))
        hues = sorted(_hex_to_hsl(out[k])[0] for k in keys)
        n = len(hues)
        gaps = [min(abs(hues[i] - hues[(i + 1) % n]) % 1.0,
                     1.0 - abs(hues[i] - hues[(i + 1) % n]) % 1.0) * 360
                for i in range(n)]
        self.assertGreaterEqual(min(gaps), 20)


class TestThemeLocking(unittest.TestCase):
    def test_unlocked_dir_is_not_locked(self):
        import tempfile
        from pathlib import Path

        from theme_lib.locking import is_locked
        with tempfile.TemporaryDirectory() as d:
            self.assertFalse(is_locked(Path(d)))

    def test_dir_with_locked_marker_is_locked(self):
        import tempfile
        from pathlib import Path

        from theme_lib.locking import is_locked
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "LOCKED").touch()
            self.assertTrue(is_locked(Path(d)))


if __name__ == "__main__":
    unittest.main()
