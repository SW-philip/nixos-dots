import importlib.util
import math
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

_SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "make-splotch-bg.py"
_spec = importlib.util.spec_from_file_location("make_splotch_bg", _SCRIPT)
splotch = importlib.util.module_from_spec(_spec)
sys.modules["make_splotch_bg"] = splotch
_spec.loader.exec_module(splotch)

_HAS_RESVG = shutil.which("resvg") is not None


def _make_theme_dir(tmp, slug, mute="#112233", dim="#445566"):
    theme_dir = Path(tmp) / slug
    theme_dir.mkdir()
    (theme_dir / f"palette-{slug}.sh").write_text(
        f'export GLOAM="{mute}"\n'
        f'export MURK="{dim}"\n'
    )
    return theme_dir


class TestLoadColors(unittest.TestCase):
    def test_reads_palette_values(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "test-theme")
            colors = splotch.load_colors(theme_dir)
        self.assertEqual(colors["GLOAM"], "#112233")
        self.assertEqual(colors["MURK"], "#445566")

    def test_falls_back_when_no_palette_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = Path(tmp) / "empty-theme"
            theme_dir.mkdir()
            colors = splotch.load_colors(theme_dir)
        self.assertIn("GLOAM", colors)
        self.assertIn("MURK", colors)


class TestIsHued(unittest.TestCase):
    def test_rejects_black_white_grey(self):
        for c in ("#000000", "#ffffff", "#8c8c8c", "#bfbfbf"):
            self.assertFalse(splotch.is_hued(c), c)

    def test_rejects_low_saturation_near_neutral(self):
        # onyx-mauve's SUN: real color, but only ~10% saturation
        self.assertFalse(splotch.is_hued("#8a7070"))

    def test_accepts_saturated_midtone(self):
        # wu-tang's SUN: clearly gold
        self.assertTrue(splotch.is_hued("#f0c02d"))

    def test_rejects_low_contrast_against_flat_bg(self):
        # navy-teal's NIGHT: 33.3% saturation clears HUED_MIN_SAT, but at
        # 17.1% lightness it's only contrast 1.01 against FLAT_BG (#242424,
        # itself 14% lightness) — reads as black against the background
        # even though it isn't literally #000000.
        self.assertFalse(splotch.is_hued("#1d243a"))


class TestPickBlobColors(unittest.TestCase):
    def test_hued_mutually_distinct_colors(self):
        colors = dict(splotch.DEFAULT_COLORS)
        colors.update(SUN="#f0c02d", MOON="#4a8cf8", STAR="#f27598", METEOR="#65d7c9")
        picks = splotch.pick_blob_colors(colors, n=4)
        self.assertEqual(len(picks), 4)
        for i, a in enumerate(picks):
            self.assertTrue(splotch.is_hued(a), a)
            for b in picks[i + 1:]:
                self.assertGreaterEqual(splotch._delta_e(a, b), splotch.MIN_DELTA_E)

    def test_starts_from_sun(self):
        colors = dict(splotch.DEFAULT_COLORS)
        colors.update(SUN="#f0c02d", MOON="#4a8cf8")
        self.assertEqual(splotch.pick_blob_colors(colors)[0], "#f0c02d")

    def test_prefers_the_furthest_accent_over_a_near_shade(self):
        # midnight-rose: a light cyan METEOR next to a blue SUN loses to the pink FLARE
        colors = dict(splotch.DEFAULT_COLORS)
        colors.update(SUN="#67a5c2", METEOR="#b3e7f0", FLARE="#f27598")
        self.assertEqual(splotch.pick_blob_colors(colors, n=2), ["#67a5c2", "#f27598"])

    def test_ground_tones_only_once_accents_run_out(self):
        # emerald-amber's FADE is hued but murky: any accent goes first
        colors = dict(splotch.DEFAULT_COLORS)
        colors.update(SUN="#f7ca62", MOON="#fd94ff", FADE="#245433")
        self.assertEqual(splotch.pick_blob_colors(colors, n=2), ["#f7ca62", "#fd94ff"])

    def test_near_twin_shades_are_not_both_picked(self):
        colors = dict(splotch.DEFAULT_COLORS)
        colors.update(SUN="#f0c02d", CORONA="#f2c230")  # hex-different, near-identical
        picks = splotch.pick_blob_colors(colors)
        self.assertNotIn("#f2c230", picks)

    def test_all_hued_even_for_all_neutral_default_colors(self):
        # nothing in DEFAULT_COLORS clears is_hued: every pick is synthesized
        picks = splotch.pick_blob_colors(dict(splotch.DEFAULT_COLORS))
        self.assertEqual(len(picks), splotch.BLOBS)
        for c in picks:
            self.assertTrue(splotch.is_hued(c), c)
        self.assertEqual(len(set(picks)), len(picks))

    def test_deterministic(self):
        colors = dict(splotch.DEFAULT_COLORS)
        self.assertEqual(splotch.pick_blob_colors(colors), splotch.pick_blob_colors(colors))


class TestPlanBlobs(unittest.TestCase):
    def test_deterministic_for_same_theme(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "repeatable")
            first = splotch.plan_blobs(theme_dir)
            second = splotch.plan_blobs(theme_dir)
        self.assertEqual(first, second)

    def test_distinct_hued_colors(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "colorcheck")
            _, blobs = splotch.plan_blobs(theme_dir)
        colors_used = {b[0] for b in blobs}
        self.assertEqual(len(colors_used), splotch.BLOBS)
        for c in colors_used:
            self.assertTrue(splotch.is_hued(c), c)

    def test_blobs_sit_on_either_side_of_the_centre(self):
        cx, cy = splotch.CENTER
        for slug in ("alpha", "beta", "gamma", "delta", "epsilon"):
            with tempfile.TemporaryDirectory() as tmp:
                _, ((_, x1, y1, _, _), (_, x2, y2, _, _)) = splotch.plan_blobs(_make_theme_dir(tmp, slug))
            # on one axis through the centre: the cross product of their offsets is zero
            self.assertAlmostEqual((x1 - cx) * (y2 - cy) - (y1 - cy) * (x2 - cx), 0, places=3)
            self.assertLessEqual((x1 - cx) * (x2 - cx) + (y1 - cy) * (y2 - cy), 1e-6, slug)

    def test_pinned_pair_wins_over_the_palette(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "pinned")
            _, unpinned = splotch.plan_blobs(theme_dir)
            (theme_dir / "wallpaper-blobs").write_text("#63e7f9 #4a8cf8\n")
            _, pinned = splotch.plan_blobs(theme_dir)
        self.assertEqual([b[0] for b in pinned], ["#63e7f9", "#4a8cf8"])
        # same layout either way: only the colours change
        self.assertEqual([b[1:] for b in pinned], [b[1:] for b in unpinned])

    def test_turn_rotates_the_layout_about_the_centre(self):
        cx, cy = splotch.CENTER
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "turncheck")
            _, a = splotch.plan_blobs(theme_dir, "sun")
            _, b = splotch.plan_blobs(theme_dir, "sun", turn=0.3)
        for (ca, xa, ya, ra, _), (cb, xb, yb, rb, _) in zip(a, b):
            self.assertEqual((ca, ra), (cb, rb))
            self.assertAlmostEqual(math.hypot(xa - cx, ya - cy), math.hypot(xb - cx, yb - cy), places=6)
            turned = (math.atan2(yb - cy, xb - cx) - math.atan2(ya - cy, xa - cx)) % (2 * math.pi)
            self.assertAlmostEqual(turned, 0.3, places=6)

    def test_blob_centers_within_distance_bound(self):
        cx, cy = splotch.CENTER
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "boundcheck")
            _, blobs = splotch.plan_blobs(theme_dir)
        for _, x, y, _, _ in blobs:
            d = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
            self.assertLessEqual(d, splotch.D_MAX + 1e-6)


class TestBuild(unittest.TestCase):
    def test_includes_flat_neutral_fill(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "flatbgcheck")
            svg = splotch.build(theme_dir)
        self.assertIn(f'fill="{splotch.FLAT_BG}"', svg)
        self.assertNotIn("radialGradient", svg)

    def test_light_theme_gets_light_field(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "lightcheck")
            (theme_dir / "palette-lightcheck.nix").write_text("{\n  isLight = true;\n}\n")
            svg = splotch.build(theme_dir)
        self.assertIn(f'fill="{splotch.FLAT_BG_LIGHT}"', svg)
        self.assertNotIn(f'fill="{splotch.FLAT_BG}"', svg)

    def test_flat_fill_is_hue_free(self):
        r, g, b = (int(splotch.FLAT_BG.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4))
        self.assertEqual(r, g)
        self.assertEqual(g, b)

    def test_includes_blob_fill_colors(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "fillcheck")
            _, blobs = splotch.plan_blobs(theme_dir)
            svg = splotch.build(theme_dir)
        for color, *_rest in blobs:
            self.assertIn(f'fill="{color}"', svg)

    def test_valid_svg_root_and_viewbox(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "svgcheck")
            svg = splotch.build(theme_dir)
        self.assertIn('viewBox="0 0 1920 1080"', svg)
        self.assertTrue(svg.strip().endswith("</svg>"))

    def test_has_linen_texture_patterns(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "lincheck")
            svg = splotch.build(theme_dir)
        self.assertIn('<pattern id="lin-h"', svg)
        self.assertIn('<pattern id="lin-d"', svg)
        self.assertIn('fill="url(#lin-h)"', svg)
        self.assertIn('fill="url(#lin-d)"', svg)

    def test_no_turbulence_grain(self):
        with tempfile.TemporaryDirectory() as tmp:
            theme_dir = _make_theme_dir(tmp, "noturb")
            svg = splotch.build(theme_dir)
        self.assertNotIn("feTurbulence", svg)


class TestSunSeries(unittest.TestCase):
    def test_brightens_from_night_to_noon(self):
        for light in (False, True):
            with tempfile.TemporaryDirectory() as tmp:
                theme_dir = _make_theme_dir(tmp, "suncheck")
                if light:
                    (theme_dir / "palette-suncheck.nix").write_text("{\n  isLight = true;\n}\n")
                looks = [splotch.sun_look(theme_dir, n) for n in range(1, splotch.SUN_STEPS + 1)]
            fields = [splotch._luminance(f) for f, _, _ in looks]
            self.assertEqual(fields, sorted(fields))
            self.assertLess(fields[0], fields[-1])
            self.assertEqual(looks[-1][0], splotch.FLAT_BG_LIGHT if light else splotch.FLAT_BG)

    def test_noon_step_is_full_strength(self):
        with tempfile.TemporaryDirectory() as tmp:
            svg = splotch.build(_make_theme_dir(tmp, "noon"), sun_step=splotch.SUN_STEPS)
        self.assertIn(f'fill="{splotch.FLAT_BG}"', svg)
        self.assertIn('fill-opacity="1.000"', svg)


class TestIterThemeDirs(unittest.TestCase):
    def _make_root(self, tmp):
        root = Path(tmp) / "themes"
        root.mkdir()
        fam = root / "Family"
        fam.mkdir()
        _make_theme_dir(fam, "theme-a")
        _make_theme_dir(fam, "free-palestine")
        no_palette = fam / "no-palette-dir"
        no_palette.mkdir()
        return root

    def test_includes_free_palestine(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_root(tmp)
            names = {d.name for d in splotch.iter_theme_dirs(root)}
        self.assertIn("theme-a", names)
        self.assertIn("free-palestine", names)

    def test_skips_dirs_without_palette(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self._make_root(tmp)
            names = {d.name for d in splotch.iter_theme_dirs(root)}
        self.assertNotIn("no-palette-dir", names)


class TestGenerateAll(unittest.TestCase):
    def _root(self, tmp):
        root = Path(tmp) / "themes"; root.mkdir()
        fam = root / "Family"; fam.mkdir()
        _make_theme_dir(fam, "theme-a")
        _make_theme_dir(fam, "free-palestine")
        return root, fam

    @unittest.skipUnless(_HAS_RESVG, "resvg not on PATH")
    def test_writes_svg_and_png_for_every_theme(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, fam = self._root(tmp)
            written = splotch.generate_all(root)
            for slug in ("theme-a", "free-palestine"):
                self.assertTrue((fam / slug / "wallpaper-background.svg").exists(), slug)
                self.assertTrue((fam / slug / f"wallpaper-{slug}.png").exists(), slug)
            self.assertEqual({p.name for p in written},
                             {"wallpaper-theme-a.png", "wallpaper-free-palestine.png"})

    @unittest.skipUnless(_HAS_RESVG, "resvg not on PATH")
    def test_svg_idempotent(self):
        with tempfile.TemporaryDirectory() as tmp:
            root, fam = self._root(tmp)
            splotch.generate_all(root)
            first = (fam / "theme-a" / "wallpaper-background.svg").read_text()
            splotch.generate_all(root)
            second = (fam / "theme-a" / "wallpaper-background.svg").read_text()
        self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()
