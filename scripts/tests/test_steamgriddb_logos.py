#!/usr/bin/env python3
import importlib.util
import json
import os
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "steamgriddb-logos.py"
spec = importlib.util.spec_from_file_location("sgdb", SCRIPT)
sgdb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sgdb)


class Pick(unittest.TestCase):
    def test_exact_title_only(self):
        results = [{"id": 1, "name": "Hook 2"}, {"id": 2, "name": "HOOK"}]
        self.assertEqual(sgdb.pick_game(results, "Hook", "2015")["id"], 2)
        self.assertIsNone(sgdb.pick_game(results, "Hooked", None))

    def test_same_name_needs_year(self):
        results = [{"id": 1, "name": "Hook", "release_date": 694224000},   # 1992
                   {"id": 2, "name": "Hook", "release_date": 1439856000}]  # 2015
        self.assertEqual(sgdb.pick_game(results, "Hook", "2015")["id"], 2)
        self.assertIsNone(sgdb.pick_game(results, "Hook", None))
        self.assertIsNone(sgdb.pick_game([{"id": 1, "name": "Hook"}] * 2, "Hook", "2015"))

    def test_logo_order(self):
        logo = sgdb.pick_logo([
            {"url": "https://x/a", "style": "white", "score": 9},
            {"url": "https://x/b", "style": "official", "score": 1},
            {"url": "https://x/c", "style": "official", "score": 3}])
        self.assertEqual(logo["url"], "https://x/c")
        self.assertIsNone(sgdb.pick_logo([]))


class Run(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = sgdb.SKYSCRAPER = Path(tmp.name)
        sgdb.KEY_FILE = self.home / "key"
        sgdb.KEY_FILE.write_text("k\n")
        cache = self.home / "cache/pc"
        cache.mkdir(parents=True)
        (cache / "quickid.xml").write_text(
            '<quickids><quickid filepath="/r/A.exe" id="a"/><quickid filepath="/r/B.exe" id="b"/></quickids>')
        (cache / "db.xml").write_text(
            '<resources><resource id="a" type="title" source="igdb">Game: A</resource>'
            '<resource id="b" type="wheel" source="thegamesdb">w</resource></resources>')
        self.urls = []

        def fetch(url, key=None):
            self.urls.append((url, key))
            if "autocomplete" in url:
                return json.dumps({"data": [{"id": 7, "name": "Game A"}]}).encode()
            if "/logos/" in url:
                return json.dumps({"data": [{"url": "https://cdn/x.png", "style": "official"}]}).encode()
            return sgdb.PNG + b"data"
        sgdb.fetch = fetch

    def test_fills_only_missing(self):
        self.assertEqual(sgdb.main(["pc", "/r/A.exe", "/r/B.exe"]), 0)
        self.assertEqual(os.listdir(self.home / "import/pc/wheels"), ["A.png"])
        self.assertEqual(len(self.urls), 3)
        self.assertEqual(self.urls[-1], ("https://cdn/x.png", None))
        sgdb.main(["pc", "/r/A.exe"])
        self.assertEqual(len(self.urls), 3)

    def test_no_key(self):
        sgdb.KEY_FILE.unlink()
        self.assertEqual(sgdb.main(["pc", "/r/A.exe"]), 1)
        self.assertEqual(self.urls, [])


if __name__ == "__main__":
    unittest.main()
