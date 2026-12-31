"""scripts/toggle.sh: open, close, open again."""
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

TOGGLE = Path(__file__).resolve().parents[1] / "toggle.sh"


class Toggle(unittest.TestCase):
    def setUp(self):
        self.dir = Path(self.enterContext(tempfile.TemporaryDirectory()))
        bin = self.dir / "bin"
        bin.mkdir()
        # systemd-run without a session bus: drop its options and run the command.
        self.script(bin / "systemd-run", 'while [ "$1" != -- ]; do shift; done; shift; exec "$@"')
        self.script(bin / "wlrctl", f'[ "$2" = find ] && exec test -e {self.dir}/window; rm {self.dir}/window')
        self.menu = self.script(self.dir / "menu", f'echo $$ >> {self.dir}/runs; sleep 60 & echo $! > {self.dir}/child; wait')
        self.env = {**os.environ, "XDG_RUNTIME_DIR": str(self.dir), "PATH": f"{bin}:{os.environ['PATH']}"}
        self.addCleanup(subprocess.run, ["pkill", "-f", str(self.menu)], check=False)

    def script(self, path, body):
        path.write_text(f"#!/usr/bin/env bash\n{body}\n")
        path.chmod(0o755)
        return path

    def toggle(self, *args):
        subprocess.run([TOGGLE, *args], env=self.env, check=True, timeout=5)

    def until(self, check):
        end = time.monotonic() + 5
        while not check():
            self.assertLess(time.monotonic(), end)
            time.sleep(0.02)

    def runs(self):
        f = self.dir / "runs"
        return f.read_text().split() if f.exists() else []

    def alive(self, pid):
        try:
            return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] != "Z"
        except OSError:
            return False

    def test_opens_closes_with_children_and_opens_again(self):
        self.toggle(self.menu)
        self.until(lambda: (self.dir / "child").exists() and (self.dir / "child").read_text().strip())
        child = (self.dir / "child").read_text().strip()
        self.toggle(self.menu)
        self.until(lambda: not self.alive(self.runs()[0]) and not self.alive(child))
        self.assertEqual(len(self.runs()), 1)
        self.toggle(self.menu)
        self.until(lambda: len(self.runs()) == 2)
        self.toggle(self.menu)

    def test_reopens_after_it_closed_itself(self):
        once = self.script(self.dir / "once", f"echo x >> {self.dir}/runs")
        for n in (1, 2):
            self.toggle(once)
            self.until(lambda n=n: len(self.runs()) == n)
            time.sleep(0.1)

    def test_other_arguments_are_another_thing(self):
        self.toggle(self.menu, "a")
        self.toggle(self.menu, "b/c")
        self.until(lambda: len(self.runs()) == 2)
        self.toggle(self.menu, "a")
        self.until(lambda: sum(map(self.alive, self.runs())) == 1)
        self.toggle(self.menu, "b/c")

    def test_window_is_asked_to_close(self):
        (self.dir / "window").touch()
        self.toggle("-w", "org.app", self.menu)
        self.assertFalse((self.dir / "window").exists())
        self.assertEqual(self.runs(), [])
        self.toggle("-w", "org.app", self.menu)
        self.until(lambda: len(self.runs()) == 1)


if __name__ == "__main__":
    unittest.main()
