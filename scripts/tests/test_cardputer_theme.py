#!/usr/bin/env python3
"""Every drmis theme must stay readable in the Cardputer's 256 colours.
Run: python3 -m unittest scripts/tests/test_cardputer_theme.py"""
import glob
import os
import sys
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../..")
sys.path.insert(0, os.path.join(ROOT, "home/cardputer"))
import cardputer_theme as ct


class CardputerTheme(unittest.TestCase):
    def test_every_theme_meets_every_contrast_rule(self):
        files = glob.glob(os.path.join(ROOT, "themes/*/*/palette-*.sh"))
        self.assertTrue(files)
        for path in files:
            c = ct.colours(ct.read_palette(path))
            for role, _, rules in ct.RULES:
                for least, other in rules:
                    with self.subTest(theme=os.path.basename(path), role=role, other=other):
                        self.assertGreaterEqual(ct.contrast(c[role], c[other]), least)

    def test_the_line_is_what_the_firmware_parses(self):
        path = glob.glob(os.path.join(ROOT, "themes/*/*/palette-*.sh"))[0]
        self.assertRegex(ct.encode(ct.colours(ct.read_palette(path))), r"^[0-9a-f]{84}$")
        self.assertEqual(sorted(ct.ORDER), sorted(r[0] for r in ct.RULES))


if __name__ == "__main__":
    unittest.main()
