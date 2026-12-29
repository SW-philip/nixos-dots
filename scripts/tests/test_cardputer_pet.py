#!/usr/bin/env python3
import importlib.util
import pathlib
import unittest

try:
    from PIL import Image
except ImportError:
    Image = None

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "cardputer-pet.py"


@unittest.skipUnless(Image, "needs Pillow")
class Color(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("cardputer_pet", SCRIPT)
        self.pet = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.pet)

    def test_the_colorful_part_wins_over_grey(self):
        picture = Image.new("RGBA", (10, 10), (128, 128, 128, 255))
        picture.paste((40, 160, 40, 255), (0, 0, 10, 3))
        self.assertEqual(self.pet.color(picture), "00ff00")

    def test_a_grey_animal_is_white(self):
        self.assertEqual(self.pet.color(Image.new("RGBA", (4, 4), (90, 90, 90, 255))), "ffffff")

    def test_clear_pixels_do_not_count(self):
        picture = Image.new("RGBA", (10, 10), (0, 0, 255, 0))
        picture.paste((200, 0, 0, 255), (0, 0, 2, 2))
        self.assertEqual(self.pet.color(picture), "ff0000")


if __name__ == "__main__":
    unittest.main()
