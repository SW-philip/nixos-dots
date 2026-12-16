#!/usr/bin/env python3
"""Run: python3 scripts/tests/test_weather_radar.py"""
import sys
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "home/waybar/scripts"))
import radar_layers as r
import weather

HOME = (40.133, -75.365)


class Places(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(setattr, r, "PLACES_JSON", r.PLACES_JSON)
        r.PLACES_JSON = Path(tmp.name) / "radar-places.json"

    def test_no_list_means_no_names(self):
        self.assertEqual(r.places(r.View(*HOME)), [])

    def test_broken_list_means_no_names(self):
        r.PLACES_JSON.write_text("[{")
        self.assertEqual(r.places(r.View(*HOME)), [])

    def test_the_location_itself_is_centred(self):
        r.PLACES_JSON.write_text('[{"name": "Here", "lat": 40.133, "lon": -75.365}]')
        [(name, x, y, dx, dy)] = r.places(r.View(*HOME))
        self.assertEqual((name, dx, dy), ("Here", 0, 0))
        self.assertAlmostEqual(x, r.W // 2, delta=1)
        self.assertAlmostEqual(y, r.H // 2, delta=1)

    def test_far_places_are_left_out(self):
        r.PLACES_JSON.write_text('[{"name": "Far", "lat": 34.0, "lon": -118.0}]')
        self.assertEqual(r.places(r.View(*HOME)), [])

    def test_editing_the_list_redraws_the_labels(self):
        before = r.key_of("labels")
        r.PLACES_JSON.write_text('[{"name": "Here", "lat": 40.133, "lon": -75.365}]')
        self.assertNotEqual(r.key_of("labels"), before)


class Geo(unittest.TestCase):
    def test_px_round_trip(self):
        lat, lon = r.px_to_lat_lon(*r.lat_lon_to_px(*HOME))
        self.assertAlmostEqual(lat, HOME[0])
        self.assertAlmostEqual(lon, HOME[1])

    def test_the_date_line_is_crossed_the_short_way(self):
        x, _ = r.View(0, 179.5).xy(0, -179.5)
        self.assertAlmostEqual(x, r.W / 2 + 2 ** r.ZOOM * r.TILE / 360, delta=1)

    def test_distance_and_bearing(self):
        self.assertAlmostEqual(r.miles((0, 0), (0, 90)), 6218, delta=3)
        self.assertEqual(r.compass(r.bearing((0, 0), (0, 90))), "E")
        self.assertEqual(r.compass(359), "N")


class Cache(unittest.TestCase):
    """A layer is redrawn only when out of date, always into a new file."""
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(setattr, r, "CACHE_ROOT", r.CACHE_ROOT)
        self.addCleanup(r.LAYERS.pop, "test", None)
        r.CACHE_ROOT = Path(tmp.name)
        from PIL import Image
        self.drawn = 0
        def make(view):
            self.drawn += 1
            return Image.new("RGBA", (r.W, r.H)), "hi"
        self.make = make

    def test_fresh_layers_are_kept(self):
        r.LAYERS["test"] = (60, self.make)
        view = r.View(*HOME)
        self.assertIsNone(r.cached(view, "test"))
        first = r.fresh(view, "test")
        self.assertEqual(r.fresh(view, "test"), first)
        self.assertEqual((self.drawn, first["note"]), (1, "hi"))

    def test_stale_layers_get_a_new_file_and_the_old_one_stays_a_while(self):
        r.LAYERS["test"] = (0, self.make)
        view = r.View(*HOME)
        first = r.fresh(view, "test")
        time.sleep(0.01)
        second = r.fresh(view, "test")
        self.assertNotEqual(first["big"], second["big"])
        self.assertTrue(Path(first["big"]).exists())


class Alerts(unittest.TestCase):
    NOW = datetime(2026, 12, 15, 22, 0, tzinfo=timezone(timedelta(hours=-5)))

    def rows(self, *alerts):
        keys = ("event", "severity", "ends", "expires", "messageType")
        return weather.alert_list([{"properties": dict(zip(keys, a))} for a in alerts], self.NOW)

    def test_worst_first_and_ended_or_cancelled_ones_dropped(self):
        rows = self.rows(("Wind Advisory", "Moderate", "2026-12-16T04:00:00-05:00"),
                         ("Flood Watch", "Severe", "2026-12-15T23:30:00-05:00"),
                         ("Flood Warning", "Severe", None, "2026-12-16T02:00:00+00:00"),
                         ("Tornado Warning", "Extreme", None, "2026-12-15T22:30:00-05:00"),
                         ("Gale Warning", "Severe", None, None, "Cancel"))
        self.assertEqual([r["event"] for r in rows], ["Tornado Warning", "Flood Watch", "Wind Advisory"])
        self.assertEqual([r["until"] for r in rows], ["until 10:30pm", "until 11:30pm", "until Wed 4:00am"])
        self.assertEqual([r["role"] for r in rows], ["alert", "alert", "text"])
        self.assertEqual([r["warning"] for r in rows], [True, False, False])

    def test_one_line_per_event_keeping_the_later_end(self):
        rows = self.rows(("Flood Warning", "Severe", "2026-12-15T23:00:00-05:00"),
                         ("Flood Warning", "Severe", "2026-12-15T23:45:00-05:00"))
        self.assertEqual([r["until"] for r in rows], ["until 11:45pm"])


if __name__ == "__main__":
    unittest.main()
