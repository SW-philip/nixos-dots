#!/usr/bin/env python3
"""python3 scripts/tests/test_tv_model.py"""
import copy
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import tv_model as m

CLIPS = {"ads": {"folders": ["ads"], "mins": 1.0}, "songs": {"folders": ["songs"], "mins": 3.0}}
LINEUP = {"runtime": {"A": {"eps": 10, "mins": 24.0}}, "clips": CLIPS, "channels": {}}


def day():
    b = {"shows": ["A"], "pattern": ["main", "ads", "ads"], "pad": "songs"}
    return [{"name": "day", "from": 6, "until": 19, **copy.deepcopy(b)}, {"name": "night", "from": 19, "until": 30, **copy.deepcopy(b)}]


class Model(unittest.TestCase):
    def test_cards_round_trip(self):
        p = ["main", "main", "ads", "ads", "ads", "main", "songs"]
        self.assertEqual(m.runs(p), [["main", 2], ["ads", 3], ["main", 1], ["songs", 1]])
        self.assertEqual(m.flat(m.runs(p)), p)

    def test_names(self):
        self.assertEqual(m.pool_label("brainBreaks"), "Brain breaks")
        self.assertEqual(m.pool_key("Old TV commercials!"), "oldTvCommercials")

    def test_day_fills_the_block_exactly(self):
        # 2 h: budget 114 min, rounds of 26 → 4, and no fifth episode fits the 10 left
        items = m.day(LINEUP, {**day()[0], "until": 8})
        self.assertEqual([k for _, k, _ in items], ["main", "ads", "ads"] * 4 + ["pad"])
        self.assertEqual(items[-1], (6 * 60 + 104, "pad", 16))

    def test_movie_block_opens_with_the_film(self):
        items = m.day(LINEUP, {**day()[0], "until": 8, "movie": "type:movie", "movieMins": 90})
        self.assertEqual(items, [(360, "main", 90), (450, "main", 24.0), (474.0, "pad", 6.0)])

    def test_all_day_channel_previews(self):
        self.assertEqual(m.day(LINEUP, {"shows": ["A"]})[1], (6 * 60 + 24, "main", 24))

    def test_edges_stay_an_hour_apart(self):
        b = day()
        m.move_edge(b, 0, 40)
        self.assertEqual((b[0]["until"], b[1]["from"]), (29, 29))
        self.assertFalse(m.move_edge(b, 1, 12))

    def test_split_and_remove_keep_the_day_whole(self):
        b = day()
        self.assertTrue(m.split(b, CLIPS, 0))
        self.assertEqual([(x["name"], x["from"], x["until"]) for x in b], [("day", 6, 12), ("day-2", 12, 19), ("night", 19, 30)])
        b[1]["shows"].append("B")
        self.assertEqual(b[0]["shows"], ["A"])
        m.remove(b, 0)
        self.assertEqual((b[0]["from"], b[-1]["until"]), (6, 30))
        self.assertFalse(m.remove(b[:1], 0))

    def test_use_blocks_keeps_the_settings(self):
        c = {"name": "X", "shows": ["A"], "order": "chronological"}
        m.use_blocks(c, CLIPS, "ads")
        self.assertNotIn("shows", c)
        self.assertEqual(c["blocks"][0], {"name": "all-day", "from": 6, "until": 30, "shows": ["A"], "pattern": ["main"],
                                          "pad": "ads", "order": "chronological"})

    def test_problems(self):
        bad = {"clips": CLIPS, "channels": {"1": {"name": "X", "blocks": [{**day()[0], "shows": [], "pattern": ["gone"]}]}}}
        self.assertEqual(len(m.problems(bad)), 3)
        self.assertEqual(m.problems({"clips": CLIPS, "channels": {"1": {"name": "X", "blocks": day()}}}), [])


if __name__ == "__main__":
    unittest.main()
