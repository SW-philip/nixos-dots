#!/usr/bin/env python3
"""Run: python3 scripts/tests/test_weather_radar.py"""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "home/waybar/scripts"))
import weather_radar_mpv as r

HOME = (40.133, -75.365)


class Places(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(setattr, r, "PLACES_JSON", r.PLACES_JSON)
        r.PLACES_JSON = Path(tmp.name) / "radar-places.json"

    def test_no_list_means_no_names(self):
        self.assertEqual(r.View(*HOME).places(), [])

    def test_broken_list_means_no_names(self):
        r.PLACES_JSON.write_text("[{")
        self.assertEqual(r.View(*HOME).places(), [])

    def test_the_location_itself_is_centred(self):
        r.PLACES_JSON.write_text('[{"name": "Here", "lat": 40.133, "lon": -75.365}]')
        [(name, x, y, dx, dy)] = r.View(*HOME).places()
        self.assertEqual((name, dx, dy), ("Here", 0, 0))
        self.assertAlmostEqual(x, r.VIEW // 2, delta=1)
        self.assertAlmostEqual(y, r.VIEW // 2, delta=1)

    def test_far_places_are_left_out(self):
        r.PLACES_JSON.write_text('[{"name": "Far", "lat": 34.0, "lon": -118.0}]')
        self.assertEqual(r.View(*HOME).places(), [])

    def test_editing_the_list_starts_a_new_cache(self):
        before = r.View(*HOME).dir
        r.PLACES_JSON.write_text('[{"name": "Here", "lat": 40.133, "lon": -75.365}]')
        self.assertNotEqual(r.View(*HOME).dir, before)


if __name__ == "__main__":
    unittest.main()
