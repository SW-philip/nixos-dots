#!/usr/bin/env python3
"""Run: python3 scripts/tests/test_weather_mood.py"""
import re
import sys
import unittest
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "home/waybar/scripts"))
import weather_mood as m

RISE, SET = 1_000_000, 1_036_000  # a 10 h day


class Overlay(unittest.TestCase):
    def alphas(self, family, intensity):
        png = m.overlay_png(family, intensity, "#102030", size=(64, 64))
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
        start = png.index(b"IDAT")
        length = int.from_bytes(png[start - 4:start], "big")
        raw = zlib.decompress(png[start + 4:start + 4 + length])
        rows = [raw[y * 257 + 1:(y + 1) * 257] for y in range(64)]
        self.assertEqual(rows[0][:3], b"\x10\x20\x30")
        return b"".join(r[3::4] for r in rows)

    def test_mostly_clear_and_never_opaque(self):
        for family in ("rain", "snow"):
            a = self.alphas(family, "heavy")
            self.assertTrue(any(a))
            self.assertLess(sum(1 for v in a if v) / len(a), 0.15)
            self.assertLess(max(a), 200)

    def test_cloud_and_fog_stay_patchy_even_when_heavy(self):
        for family in ("cloud", "fog"):
            a = self.alphas(family, "heavy")
            clear = sum(1 for v in a if v < 8) / len(a)
            self.assertGreater(clear, 0.2, family)   # gaps, not a blanket
            self.assertLess(clear, 0.5, family)
            self.assertGreater(len(set(a)), 30)      # soft edges, many tones
            self.assertLess(max(a), 110)             # text reads through

    def test_denser_cloud_covers_more_and_brighter(self):
        for family in ("cloud", "fog"):
            light, medium, heavy = (self.alphas(family, i) for i in ("light", "medium", "heavy"))
            covered = [sum(1 for v in a if v >= 8) for a in (light, medium, heavy)]
            self.assertEqual(covered, sorted(covered))
            self.assertLess(max(light), max(medium))
            self.assertLess(max(medium), max(heavy))

    def test_heavier_has_more_marks(self):
        self.assertGreater(sum(self.alphas("rain", "heavy")), sum(self.alphas("rain", "light")))


class Tiles(unittest.TestCase):
    def alphas(self, family, intensity, size, **kw):
        png = m.overlay_png(family, intensity, "#102030", size=size, **kw)
        start = png.index(b"IDAT")
        length = int.from_bytes(png[start - 4:start], "big")
        raw = zlib.decompress(png[start + 4:start + 4 + length])
        stride = size[0] * 4 + 1
        return b"".join(raw[y * stride + 1:(y + 1) * stride][3::4] for y in range(size[1]))

    def test_every_sky_shows_in_a_day_row_and_stays_faint(self):
        for family in ("cloud", "fog", "rain", "snow"):
            for intensity in ("light", "medium", "heavy"):
                a = self.alphas(family, intensity, (272, 24), small=True)
                self.assertGreater(sum(1 for v in a if v >= 8), 40, (family, intensity))
                self.assertLess(max(a), 100, (family, intensity))

    def test_variants_differ(self):
        for family in ("cloud", "rain"):
            self.assertNotEqual(self.alphas(family, "medium", (68, 80), small=True, variant=0),
                                self.alphas(family, "medium", (68, 80), small=True, variant=1))

    def test_which_sky_a_slot_draws(self):
        self.assertEqual(m.tile_sky("rain", "light"), ("rain", "light"))
        self.assertEqual(m.tile_sky("fog", "heavy"), ("fog", "heavy"))
        self.assertEqual(m.tile_sky("storm", "medium"), ("rain", "heavy"))
        self.assertIsNone(m.tile_sky("sun", "medium"))
        self.assertIsNone(m.tile_sky("unknown", "medium"))


class Rail(unittest.TestCase):
    W, H, ANCHOR = 40, 400, 80

    def decode(self, png, height):
        start = png.index(b"IDAT")
        length = int.from_bytes(png[start - 4:start], "big")
        raw = zlib.decompress(png[start + 4:start + 4 + length])
        stride = self.W * 4 + 1
        return [raw[y * stride + 1:(y + 1) * stride][3::4] for y in range(height)]

    def rows(self, family, intensity):
        return self.decode(m.rail_png(family, intensity, "#102030", self.W, self.H, self.ANCHOR), self.H)

    def test_fade_is_symmetric_around_the_anchor(self):
        self.assertEqual(m.rail_fade(80, 80), 1.0)
        for d in (10, 60, 150, 259):
            self.assertAlmostEqual(m.rail_fade(400 + d, 400), m.rail_fade(400 - d, 400))
        self.assertGreater(m.rail_fade(140, 80), m.rail_fade(200, 80))
        self.assertEqual(m.rail_fade(80 + m.RAIL_REACH, 80), 0.0)
        self.assertEqual(m.rail_fade(80 + m.RAIL_REACH + 50, 80), 0.0)

    def test_lua_repeats_the_fade_constants(self):
        lua = (Path(__file__).parents[2] / "home/pinnacle/config/rail/sky.lua").read_text()
        reach = int(re.search(r"M\.reach\s*=\s*(\d+)", lua).group(1))
        curve = float(re.search(r"M\.curve\s*=\s*([\d.]+)", lua).group(1))
        self.assertEqual((reach, curve), (m.RAIL_REACH, m.RAIL_CURVE))

    def test_every_sky_thins_out_both_ways(self):
        H, anchor = 800, 400
        for family, intensity in (("rain", "heavy"), ("snow", "medium"), ("cloud", "heavy"), ("fog", "light"),
                                  ("storm", "medium")):
            png = m.rail_png(family, intensity, "#102030", self.W, H, anchor)
            rows = self.decode(png, H)
            band = lambda lo, hi, rows=rows: sum(sum(r) for r in rows[lo:hi])
            centre_y = H - 1 - anchor
            near = band(centre_y - 40, centre_y + 40)
            above = band(centre_y - 240, centre_y - 160)
            below = band(centre_y + 160, centre_y + 240)
            self.assertGreater(near, above, family)
            self.assertGreater(near, below, family)
            self.assertEqual(band(0, centre_y - m.RAIL_REACH), 0, family)
            self.assertEqual(band(centre_y + m.RAIL_REACH + 1, H), 0, family)

    def test_sun_draws_nothing(self):
        self.assertEqual(m.rail_png("sun", "light", "#102030", 40, 400, 80), b"")


class Card(unittest.TestCase):
    def total(self, png):
        start = png.index(b"IDAT")
        length = int.from_bytes(png[start - 4:start], "big")
        raw = zlib.decompress(png[start + 4:start + 4 + length])
        w, h = m.OVERLAY_SIZE
        stride = w * 4 + 1
        return sum(sum(raw[y * stride + 1:(y + 1) * stride][3::4]) for y in range(h))

    def test_strength_scales_alpha(self):
        full = self.total(m.card_png("rain", "heavy", "#102030", 100))
        half = self.total(m.card_png("rain", "heavy", "#102030", 50))
        self.assertGreater(full, 0)
        self.assertAlmostEqual(half / full, 0.5, delta=0.03)

    def test_clear_sky_or_zero_strength_draws_nothing(self):
        self.assertEqual(m.card_png("sun", "light", "#102030", 100), b"")
        self.assertEqual(m.card_png("rain", "heavy", "#102030", 0), b"")

    def test_storm_card_is_the_rain_sky(self):
        self.assertEqual(m.card_png("storm", "medium", "#102030", 60), m.card_png("rain", "heavy", "#102030", 60))


class OverlayColour(unittest.TestCase):
    def test_rain_takes_the_bluest_accent_and_snow_takes_light(self):
        p = {"STAR": "#ecce83", "METEOR": "#86b7e1", "MOON": "#a3cb9a", "LIGHT": "#f5ebf0"}
        self.assertEqual(m.overlay_colour("rain", p), p["METEOR"])
        self.assertEqual(m.overlay_colour("snow", p), p["LIGHT"])
        self.assertEqual(m.overlay_colour("cloud", p), p["LIGHT"])
        self.assertEqual(m.overlay_colour("fog", p), p["LIGHT"])
        self.assertIsNone(m.overlay_colour("storm", p))
        self.assertIsNone(m.overlay_colour("rain", {}))


class Phase(unittest.TestCase):
    def test_boundaries(self):
        self.assertEqual(m.phase(RISE - 1800, RISE, SET), "dawn")
        self.assertEqual(m.phase(RISE + 1800, RISE, SET), "dawn")
        self.assertEqual(m.phase(RISE + 1801, RISE, SET), "day")
        self.assertEqual(m.phase(SET - 3601, RISE, SET), "day")
        self.assertEqual(m.phase(SET - 3600, RISE, SET), "golden")
        self.assertEqual(m.phase(SET, RISE, SET), "dusk")
        self.assertEqual(m.phase(SET + 2699, RISE, SET), "dusk")
        self.assertEqual(m.phase(SET + 2700, RISE, SET), "night")
        self.assertEqual(m.phase(RISE - 1801, RISE, SET), "night")

    def test_every_phase_has_a_key(self):
        for p in ("dawn", "day", "golden", "dusk", "night"):
            self.assertIn(p, m.PHASE_KEY)


class Heat(unittest.TestCase):
    def test_ladder(self):
        self.assertEqual(m.heat_key(5), "STAR")
        self.assertEqual(m.heat_key(34), "ECLIPSE")
        self.assertEqual(m.heat_key(50), "HAZE")
        self.assertEqual(m.heat_key(65), "LIGHT")
        self.assertEqual(m.heat_key(80), "MOON")
        self.assertEqual(m.heat_key(90), "AURORA")
        self.assertEqual(m.heat_key(100), "FLARE")

    def test_channels_use_separate_tables(self):
        # time of day and temperature must never be the same lookup
        self.assertIsNot(m.PHASE_KEY, m.HEAT)


def facts(**kw):
    return {"wind": 5, "gust": 0, "aqi": 1, "vis_mi": 10, "hi": 40, "lo": 30,
            "temp": 34, "feels": 34, "precip": None, **kw}


class Notable(unittest.TestCase):
    def test_quiet_day_is_empty(self):
        self.assertEqual(m.notable_now(**facts()), [])

    def test_gusty_by_speed_or_spread(self):
        self.assertEqual(m.notable_now(**facts(gust=20))[0], {"text": "gusty", "cell": "Wind"})
        self.assertEqual(m.notable_now(**facts(wind=3, gust=13))[0]["text"], "gusty")
        self.assertEqual(m.notable_now(**facts(wind=10, gust=19)), [])

    def test_precip_badge_carries_rain_key(self):
        self.assertEqual(m.notable_now(**facts(precip=("rain", 40)))[0],
                         {"text": "rain in 40m", "key": "STAR"})
        self.assertEqual(m.notable_now(**facts(precip=("snow", 90)))[0]["text"], "snow in 1h")

    def test_cells_and_lines(self):
        got = m.notable_now(**facts(aqi=3, vis_mi=1.5))
        self.assertEqual(got, [{"text": "poor air", "cell": "Air"},
                               {"text": "low vis", "cell": "Visibility"}])
        self.assertEqual(m.notable_now(**facts(hi=60, lo=40))[0], {"text": "big swing", "line": 2})
        self.assertEqual(m.notable_now(**facts(feels=26))[0], {"text": "feels off"})

    def test_at_most_three_in_order(self):
        got = m.notable_now(**facts(gust=25, precip=("rain", 30), aqi=4, vis_mi=1, hi=70, lo=40, feels=20))
        self.assertEqual([b["text"] for b in got], ["gusty", "rain in 30m", "poor air"])

    def test_aqi_unknown_is_quiet(self):
        self.assertEqual(m.notable_now(**facts(aqi=None)), [])


class NextPrecip(unittest.TestCase):
    def test_first_likely_entry_within_two_hours(self):
        now = 1000
        entries = [{"dt": now + 3000, "pop": 0.3, "family": "rain"},
                   {"dt": now + 5400, "pop": 0.7, "family": "snow"},
                   {"dt": now + 9000, "pop": 0.9, "family": "rain"}]
        self.assertEqual(m.next_precip(entries, now), ("snow", 90))
        self.assertIsNone(m.next_precip(entries[:1], now))
        self.assertIsNone(m.next_precip([{"dt": now + 9000, "pop": 1, "family": "rain"}], now))

    def test_storm_reads_as_storms(self):
        self.assertEqual(m.next_precip([{"dt": 1600, "pop": 0.8, "family": "storm"}], 1000), ("storms", 10))


class PopSpec(unittest.TestCase):
    def test_hidden_below_20(self):
        self.assertIsNone(m.pop_spec(0.19))

    def test_rising_strength_bold_from_60(self):
        lo, mid, hi = m.pop_spec(0.2), m.pop_spec(0.4), m.pop_spec(0.6)
        self.assertEqual(lo["key"], "STAR")
        self.assertLess(lo["alpha"], mid["alpha"])
        self.assertEqual(hi["alpha"], 1.0)
        self.assertFalse(mid["bold"])
        self.assertTrue(hi["bold"])


class Hours(unittest.TestCase):
    def test_night_clear_slot_takes_night_key(self):
        b = m.hours_block([("7pm", "☾", "sun", True, 40, 0.0),
                           ("10am", "☼", "sun", False, 31, 0.0),
                           ("1am", "r", "rain", True, 38, 0.8)])
        self.assertEqual(b["type"], "hours")
        night, day, rain = b["slots"]
        self.assertEqual(night["glyph_key"], "ECLIPSE")
        self.assertEqual(day["glyph_key"], "SUN")
        self.assertEqual(rain["glyph_key"], "STAR")  # rain stays rain after dark
        self.assertEqual(day["temp"], "31°")
        self.assertEqual(day["heat_key"], "ECLIPSE")
        self.assertEqual(day["pop"], "")
        self.assertIsNone(day["pop_spec"])
        self.assertEqual(rain["pop"], "80%")
        self.assertTrue(rain["pop_spec"]["bold"])


class Days(unittest.TestCase):
    def test_scale_marks_and_keys(self):
        # (label, glyph, family, lo, hi, pop, gust)
        rows = [("Thu", "c", "cloud", 36, 53, 0.0, 5),
                ("Fri", "c", "cloud", 37, 54, 1.0, 5),
                ("Sat", "c", "cloud", 48, 63, 0.75, 5),
                ("Sun", "c", "cloud", 35, 47, 0.0, 25),
                ("Mon", "r", "rain", 48, 56, 1.0, 5)]
        b = m.days_block(rows, today_hi=38)
        self.assertEqual((b["type"], b["min"], b["max"]), ("days", 35, 63))
        thu, fri, sat, sun, mon = b["rows"]
        self.assertTrue(thu["mark"])          # 53 vs today's 38: +15
        self.assertTrue(fri["mark"])          # rain likely
        self.assertTrue(sat["mark"])          # ≥ 60 %
        self.assertTrue(sun["mark"])          # gusts, and -16 from Sat
        self.assertEqual(thu["lo_key"], "ECLIPSE")
        self.assertEqual(thu["hi_key"], "HAZE")
        self.assertEqual(mon["glyph_key"], "STAR")
        self.assertEqual(thu["pop"], "")
        self.assertEqual(fri["pop"], "100%")

    def test_calm_day_unmarked(self):
        b = m.days_block([("Thu", "c", "cloud", 36, 45, 0.1, 5)], today_hi=40)
        self.assertFalse(b["rows"][0]["mark"])


class Frame(unittest.TestCase):
    def test_keys(self):
        self.assertIsNone(m.frame_key("sun"))
        self.assertIsNone(m.frame_key("unknown"))
        self.assertEqual(m.frame_key("rain"), "STAR")
        self.assertEqual(m.frame_key("storm"), "FLARE")


class Override(unittest.TestCase):
    def test_replaces_and_converts(self):
        got = m.apply_override(facts(), {"gust": 30, "aqi": 4, "precip": ["rain", 40]})
        self.assertEqual(got, facts(gust=30, aqi=4, precip=("rain", 40)))
        self.assertEqual(m.notable_now(**got)[0]["text"], "gusty")

    def test_ignores_junk(self):
        self.assertEqual(m.apply_override(facts(), {"gust": "x", "bogus": 1}), facts())
        self.assertEqual(m.apply_override(facts(), {"precip": ["rain"], "wind": True}), facts())
        self.assertEqual(m.apply_override(facts(), ["gust", 30]), facts())

    def test_none_is_a_copy(self):
        f = facts()
        got = m.apply_override(f, None)
        self.assertEqual(got, f)
        self.assertIsNot(got, f)


if __name__ == "__main__":
    unittest.main()
