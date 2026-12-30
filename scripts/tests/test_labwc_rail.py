"""home/labwc/rail.py: one process, many feeds."""
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

RAIL = Path(__file__).resolve().parents[2] / "home/labwc/rail.py"


class Rail(unittest.TestCase):
    def setUp(self):
        self.dir = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def run_feeds(self, feeds):
        (self.dir / "feeds").write_text(json.dumps(feeds))
        p = subprocess.Popen([sys.executable, RAIL, self.dir / "feeds", self.dir], stderr=subprocess.DEVNULL)
        self.addCleanup(p.wait)
        self.addCleanup(p.kill)

    def wait(self, name, want):
        end = time.monotonic() + 8
        while time.monotonic() < end:
            try:
                got = json.loads((self.dir / f"{name}.json").read_text())
                if want in got["text"]:
                    return got
            except OSError:
                pass
            time.sleep(0.05)
        self.fail(f"{name} never showed {want}")

    def test_stream_script_shows_each_line(self):
        s = self.dir / "vol.py"
        s.write_text("import json,sys,time\nfor v in (10, 20):\n"
                     "    print(json.dumps({'text': f'X {v}%', 'class': sys.argv[1]}), flush=True); time.sleep(.5)\ntime.sleep(60)")
        self.run_feeds({"volume": {"script": str(s), "args": ["muted"]}})
        self.wait("volume", ">10<")
        got = self.wait("volume", ">20<")
        self.assertEqual(got["class"], "dim")
        self.assertIn(">20<", got["alt"])
        self.assertNotIn("\n", got["alt"])

    def test_interval_command_reruns(self):
        n = self.dir / "n"
        cmd = f"echo x >> {n}; echo '{{\"text\": \"B '$(wc -l < {n})'0%\"}}'"
        self.run_feeds({"battery": {"cmd": ["sh", "-c", cmd], "interval": 0.2}})
        self.wait("battery", ">30<")

    def test_crash_restarts_and_leaves_the_others_alone(self):
        n, bad = self.dir / "n", self.dir / "bad.py"
        bad.write_text(f"open({str(n)!r}, 'a').write('x')\nraise ValueError")
        self.run_feeds({"sqlch": {"script": str(bad)},
                        "volume": {"cmd": ["sh", "-c", "echo '{\"text\": \"X 5%\"}'; sleep 60"]}})
        self.wait("volume", ">5<")
        self.wait("sqlch", "·")
        end = time.monotonic() + 6
        while n.read_text() != "xx" and time.monotonic() < end:
            time.sleep(0.1)
        self.assertEqual(n.read_text(), "xx")


if __name__ == "__main__":
    unittest.main()
