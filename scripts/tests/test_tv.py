#!/usr/bin/env python3
"""Fixture tests for scripts/tv.py: temp media, lists and lineup, with fake
yt-dlp and ffprobe. Nothing hits the network or the real lineup."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "tv.py"
PL = "https://youtube.com/playlist?list=PL1"

FAKE_YTDLP = r"""#!/usr/bin/env python3
import os, sys
from pathlib import Path
a = sys.argv[1:]
if "--flat-playlist" in a:
    if "-I" in a: print("A Playlist")
    else: print(os.environ.get("ROWS", "v1\t1\tOne\t90\nv2\t2\tTwo\t90"))
    sys.exit()
with open(os.environ["LOG"], "a") as f: print(a[-1], file=f)
if "--simulate" not in a:
    out = a[a.index("-o") + 1].replace("%(title)s", "Clip").replace("%(ext)s", "mkv")
    Path(out).write_text("x")
"""


class Tv(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.t = Path(tmp.name)
        for d in ("bin", "lists", "media/bumpers/kids/crafts", "media/television"):
            (self.t / d).mkdir(parents=True)
        for name, text in (("yt-dlp", FAKE_YTDLP), ("ffprobe", "#!/bin/sh\necho 600\n")):
            (self.t / "bin" / name).write_text(text)
            (self.t / "bin" / name).chmod(0o755)
        (self.t / "media/bumpers/kids/crafts/a.mkv").write_text("x")
        for name in ("nh", "git"):
            (self.t / "bin" / name).write_text(f'#!/bin/sh\necho {name} "$@" >> "{self.t}/ran"\n'
                                               f'[ "$4" = --show-current ] && echo wip\n'
                                               f'[ "$3" = status ] && echo " M lineup.json"\n'
                                               f'[ {name} = git ] || exit ${{NH_RC:-0}}\nexit 0\n')
            (self.t / "bin" / name).chmod(0o755)
        (self.t / "repo/modules").mkdir(parents=True)
        self.lineup = self.t / "repo/modules/lineup.json"
        block = {"pattern": ["main", "crafts"], "pad": "songs"}
        self.lineup.write_text(json.dumps({
            "channels": {
                "2": {"name": "Science!", "blocks": [
                    {"name": "day", "from": 6, "until": 19, "shows": ["Bill Nye", "Gone"], **block},
                    {"name": "night", "from": 19, "until": 30, "shows": ["Gone"], **block}]},
                "4": {"name": "Old Toons", "shows": ["Kept"]},
                "21": {"name": "Movies", "grownups": True, "query": "type:movie"},
                "22": {"name": "Sitcoms", "grownups": True, "shows": ["Cheers"]}},
            "clips": {"crafts": {"folders": ["kids/crafts"], "mins": 5.0},
                      "songs": {"folders": ["x"], "mins": 2.0},
                      "vhsTrailers": {"folders": ["trailers"]}},
            "runtime": {"Bill Nye": {"eps": 1, "mins": 10.0}, "Gone": {"eps": 1, "mins": 10.0}}}))

    def tv(self, *args, stdin="", **env):
        r = subprocess.run([sys.executable, "-I", SCRIPT, *args], input=stdin, text=True, check=False,
                           capture_output=True, env={
                               **os.environ, "PATH": f"{self.t}/bin:{os.environ['PATH']}",
                               "DEST_ROOT": f"{self.t}/media", "TV_ROOT": f"{self.t}/media/television", "GROWN_ROOT": f"{self.t}/grown", "LIST_DIR": f"{self.t}/lists",
                               "LINEUP": str(self.lineup), "LOG": f"{self.t}/log", **env})
        return r.returncode, r.stdout + r.stderr

    def data(self):
        return json.loads(self.lineup.read_text())

    def fetched(self):
        log = self.t / "log"
        return log.read_text().split() if log.exists() else []

    def blocks(self):
        return self.data()["channels"]["2"]["blocks"]

    def show(self, name, title=None, root="media"):
        d = self.t / root / "television" / name / "Season 01"
        d.mkdir(parents=True)
        (d / "S01E01.mkv").write_text("x")
        if title:
            (d.parent / "tvshow.nfo").write_text(f"<tvshow><title>{title}</title></tvshow>")

    def test_help_needs_nothing(self):
        for args in ((), ("help",), ("--help",)):
            rc, out = self.tv(*args)
            self.assertEqual(rc, 0)
            self.assertIn("tv add", out)
        for c in ("add", "show", "clips", "update", "list", "where", "air", "off", "ads", "schedule", "gui", "live"):
            self.assertEqual(self.tv("help", c)[0], 0, c)

    def test_show_downloads_and_airs(self):
        rc, out = self.tv("show", "New Show (2001)", PL, "--on", "science")
        self.assertEqual(rc, 0, out)
        self.assertEqual(len(self.fetched()), 2)
        self.assertEqual([b["shows"][-1] for b in self.blocks()], ["New Show", "New Show"])
        self.assertEqual(self.data()["runtime"]["New Show"], {"eps": 2, "mins": 10.0})
        self.assertIn("tv live", out)

    def test_bad_place_stops_before_downloading(self):
        rc, out = self.tv("show", "New Show (2001)", PL, "--on", "nope")
        self.assertEqual(rc, 1)
        self.assertIn("science", out)
        self.assertEqual(self.fetched(), [])

    def test_new_show_needs_a_year(self):
        rc, out = self.tv("show", "New Show", PL)
        self.assertEqual(rc, 1)
        self.assertIn("year", out)

    def test_clips_new_folder_and_air(self):
        rc, out = self.tv("clips", "kids/space-songs", PL, "--on", "songs")
        self.assertEqual(rc, 0, out)
        self.assertTrue((self.t / "media/bumpers/kids/space-songs/Clip.mkv").exists())
        self.assertEqual(self.data()["clips"]["songs"]["folders"], ["x", "kids/space-songs"])

    def test_clips_existing_folder_found_by_name(self):
        self.assertEqual(self.tv("clips", "crafts", PL)[0], 0)
        self.assertIn("# dest: bumpers/kids/crafts", (self.t / "lists/crafts.txt").read_text())

    def test_clip_folder_name_is_checked(self):
        self.assertEqual(self.tv("clips", "Space Songs", PL)[0], 1)

    def test_new_clip_folder_needs_a_side(self):
        rc, out = self.tv("clips", "space-songs", PL)
        self.assertEqual(rc, 1)
        self.assertIn("kids/space-songs or adults/space-songs", out)
        self.assertEqual(self.fetched(), [])

    def test_adults_clips_stay_off_kids_channels(self):
        d = self.t / "media/bumpers/adults/office"
        d.mkdir(parents=True)
        (d / "a.mkv").write_text("x")
        before = self.lineup.read_text()
        rc, out = self.tv("air", "office", "songs")
        self.assertEqual(rc, 1)
        self.assertIn("Science!", out)
        self.assertEqual(self.lineup.read_text(), before)

    def test_same_name_on_both_sides_asks_which(self):
        for side in ("kids", "adults"):
            d = self.t / f"media/bumpers/{side}/christmas"
            d.mkdir(parents=True)
            (d / "a.mkv").write_text("x")
        self.assertIn("kids/christmas or adults/christmas", self.tv("air", "christmas", "songs")[1])
        self.assertEqual(self.tv("air", "kids/christmas", "songs")[0], 0)

    def test_air_uses_the_nfo_title(self):
        self.show("Frog & Toad (2023)", "Frog and Toad")
        self.assertEqual(self.tv("air", "frog & toad", "science.day")[0], 0)
        self.assertEqual(self.blocks()[0]["shows"][-1], "Frog and Toad")
        self.assertNotIn("Frog and Toad", self.blocks()[1]["shows"])
        self.assertEqual(self.tv("off", "Frog and Toad")[0], 0)
        self.assertEqual(self.blocks()[0]["shows"], ["Bill Nye", "Gone"])

    def test_grownup_show_stays_off_kids_channels(self):
        self.show("Cheers Two (1990)", root="grown")
        before = self.lineup.read_text()
        rc, out = self.tv("air", "Cheers Two", "2")
        self.assertEqual(rc, 1)
        self.assertIn("for kids", out)
        self.assertEqual(self.lineup.read_text(), before)
        self.assertEqual(self.tv("air", "Cheers Two", "sitcoms")[0], 0)

    def test_off_never_empties_a_place(self):
        before = self.lineup.read_text()
        rc, out = self.tv("off", "crafts")
        self.assertEqual(rc, 1)
        self.assertIn("only thing", out)
        self.assertEqual(self.lineup.read_text(), before)

    def test_update_skips_deleted_folders_and_single_videos(self):
        (self.t / "lists/crafts.txt").write_text(f"# dest: bumpers/kids/crafts\nhttps://youtu.be/A\n{PL}&si=z  # x\n")
        (self.t / "lists/gone.txt").write_text(f"# dest: bumpers/kids/gone\n{PL}\n")
        rc, out = self.tv("update")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.fetched(), [f"{PL}&si=z"])
        self.assertIn("skipped gone", out)

    def test_update_by_name_and_new_episode_count(self):
        self.show("Bill Nye (1993)")
        (self.t / "lists/show-bill-nye.txt").write_text(f"# show: Bill Nye (1993)\n{PL}\n")
        rc, out = self.tv("update", "bill nye")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.data()["runtime"]["Bill Nye"]["eps"], 2)

    def test_guided_show(self):
        rc, out = self.tv("add", stdin=f"{PL}\n1\nNew Show (2001)\n2\ny\n1\n1\n")
        self.assertEqual(rc, 0, out)
        self.assertTrue((self.t / "media/television/New Show (2001)/Season 02/New Show - S02E01 - One.mkv").exists())
        self.assertIn("New Show", self.blocks()[1]["shows"])

    def test_guided_show_declined_leaves_nothing(self):
        rc, out = self.tv(PL, stdin="1\nNew Show (2001)\n1\nn\n")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.fetched(), [])
        self.assertEqual(list((self.t / "lists").iterdir()), [])

    def test_guided_clips(self):
        rc, out = self.tv("add", PL, stdin="\nkids/space-songs\n2\n")
        self.assertEqual(rc, 0, out)
        self.assertIn("kids/space-songs", self.data()["clips"]["songs"]["folders"])

    def test_guided_without_answers(self):
        rc, out = self.tv("add")
        self.assertEqual(rc, 1)
        self.assertNotIn("Traceback", out)

    # ---- tv schedule ----

    def wizard(self, *answers, **env):
        return self.tv("schedule", stdin="\n".join(answers) + "\n", **env)

    def test_schedule_quit_changes_nothing(self):
        before = self.lineup.read_text()
        self.assertIn("Nothing changed", self.wizard("")[1])
        # change something, then say no at the end
        rc, out = self.wizard("2", "1", "4", "5pm", "", "", "", "n")
        self.assertEqual(rc, 0, out)
        self.assertIn("Thrown away", out)
        self.assertEqual(self.lineup.read_text(), before)

    def test_schedule_interrupted_saves_nothing(self):
        before = self.lineup.read_text()
        rc, out = self.wizard("2", "1", "4", "5pm")
        self.assertEqual(rc, 1)
        self.assertNotIn("Traceback", out)
        self.assertEqual(self.lineup.read_text(), before)

    def test_schedule_move_a_boundary(self):
        rc, out = self.wizard("2", "1", "4", "5pm", "", "", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual([(b["from"], b["until"]) for b in self.blocks()], [(6, 17), (17, 30)])

    def test_schedule_split_then_remove(self):
        rc, out = self.wizard("2", "2", "5", "1am", "late", "", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual([(b["name"], b["from"], b["until"]) for b in self.blocks()],
                         [("day", 6, 19), ("night", 19, 25), ("late", 25, 30)])
        self.wizard("2", "1", "6", "", "", "y", "n")
        self.assertEqual([(b["name"], b["from"], b["until"]) for b in self.blocks()],
                         [("night", 6, 25), ("late", 25, 30)])

    def test_schedule_split_name_cannot_shadow_a_clip_pool(self):
        rc, out = self.wizard("2", "2", "5", "1am", "crafts", "late", "", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.blocks()[2]["name"], "late")

    def test_schedule_toggle_shows(self):
        self.show("Bill Nye (1993)")
        self.show("Arthur (1996)")
        # 1 Arthur on, 3 Gone off; switching the last show off is refused
        rc, out = self.wizard("2", "1", "1", "1 3", "", "", "", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.blocks()[0]["shows"], ["Bill Nye", "Arthur"])
        self.assertEqual(self.data()["runtime"]["Arthur"], {"eps": 1, "mins": 10.0})
        rc, out = self.wizard("2", "1", "1", "1 2", "", "1", "", "", "", "", "y", "n")
        self.assertIn("at least one", out)
        self.assertEqual(self.blocks()[0]["shows"], ["Arthur"])

    def test_schedule_between(self):
        rc, out = self.wizard("2", "1", "2", "2 1", "2", "1", "", "", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.blocks()[0]["pattern"], ["main", "main", "songs", "main", "main", "crafts"])
        self.assertNotIn("vhsTrailers", out)

    def test_schedule_clears_deleted_shows_but_never_empties(self):
        self.show("Bill Nye (1993)")
        self.show("Kept (2000)")
        self.show("Cheers (1982)", root="grown")
        rc, out = self.wizard("c", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.blocks()[0]["shows"], ["Bill Nye"])
        self.assertEqual(self.blocks()[1]["shows"], ["Gone"])
        self.assertIn("science.night would have nothing left", out)

    def test_unmounted_library_is_not_deleted_shows(self):
        self.show("Bill Nye (1993)")
        self.assertNotIn("clear out", self.wizard("")[1])

    def test_schedule_new_and_removed_channel(self):
        self.show("Arthur (1996)")
        rc, out = self.wizard("n", "Arthur All Day", "n", "", "1", "", "n", "1", "1", "1", "4", "x", "y", "", "y", "n")
        self.assertEqual(rc, 0, out)
        self.assertEqual(self.data()["channels"]["1"],
                         {"name": "Arthur All Day", "shows": ["Arthur"], "pattern": ["main", "crafts"]})
        self.assertNotIn("4", self.data()["channels"])
        self.assertIn("/schedules/1.yaml", out)

    def test_live_commits_only_after_a_good_rebuild(self):
        rc, out = self.tv("live", NH_RC="1")
        self.assertEqual(rc, 1)
        self.assertNotIn("git", (self.t / "ran").read_text())
        rc, out = self.tv("live")
        self.assertEqual(rc, 0, out)
        self.assertIn("On air, and committed", out)
        commit = [x for x in (self.t / "ran").read_text().splitlines() if " commit " in x]
        self.assertEqual(len(commit), 1)
        self.assertTrue(commit[0].endswith(f"-- {self.lineup} {self.t}/lists"), commit)


if __name__ == "__main__":
    unittest.main()
