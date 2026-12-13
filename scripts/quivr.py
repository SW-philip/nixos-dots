#!/usr/bin/env python3
"""quivr: live per-host stats over ssh. Design: docs/superpowers/specs/2026-10-06-quivr-design.md
and 2026-10-06-quivr-detail-design.md"""
import json
import os
import select
import shutil
import subprocess
import sys
import termios
import threading
import time
import tty

from quivr_cards import History, render_frame
from quivr_detail import FrameReader, handle_key, parse_key, render_detail
from quivr_health import (
    HealthReader,
    Summary,
    feed_lines,
    load_json,
    ops_items,
    render_tab,
    worst,
)
from quivr_view import make_colours, parse_sample

HERE = os.path.dirname(os.path.abspath(__file__))
HOSTS = os.environ.get("QUIVR_HOSTS", "desktop surface retro pi").split()
SAMPLER = os.environ.get("QUIVR_SAMPLER", os.path.join(HERE, "quivr-sampler.sh"))
DETAIL = os.environ.get("QUIVR_DETAIL", os.path.join(HERE, "quivr-detail.sh"))
HEALTH = os.environ.get("QUIVR_HEALTH", os.path.join(HERE, "quivr-health.sh"))
FLEET_STATUS = os.environ.get("QUIVR_FLEET", os.path.expanduser("~/.cache/fleet-status.json"))
REPORT = os.environ.get("QUIVR_REPORT", os.path.expanduser("~/.local/state/goodnight/report.json"))
DIVERGED = os.path.expanduser("~/.local/state/tree-sync-diverged")
FEED_LINES = 6
SSH = os.environ.get("QUIVR_SSH", "ssh")
PALETTE = os.environ.get("QUIVR_PALETTE", os.path.expanduser("~/.config/waybar/palette.sh"))
STALE_S = 4


def _fleet():
    for p in (os.environ.get("FLEET_JSON", "/etc/fleet.json"), os.path.join(HERE, "..", "hosts", "inventory.json")):
        try:
            with open(p) as fh:
                return json.load(fh)
        except OSError:
            pass
    return {}


LOCAL_NAMES = {h["ts"]: name for name, h in _fleet().items()}
# first of btop/htop/top the host has; no single quotes so it survives ssh's remote shell
TOP_SCRIPT = "for t in btop htop top; do command -v $t >/dev/null 2>&1 && exec $t; done; echo no top found; sleep 2"


def is_local(host):
    return LOCAL_NAMES.get(os.uname().nodename.lower()) == host


def top_command(host):
    if is_local(host):
        return ["sh", "-c", TOP_SCRIPT]
    return [SSH, "-t", host, TOP_SCRIPT]


class SampleReader:
    def __init__(self, history):
        self.history = history
        self.first = True

    def new_stream(self):
        self.first = True
        self.history.mark_gap()

    def feed(self, line):
        s = parse_sample(line)
        if s is not None:
            # The sampler's first line spans a 0.2 s window, so its net/cpu are not comparable.
            if not self.first:
                self.history.push(s)
            self.first = False
        return s


class StreamFeed(threading.Thread):
    """Keeps one sampler stream per host alive; `value` is the newest thing its reader produced."""

    def __init__(self, host, script, reader):
        super().__init__(daemon=True)
        self.host = host
        self.script = script
        self.reader = reader
        self.value = None
        self.at = 0.0
        self.lock = threading.Lock()
        self.stopping = threading.Event()
        self.proc = None

    def command(self):
        if is_local(self.host):
            return ["sh", self.script], None
        cmd = [SSH, "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=2",
               "-o", "ServerAliveCountMax=2", self.host, "sh", "-s"]
        return cmd, open(self.script)

    def run(self):
        delay = 2
        while not self.stopping.is_set():
            cmd, stdin = self.command()
            if hasattr(self.reader, "new_stream"):
                self.reader.new_stream()
            try:
                self.proc = subprocess.Popen(cmd, stdin=stdin or subprocess.DEVNULL, stdout=subprocess.PIPE,
                                             stderr=subprocess.DEVNULL, text=True)
                for line in self.proc.stdout:
                    v = self.reader.feed(line)
                    if v is not None:
                        with self.lock:
                            self.value, self.at = v, time.time()
                        delay = 2
                self.proc.wait()
            except OSError:
                pass
            finally:
                if stdin:
                    stdin.close()
            self.stopping.wait(delay)
            delay = min(15, delay * 2)

    def latest(self):
        with self.lock:
            return self.value, self.at

    def close(self):
        self.stopping.set()
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()


class HostFeed(StreamFeed):
    def __init__(self, host):
        self.history = History()
        super().__init__(host, SAMPLER, SampleReader(self.history))

    def row(self, now):
        s, at = self.latest()
        state = "up" if s is not None and now - at <= STALE_S else "wait"
        return (self.host, state, s if state == "up" else None, self.history.snapshot())


class DetailFeed(StreamFeed):
    def __init__(self, host):
        super().__init__(host, DETAIL, FrameReader())


class HealthFeed(StreamFeed):
    def __init__(self, host):
        super().__init__(host, HEALTH, HealthReader())

    def summary(self, now, snaps):
        value, at = self.latest()
        live, msgs = value if value else ((), ())
        fleet, report = snaps
        # tree-sync's marker only describes the machine quivr runs on
        diverged = os.path.exists(DIVERGED) if is_local(self.host) else None
        return Summary(live, ops_items(self.host, fleet, report, diverged, now), msgs, now - at if value else None)


def snapshots():
    return load_json(FLEET_STATUS), load_json(REPORT)


def by_severity(health):
    """Host indexes in display order: worst first, otherwise as configured."""
    return sorted(range(len(HOSTS)), key=lambda i: -health[HOSTS[i]].sev)


def wait_for(feed, seconds=6):
    deadline = time.time() + seconds
    while time.time() < deadline and feed.latest()[0] is None:
        time.sleep(0.1)


def run_once(feeds, healths, c):
    deadline = time.time() + 6
    for f in feeds:
        wait_for(f, max(0, deadline - time.time()))
    # before the health wait, which would age them past STALE_S
    rows = {f.host: f.row(time.time()) for f in feeds}
    up = [h for h, f in zip(healths, feeds) if f.latest()[0] is not None]
    for h in up:
        wait_for(h, max(0, deadline - time.time()))
    width = shutil.get_terminal_size((120, 24)).columns
    now = time.time()
    snaps = snapshots()
    health = {h.host: h.summary(now, snaps) for h in healths}
    rows = [rows[HOSTS[i]] for i in by_severity(health)]
    print(render_frame(rows, now, c, width, None, health, feed_lines(health, snaps[1], now, c, FEED_LINES, width)))
    return 0


def run_once_detail(host, tab, c):
    if host not in HOSTS or tab not in ("overview", "health", "ops"):
        print(f"quivr: unknown host or tab: {host} {tab}", file=sys.stderr)
        return 2
    if tab != "overview":
        health = HealthFeed(host)
        health.start()
        try:
            if tab == "health":
                wait_for(health, 12)
            size = shutil.get_terminal_size((120, 40))
            print(render_tab(host, 1 if tab == "health" else 2, health.summary(time.time(), snapshots()), c, size.columns, size.lines))
        finally:
            health.close()
        return 0
    feed, overview = DetailFeed(host), HostFeed(host)
    feed.start()
    overview.start()
    try:
        wait_for(feed)
        wait_for(overview, 2)
        frame, at = feed.latest()
        sample, _ = overview.latest()
        mem_kb = sample["mem_total"] if sample else 1
        size = shutil.get_terminal_size((120, 40))
        print(render_detail(host, frame, int(time.time() - at) if frame else 0, mem_kb, c, size.columns, size.lines))
    finally:
        feed.close()
        overview.close()
    return 0


def leave_screen(fd, old):
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
    sys.stdout.write("\x1b[?25h\x1b[?1049l")
    sys.stdout.flush()


def enter_screen(fd):
    tty.setcbreak(fd)
    sys.stdout.write("\x1b[?1049h\x1b[?25l")
    sys.stdout.flush()


def run_top(host, fd, old):
    leave_screen(fd, old)
    try:
        subprocess.run(top_command(host), check=False)
    except OSError as e:
        print(f"quivr: cannot run top on {host}: {e}")
        time.sleep(2)
    enter_screen(fd)


REPO = os.environ.get("QUIVR_REPO", os.path.expanduser("~/nixos"))
# release.sh insists on main, and ship leaves the checkout on wip
ACTION_SCRIPTS = {
    "ship": "scripts/ship.sh",
    "deploy": "scripts/deploy-all.sh",
    "release": "git switch -q main && scripts/release.sh; rc=$?; git switch -q wip; exit $rc",
}


def run_action(name, fd, old):
    """Leave the TUI, confirm, run the script in the repo, wait for a key, come back."""
    leave_screen(fd, old)
    try:
        print(f"quivr: {name}  ({ACTION_SCRIPTS[name]})")
        sys.stdout.write("run it? [y/N] ")
        sys.stdout.flush()
        tty.setcbreak(fd)
        if sys.stdin.read(1).lower() == "y":
            print()
            rc = subprocess.run(["bash", "-c", ACTION_SCRIPTS[name]], cwd=REPO, check=False).returncode
            print(f"\nquivr: {name} exited {rc}  (any key to return)")
        else:
            print("\nskipped  (any key to return)")
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        tty.setcbreak(fd)
        os.read(fd, 64)
    except OSError as e:
        print(f"quivr: cannot run {name}: {e}")
        time.sleep(2)
    enter_screen(fd)


def read_keys(fd):
    data = os.read(fd, 64).decode(errors="ignore")
    if data == "\x1b" and select.select([fd], [], [], 0.05)[0]:
        data += os.read(fd, 64).decode(errors="ignore")
    return data


def draw(text):
    sys.stdout.write("\x1b[H" + text.replace("\n", "\x1b[K\n") + "\x1b[K\x1b[J")
    sys.stdout.flush()


def run_live(feeds, healths, c):
    if not sys.stdin.isatty():
        print("quivr needs a terminal (use --once for a single frame)", file=sys.stderr)
        return 2
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    state = {"mode": "overview", "sel": 0, "tab": 0, "quit": False, "top": False, "action": None}
    detail = None
    try:
        enter_screen(fd)
        while True:
            now = time.time()
            size = shutil.get_terminal_size((120, 24))
            host = HOSTS[state["sel"]]
            snaps = snapshots()
            health = {h.host: h.summary(now, snaps) for h in healths}
            order = by_severity(health)
            if state["mode"] == "detail" and state["tab"]:
                draw(render_tab(host, state["tab"], health[host], c, size.columns, size.lines))
            elif state["mode"] == "detail":
                if detail is None or detail.host != host:
                    if detail:
                        detail.close()
                    detail = DetailFeed(host)
                    detail.start()
                frame, at = detail.latest()
                mem_total = feeds[state["sel"]].row(now)[2]
                mem_kb = mem_total["mem_total"] if mem_total else 1
                draw(render_detail(host, frame, int(now - at) if frame else 0, mem_kb, c, size.columns, size.lines))
            else:
                if detail:
                    detail.close()
                    detail = None
                feed = feed_lines(health, snaps[1], now, c, FEED_LINES, size.columns)
                draw(render_frame([feeds[i].row(now) for i in order], now, c, size.columns,
                                  order.index(state["sel"]), health, feed))
            if not select.select([fd], [], [], 1.0)[0]:
                continue
            pending = read_keys(fd)
            while pending:
                key, pending = parse_key(pending)
                # Cards are drawn worst first, so step through that order, not HOSTS.
                was = state["mode"]
                state = handle_key(dict(state, sel=order.index(state["sel"])), key, len(feeds))
                state["sel"] = order[state["sel"]]
                if was == "overview" and state["mode"] == "detail":
                    finding = worst(health[HOSTS[state["sel"]]].items)
                    state["tab"] = finding.tab if finding else 0
                if state["quit"]:
                    return 0
                if state["top"]:
                    run_top(host, fd, old)
                    pending = ""
                elif state["action"]:
                    run_action(state["action"], fd, old)
                    pending = ""
    except KeyboardInterrupt:
        return 0
    finally:
        if detail:
            detail.close()
        leave_screen(fd, old)


def main(argv):
    c = make_colours(PALETTE)
    if "--once" in argv and "--detail" in argv:
        i = argv.index("--detail")
        tab = argv[argv.index("--tab") + 1] if "--tab" in argv[:-1] else "overview"
        return run_once_detail(argv[i + 1] if i + 1 < len(argv) else "", tab, c)
    feeds = [HostFeed(h) for h in HOSTS]
    healths = [HealthFeed(h) for h in HOSTS]
    for f in feeds + healths:
        f.start()
    try:
        return run_once(feeds, healths, c) if "--once" in argv else run_live(feeds, healths, c)
    finally:
        for f in feeds + healths:
            f.close()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
