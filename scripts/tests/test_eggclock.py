#!/usr/bin/env python3
"""Tests for home/waybar/scripts/eggclock.py. Run: python3 scripts/tests/test_eggclock.py"""
import importlib.util
import json
import os
import random
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "home/waybar/scripts/eggclock.py"
spec = importlib.util.spec_from_file_location("eggclock", SCRIPT)
egg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(egg)
WEIGHTS = egg.load_rarity()
START = datetime(2026, 12, 10, 0, 0)


def run(now, cache):
    env = dict(os.environ, EGGCLOCK_NOW=now.isoformat(), XDG_CACHE_HOME=cache)
    out = subprocess.run([sys.executable, str(SCRIPT)], env=env, capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


class Eggclock(unittest.TestCase):
    def test_rarity_file_covers_every_animal(self):
        data = json.loads(egg.RARITY_FILE.read_text())
        self.assertEqual(set(data["animals"]), set(egg.LORE))
        self.assertTrue(set(data["animals"].values()) <= set(data["tiers"]))

    def test_an_hour_hatches_once_however_often_it_is_asked(self):
        state, rng = {}, random.Random(1)
        first = egg.hatch(state, START.replace(hour=9), WEIGHTS, rng)
        for minute in range(60):
            for _ in range(20):
                self.assertEqual(egg.hatch(state, START.replace(hour=9, minute=minute), WEIGHTS, rng), first)

    def test_no_animal_twice_within_twelve_hours(self):
        state, rng = {}, random.Random(2)
        hatched = []
        for h in range(24 * 30):
            hatched.append(egg.hatch(state, START + timedelta(hours=h), WEIGHTS, rng))
        for i, a in enumerate(hatched):
            if a == egg.GOLDEN:
                continue
            self.assertNotIn(a, hatched[max(0, i - 11):i], f"hour {i}")

    def test_one_or_two_golden_hours_a_day_in_the_daytime(self):
        for d in range(60):
            hours = egg.golden_hours((START + timedelta(days=d)).date())
            self.assertIn(len(hours), (1, 2))
            self.assertTrue(all(7 <= h <= 19 for h in hours))
            self.assertEqual(hours, egg.golden_hours((START + timedelta(days=d)).date()))

    def test_golden_eggs_are_counted_once_each(self):
        state, rng = {}, random.Random(3)
        golden = 0
        for h in range(24 * 10):
            now = START + timedelta(hours=h)
            for _ in range(3):
                egg.hatch(state, now, WEIGHTS, rng)
            golden += now.hour in egg.golden_hours(now.date())
        self.assertEqual(state["golden"], golden)

    def test_legendary_is_rarer_than_common(self):
        state, rng = {}, random.Random(4)
        n = Counter(egg.hatch(state, START + timedelta(hours=h), WEIGHTS, rng) for h in range(24 * 400))
        self.assertLess(n["🦄"] * 2, n["🐣"])

    def test_shows_the_hatch_for_five_minutes_then_counts_down(self):
        state = {"seen": ["🦄"], "golden": 0}
        self.assertEqual(egg.frame(state, START.replace(minute=4), "🦄")["text"], "🦄")
        self.assertEqual(egg.frame(state, START.replace(minute=5), "🦄")["text"], "🥚 55 min to hatch")
        self.assertEqual(egg.frame(state, START.replace(minute=59), "🦄")["tooltip"], "The egg is bright and clean...")

    def test_script_end_to_end_is_stable(self):
        with tempfile.TemporaryDirectory() as cache:
            t = START.replace(hour=15, minute=1)
            frames = {json.dumps(run(t, cache)) for _ in range(5)}
            self.assertEqual(len(frames), 1)


class CatchUp(unittest.TestCase):
    now = START.replace(hour=19, minute=30)

    def test_fresh_start_zeroes_old_counts_and_counts_today(self):
        state = {"seen": ["🦄", "🦖"], "golden": 40}
        egg.catch_up(state, self.now, WEIGHTS, random.Random(5))
        today = [state["history"][egg.hour_key(START.replace(hour=h))] for h in range(7, 20)]
        self.assertEqual(set(state["seen"]), set(today) - {egg.GOLDEN})
        self.assertEqual(state["golden"], today.count(egg.GOLDEN))
        self.assertGreaterEqual(len(state["seen"]), 8)

    def test_later_missed_hours_are_recorded_but_not_counted(self):
        state = {}
        egg.catch_up(state, START.replace(hour=7), WEIGHTS, random.Random(6))
        seen, gold = set(state["seen"]), state["golden"]
        egg.catch_up(state, self.now, WEIGHTS, random.Random(7))
        live = state["history"][egg.hour_key(self.now)]
        self.assertEqual(set(state["seen"]), seen | ({live} - {egg.GOLDEN}))
        self.assertEqual(state["golden"], gold + (live == egg.GOLDEN))

    def test_recorded_hours_are_kept(self):
        key = egg.hour_key(START.replace(hour=9))
        state = {"history": {key: "🦄"}}
        egg.catch_up(state, self.now, WEIGHTS, random.Random(8))
        self.assertEqual(state["history"][key], "🦄")

    def test_replays_run_newest_first_through_yesterday_daytime_only(self):
        state = {}
        egg.catch_up(state, self.now, WEIGHTS, random.Random(9))
        hours = [t for t, _ in egg.replays(state, self.now)]
        self.assertEqual(hours[0], START.replace(hour=19))
        self.assertEqual(hours[-1], START.replace(hour=7) - timedelta(days=1))
        self.assertEqual(hours, sorted(hours, reverse=True))
        self.assertTrue(all(t.hour >= 7 for t in hours))


class Names(unittest.TestCase):
    def test_every_animal_has_its_own_name(self):
        self.assertTrue(set(egg.LORE) <= set(egg.NAMES))
        self.assertEqual(len(set(egg.NAMES.values())), len(egg.NAMES))

    def test_popup_names_the_hatch_and_the_last_one(self):
        t = START.replace(hour=14, minute=1)
        state = {"history": {egg.hour_key(t): "🦝"}}
        self.assertTrue(egg.frame(state, t, "🦝")["tooltip"].startswith("Trash Panda"))
        later = egg.frame(state, t.replace(minute=30), "🦝")["tooltip"]
        self.assertIn("Last hatch: 🦝 Trash Panda, 2 o'clock", later)


class SavedLines(unittest.TestCase):
    """Lines changed in the wizard override hers one animal at a time."""

    def test_without_a_saved_file_her_lines_stand(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(egg.load_lore(Path(d) / "lore.json"), egg.LORE)

    def test_a_saved_line_replaces_only_its_animal(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "lore.json"
            f.write_text(json.dumps({"🐸": "Ribbit, new.", "🐢": "", "👽": "not an animal here"}))
            lore = egg.load_lore(f)
            self.assertEqual(lore["🐸"], "Ribbit, new.")
            self.assertEqual(lore["🐢"], egg.LORE["🐢"])  # an emptied line falls back to hers
            self.assertNotIn("👽", lore)
            self.assertEqual(lore["🦄"], egg.LORE["🦄"])
            t = START.replace(minute=1)
            self.assertIn("\n\nRibbit, new.", egg.frame({}, t, "🐸", lore)["tooltip"])

    def test_wizard_saves_only_changed_lines(self):
        wspec = importlib.util.spec_from_file_location("eggclock_wizard", SCRIPT.with_name("eggclock-wizard.py"))
        wiz = importlib.util.module_from_spec(wspec)
        wspec.loader.exec_module(wiz)
        self.assertEqual(wiz.DEFAULT_LORE, egg.LORE)
        with tempfile.TemporaryDirectory() as d:
            wiz.LORE_JSON = Path(d) / "eggclock" / "lore.json"
            wiz.save_sayings(dict(egg.LORE, **{"🐸": "Ribbit, new."}))
            self.assertEqual(json.loads(wiz.LORE_JSON.read_text()), {"🐸": "Ribbit, new."})
            wiz.save_sayings(dict(egg.LORE))  # everything reset
            self.assertEqual(json.loads(wiz.LORE_JSON.read_text()), {})

            wiz.LORE_JSON.write_text(json.dumps({"🦄": {"animal": "🐉", "line": "Roar."}, "extra": {"🐙": "Hugs."}}))
            wiz.save_sayings(dict(wiz.load_current_sayings(), **{"🐸": "Ribbit."}))
            self.assertEqual(json.loads(wiz.LORE_JSON.read_text()),
                             {"🐸": "Ribbit.", "🦄": {"animal": "🐉", "line": "Roar."}, "extra": {"🐙": "Hugs."}})


class ChangedAnimals(unittest.TestCase):
    """My Eggs swaps an egg's animal or adds new eggs."""

    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.file = Path(d.name) / "lore.json"
        eggs, _ = egg.load_eggs(self.file)
        eggs["🦄"] = ("🐉", "Roar.")
        egg.save_eggs(eggs, {"🐙": "Hugs."}, self.file)

    def test_round_trip(self):
        eggs, extra = egg.load_eggs(self.file)
        self.assertEqual((eggs["🦄"], extra), (("🐉", "Roar."), {"🐙": "Hugs."}))
        lore = egg.load_lore(self.file)
        self.assertEqual((lore["🐉"], lore["🐙"], len(lore)), ("Roar.", "Hugs.", len(egg.LORE) + 1))
        self.assertNotIn("🦄", lore)

    def test_a_swapped_animal_keeps_the_rarity_and_an_extra_is_common(self):
        weights = egg.load_rarity(lore_file=self.file)
        self.assertEqual((weights["🐉"], weights["🐙"]), (1, 10))
        self.assertNotIn("🦄", weights)

    def test_an_animal_swapped_out_after_hatching_still_shows(self):
        lore = egg.load_lore(self.file)
        f = egg.frame({"seen": ["🦄", "🐸"]}, START.replace(minute=1), "🦄", lore)
        self.assertIn(egg.LORE["🦄"], f["tooltip"])
        self.assertIn(f"found 1/{len(lore)}", f["tooltip"])

    def test_a_damaged_file_falls_back_to_hers(self):
        for text in ("[1]", "{", '{"extra": 3, "🐸": 4}'):
            self.file.write_text(text)
            self.assertEqual(egg.load_eggs(self.file)[1], {})
            self.assertEqual(egg.load_lore(self.file)["🦄"], egg.LORE["🦄"])


if __name__ == "__main__":
    unittest.main()
