import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import quivr_health as qh
from quivr_cards import CARD_WIDTH, render_card, vlen
from quivr_view import Colours

C = Colours()
NOW = 1_800_000_000


def read(*lines, reader=None):
    r = reader or qh.HealthReader()
    out = None
    for line in ("@health 1", *lines, "@end"):
        out = r.feed(line + "\n") or out
    return out


def by_label(items):
    return {i.label: i for i in items}


class Live(unittest.TestCase):
    def test_clean_host(self):
        items, msgs = read("failed 0", "errors 0", "reboot 0", "smart /dev/sda pass life=44 crc=49 bad=0", "btrfs / 0")
        self.assertEqual({i.sev for i in items}, {qh.OK})
        self.assertEqual(msgs, [])
        self.assertIn("44% life left", by_label(items)["sda"].text)

    def test_findings(self):
        items, msgs = read("failed 1 a.service", "errors 30", "errmsg 5 boom", "reboot 1",
                           "smart /dev/sda fail life=5 crc= bad=2", "btrfs /srv 4")
        got = by_label(items)
        self.assertEqual(got["units"].sev, qh.WARN)
        self.assertEqual(got["journal"].sev, qh.WARN)
        self.assertEqual(got["kernel"].sev, qh.WARN)
        self.assertEqual(got["sda"].sev, qh.BAD)
        self.assertEqual(got["btrfs /srv"].sev, qh.BAD)
        self.assertEqual(msgs, ["5 boom"])

    def test_unreadable_is_unknown_not_a_crash(self):
        items, _ = read("failed ?", "errors x", "smart /dev/sda noroot", "btrfs / noroot", "mystery 1")
        self.assertEqual({i.sev for i in items}, {qh.UNKNOWN})
        self.assertIsNone(qh.worst(items))

    def test_crc_only_warns_when_it_grows(self):
        r = qh.HealthReader()
        items, _ = read("smart /dev/sda pass life= crc=49 bad=0", reader=r)
        self.assertEqual(items[0].sev, qh.OK)
        items, _ = read("smart /dev/sda pass life= crc=50 bad=0", reader=r)
        self.assertEqual(items[0].sev, qh.WARN)
        self.assertIn("50 (+1)", items[0].text)


class Ops(unittest.TestCase):
    FLEET = {"head_ref": "wip", "hosts": [
        {"host": "pi", "rev": "abcdef0123-dirty", "dirty": True, "drift": 7, "built_age_s": 3600, "undervolt": False}]}
    REPORT = {"generated_at": NOW - 3600, "hosts": {"pi": {"status": "ok", "grade": "B", "new": [
        {"level": "warn", "section": "CPU", "text": "busy"}]}, "surface": {"status": "unreachable"}},
        "phases": {"backups": {"details": ["ok: key-escrow surface: 28d old", "warn: btrbk home: 9d old"]}}}

    def test_drift_audit_and_backups(self):
        got = by_label(qh.ops_items("pi", self.FLEET, self.REPORT, None, NOW))
        self.assertEqual(got["deployed"].text, "wip@abcdef0 (dirty), 7 behind")
        self.assertEqual(got["CPU"].sev, qh.WARN)
        self.assertNotIn("btrbk home", got)
        self.assertEqual(by_label(qh.ops_items("desktop", None, self.REPORT, True, NOW))["btrbk home"].sev, qh.WARN)
        self.assertIn("key-escrow surface", by_label(qh.ops_items("surface", None, self.REPORT, None, NOW)))

    def test_missing_files(self):
        self.assertEqual({i.sev for i in qh.ops_items("pi", None, None, None, NOW)}, {qh.UNKNOWN})


class View(unittest.TestCase):
    def summary(self, *items, age=5):
        return qh.Summary([qh.Item(*i) for i in items], [], [], age)

    def test_feed(self):
        clear = self.summary((qh.OK, "units", "none failed", 1))
        self.assertIn("all clear", qh.feed_lines({"a": clear}, None, NOW, C, 5)[0])
        self.assertIn("checking", qh.feed_lines({"a": self.summary(age=None)}, None, NOW, C, 5)[0])
        s = self.summary((qh.WARN, "x", "w", 1), (qh.BAD, "y", "b", 1))
        lines = qh.feed_lines({"a": s}, None, NOW, C, 1)
        self.assertIn("a · y: b", lines[0])
        self.assertIn("1 more", lines[1])

    def test_stale_is_marked(self):
        s = self.summary((qh.WARN, "x", "w", 1), age=999)
        self.assertIn("(stale)", s.note())

    def test_card_badge_fits(self):
        row = {"cpu": 1, "mem_used": 1, "mem_total": 9, "load": 0.1, "temp": None, "rx": 0, "tx": 0, "disk": 1, "up": 9, "cpus": 1}
        s = self.summary((qh.BAD, "units", "x" * 200, 1))
        card = render_card("pi", "up", row, {"cpu": [], "net": []}, C, False, s)
        self.assertEqual(len(card), 5)
        self.assertIn("✖ pi", card[0])
        self.assertTrue(all(vlen(x) <= CARD_WIDTH for x in card))

    def test_tabs(self):
        out = qh.render_tab("pi", 1, self.summary((qh.WARN, "units", "1 failed", 1)), C, 80, 20)
        self.assertIn("[Health]", out)
        self.assertIn("▲ units", out)


class Sampler(unittest.TestCase):
    def test_frame_from_shims(self):
        d = tempfile.mkdtemp()

        def shim(name, body):
            p = os.path.join(d, name)
            with open(p, "w") as f:
                f.write("#!/bin/sh\n" + body)
            os.chmod(p, 0o755)
        shim("systemctl", "echo 'bad.service loaded failed failed Bad thing'\n")
        shim("journalctl", "printf 'boom\\nboom\\nother\\nNo matching connection for device\\n'\n")
        shim("lsblk", "echo '/dev/sda disk'; echo '/dev/zram0 disk'; echo '/dev/sda1 part'\n")
        shim("findmnt", "echo '/dev/x[/@] /'; echo '/dev/x[/@nix] /nix'\n")
        shim("sudo", "case $3 in smart) printf 'SMART overall-health self-assessment test result: PASSED\\n"
             "199 UDMA_CRC 0 1 1 0 Old Always - 49\\n';; *) printf '[/dev/x].write_io_errs 0\\n[/dev/x].read_io_errs 2\\n';; esac\n")
        env = dict(os.environ, PATH=f"{d}:{os.environ['PATH']}", QUIVR_COUNT="1", QUIVR_SYSTEM=d, QUIVR_BOOTED="/nonexistent/x/y")
        out = subprocess.run(["sh", os.path.join(HERE, "..", "quivr-health.sh")], env=env, capture_output=True, text=True, timeout=20, check=True).stdout
        self.assertIn("failed 1 bad.service\n", out)
        self.assertIn("errors 3\nerrmsg 2 boom\n", out)
        self.assertIn("smart /dev/sda pass life= crc=49 bad=0\n", out)
        self.assertEqual(out.count("smart "), 1)
        self.assertIn("btrfs / 2\n", out)
        self.assertNotIn("btrfs /nix", out)
        self.assertTrue(out.endswith("@end\n"))


if __name__ == "__main__":
    unittest.main()
