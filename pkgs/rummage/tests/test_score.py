import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import score as S

NOW = 1_800_000_000
def row(i, **k):
    return {"id": i, "cat": "office", "installs": 500, "love": 1.0, "popcon": None, "added": 0, "released": NOW - 90 * S.DAY,
            "version": "1.0", "latest": "1.0", "maintainers": 1} | k

class Score(unittest.TestCase):
    def test_missing_is_not_zero(self):
        self.assertEqual(S.mean([(None, 9), (0.5, 1)]), 0.5)
    def test_currency(self):
        self.assertEqual(S.currency("3.2.8", "v3.2.8"), 1.0)
        self.assertEqual(S.currency("3.1", "3.2"), 0.7)
        self.assertEqual(S.currency("2.9", "3.0"), 0.3)
        self.assertIsNone(S.currency("3.2", "2026.1"))
        self.assertIsNone(S.currency("unstable", "1.0"))
        self.assertIsNone(S.currency("1.5.1", "45dbe5b"))
        self.assertIsNone(S.currency("0-unstable-2024-07-20", "1.4.0"))
    def test_stale_release_notes_are_unknown(self):
        out = S.score([row("k", version="10.0.1", latest="4.0", released=NOW - 5500 * S.DAY)], NOW)
        self.assertEqual(out["k"]["why"], [])
    def test_placeholder_date_is_unknown(self):  # KiCad's shape
        out = S.score([row("k", added=NOW - 2000 * S.DAY, released=NOW - 5500 * S.DAY)], NOW)
        self.assertEqual(out["k"]["why"], [])
    def test_unmeasured_popcon_is_unknown(self):  # VLC's shape
        self.assertIsNone(S.usage({"inst": 45353, "vote": 136, "unknown": 43841}))
    def test_few_favorites_stay_near_typical(self):
        apps = [{"app_id": str(n), "favorites_count": n // 100, "installs_last_month": n,
                 "added_at": NOW - 900 * S.DAY} for n in range(200, 9000, 200)]
        apps.append({"app_id": "tiny", "favorites_count": 3, "installs_last_month": 110, "added_at": NOW - 900 * S.DAY})
        self.assertLess(S.affection(apps, NOW)["tiny"], 1.5)
    def test_loved_and_obscure_beats_famous(self):
        out = S.score([row("gem", love=3.0, installs=300), row("big", installs=90000), row("mid"), row("dead", released=NOW - 3000 * S.DAY)], NOW)
        self.assertEqual(max(out, key=lambda i: out[i]["g"]), "gem")
        self.assertIn("No release in 8 years", out["dead"]["why"])
    def test_old_game_is_not_nagged(self):
        out = S.score([row("g", cat="game", released=NOW - 3000 * S.DAY)], NOW)
        self.assertEqual(out["g"]["why"], [])
    def test_too_small_to_say(self):
        self.assertIsNone(S.score([row("x", love=None)], NOW)["x"]["g"])

unittest.main()
