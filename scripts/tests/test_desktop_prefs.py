#!/usr/bin/env python3
"""Run: python3 scripts/tests/test_desktop_prefs.py"""
import importlib.util
import json
import os
import re
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TMP = Path(tempfile.mkdtemp(prefix="desktop-prefs-"))
os.environ["XDG_CURRENT_DESKTOP"] = "niri"  # the swaync paths; Pinnacle has its own test
for var in ("XDG_STATE_HOME", "XDG_CONFIG_HOME", "XDG_RUNTIME_DIR"):
    os.environ[var] = str(TMP / var)
spec = importlib.util.spec_from_file_location(
    "desktop_prefs", Path(__file__).resolve().parents[1] / "desktop-prefs.py")
dp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dp)

SWAYNC = json.dumps({"timeout": 5, "timeout-low": 3, "timeout-critical": 0,
                     "notification-visibility": {"tether": {"state": "ignored"}}})


def listener(cmd, t):
    return f"listener {{\n  on-timeout={cmd}\n  timeout={t}\n}}\n"


HYPR = "general {\n  before_sleep_cmd=loginctl lock-session\n}\n\n" + "\n".join([
    listener("/nix/store/x-idle-dim dim", 240),
    listener("pidof hyprlock || /nix/store/x-launcher", 480),
    listener("/nix/store/x-idle-screen-off", 600),
    listener("/nix/store/x-hypridle-quit-guard", 1080)])


class Prefs(unittest.TestCase):
    def setUp(self):
        dp.PREFS.unlink(missing_ok=True)
        for n, text in (("swaync", SWAYNC), ("hypridle", HYPR)):
            dp.write(dp.BASE[n], text)
        p = mock.patch.object(dp.subprocess, "run")
        self.run = p.start()
        self.addCleanup(p.stop)
        o = mock.patch.object(dp, "uses_overlay", return_value=True)
        o.start()
        self.addCleanup(o.stop)

    def test_nothing_saved_changes_nothing(self):
        self.assertEqual(dp.render("hypridle").read_text(), HYPR)
        self.assertEqual(json.loads(dp.render("swaync").read_text()), json.loads(SWAYNC))

    def test_labwc_panel_opens_beside_the_bar(self):
        f = dp.STATE / "labwc-prefs.json"
        self.addCleanup(f.unlink, missing_ok=True)
        with mock.patch.dict(os.environ, XDG_CURRENT_DESKTOP="labwc"):
            for text, side in (("[]", "left"), ('{"bar": "bottom"}', "right"), ('{"bar": "left"}', "left")):
                dp.write(f, text)
                self.assertEqual(json.loads(dp.render("swaync").read_text())["control-center-positionX"], side)

    def test_lock_moves_dim_and_quit_with_it(self):
        dp.main(["set", "lock", "120"])
        t = dp.base_times(dp.TARGET["hypridle"].read_text())
        self.assertEqual(t, {"dim": 105, "lock": 120, "off": 600, "quit": 720})
        self.assertIn("before_sleep_cmd=loginctl lock-session", dp.TARGET["hypridle"].read_text())

    def test_surface_hold_follows_its_listener(self):
        base = listener("if [ -x /p/lock-sync ]; then exec /p/lock-sync hold dim 240 -- /nix/store/x-idle-dim dim;"
                        " else /nix/store/x-idle-dim dim; fi", 240)
        out = dp.hypridle_config(base, {"dim": 90})
        self.assertIn("lock-sync hold dim 90 --", out)
        self.assertIn("timeout=90", out)

    def test_labwc_listeners_keep_their_own_times(self):
        base = "\n".join(listener(cmd, n) for cmd, n in (
            ("/x/bin/brightnessctl -s s 10%", 300), ("loginctl lock-session", 900), ("/x/bin/wlopm --off '*'", 960)))
        self.assertEqual(dp.hypridle_config(base, {}), base)
        self.assertEqual(dp.base_times(dp.hypridle_config(base, {"lock": 600})), {"dim": 300, "lock": 600, "off": 960})

    def test_no_lock_listener_means_lock_pref_is_ignored(self):
        base = listener("/x-idle-dim dim", 240)
        self.assertEqual(dp.idle_times(base, {"lock": 60, "dim": 600}), {"dim": 600})

    def test_popup_leaves_urgent_alone(self):
        dp.main(["set", "popup", "20"])
        cfg = json.loads(dp.TARGET["swaync"].read_text())
        self.assertEqual((cfg["timeout"], cfg["timeout-low"], cfg["timeout-critical"]), (20, 12, 0))

    def test_mute_is_exact_and_spares_urgent(self):
        dp.main(["mute", "a.b (c)"])
        vis = json.loads(dp.TARGET["swaync"].read_text())["notification-visibility"]
        self.assertIn("tether", vis)
        mine = [v for k, v in vis.items() if k.startswith("muted")]
        self.assertEqual({v["urgency"] for v in mine}, {"Low", "Normal"})
        self.assertTrue(re.search(mine[0]["app-name"], "a.b (c)"))
        self.assertFalse(re.search(mine[0]["app-name"], "axb (c)"))
        self.assertEqual(dp.MUTED.read_text(), "a.b (c)\n")
        dp.main(["unmute", "a.b (c)"])
        self.assertEqual(dp.MUTED.read_text(), "")

    def niri_input(self):
        p = dp.CONFIG / "niri/input.kdl"
        return p.read_text() if p.exists() else ""

    def test_input_defaults_match_the_niri_config(self):
        kdl = (Path(__file__).resolve().parents[2] / "home/niri/config.kdl.nix").read_text()
        block = kdl[kdl.index("\ninput {"):]
        block = block[:block.index("\n}")]
        self.assertIn(f"repeat-delay {dp.INPUT['key-delay']}\n", block)
        self.assertIn(f"repeat-rate {dp.INPUT['key-rate']}\n", block)

        def words(name):
            body = block[block.index(f"{name} {{"):]
            return {" ".join(x.split()) for x in body[:body.index("}")].splitlines()[1:] if x.strip()}
        # every option here must be reproduced, or a changed section would drop it
        self.assertEqual(words("touchpad"), {"tap", "natural-scroll", f"scroll-factor {dp.PAD_SCROLL}"})
        self.assertEqual(words("mouse"), {"accel-speed 0.0"})

    def test_touchpad_change_keeps_the_rest_of_the_section(self):
        dp.write(dp.CONFIG / "niri/config.kdl", "")
        self.run.return_value.returncode = 0
        dp.main(["set", "pad-tap", "0"])
        text = self.niri_input()
        self.assertIn("scroll-factor 0.6", text)
        self.assertIn("natural-scroll", text)
        self.assertNotIn("tap\n", text)
        self.assertNotIn("mouse", text)
        dp.main(["set", "pointer-speed", "-40"])
        # niri keeps separate speeds; one choice must reach both
        self.assertEqual(self.niri_input().count("accel-speed -0.4"), 2)
        self.assertIn("scroll-factor 0.6", self.niri_input())
        dp.main(["reset-input"])
        self.assertEqual((self.niri_input(), dp.load()), ("", {"muted": []} if "muted" in dp.load() else {}))

    def test_rejected_input_changes_nothing(self):
        dp.write(dp.CONFIG / "niri/config.kdl", "")
        (dp.CONFIG / "niri/input.kdl").unlink(missing_ok=True)
        self.run.return_value.returncode = 1
        with self.assertRaises(SystemExit):
            dp.main(["set", "key-rate", "20"])
        self.assertEqual((self.niri_input(), dp.load()), ("", {}))

    def swaync_run(self, *overlay):
        """Run a popup change with uses_overlay() answering in turn."""
        with mock.patch.object(dp, "uses_overlay", side_effect=overlay):
            dp.main(["set", "popup", "8"])
        return [c.args[0] for c in self.run.call_args_list]

    def test_pinnacle_leaves_swaync_alone(self):
        with mock.patch.dict(os.environ, {"XDG_CURRENT_DESKTOP": "pinnacle"}), \
                mock.patch.object(dp.subprocess, "run") as run:
            dp.reload_swaync()
        run.assert_not_called()

    def test_swaync_on_the_overlay_only_reloads(self):
        self.assertEqual(self.swaync_run(True), [["swaync-client", "-R"]])

    def test_swaync_off_the_overlay_restarts(self):
        self.assertEqual(self.swaync_run(False, True),
                         [["systemctl", "--user", "restart", "swaync.service"]])

    def test_swaync_still_off_the_overlay_is_an_error(self):
        with self.assertRaises(SystemExit) as e:
            self.swaync_run(False, False)
        self.assertIn("aren't reading", str(e.exception))

    def test_awake_toggle_and_repeat_on(self):
        self.run.return_value.returncode = 0
        dp.main(["awake", "on"])
        self.assertEqual(self.run.call_count, 1)  # already on: only the check
        dp.main(["awake", "toggle"])
        self.assertIn("stop", self.run.call_args.args[0])
        self.run.return_value.returncode = 3
        dp.main(["awake", "toggle"])
        self.assertEqual(self.run.call_args.args[0][0], "systemd-run")

    def test_out_of_range_refused(self):
        for bad in ("0", "-5", "99999", "x", "²"):
            with self.assertRaises(SystemExit):
                dp.main(["set", "lock", bad])
        self.assertEqual(dp.load(), {})

    def test_damaged_prefs_fall_back(self):
        for bad in ("[", "[]", '{"lock": "soon", "muted": 4, "dim": true}'):
            dp.write(dp.PREFS, bad)
            self.assertEqual(dp.render("hypridle").read_text(), HYPR)

    def test_effective_reports_base_until_set(self):
        self.assertEqual((dp.effective("lock"), dp.effective("popup"), dp.effective("history")), (480, 5, 100))

    def test_idle_change_keeps_a_stopped_timer_stopped(self):
        dp.main(["set", "dim", "60"])
        self.assertIn("try-restart", self.run.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
