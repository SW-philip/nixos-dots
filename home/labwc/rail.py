#!/usr/bin/env python3
"""rail.py <feeds.json> <directory>: every statusFeeds command as a Pinnacle-style rail
icon, glyph over value, each kept in <directory>/<module>.json for waybar to tail.
The rules are home/pinnacle/config/rail/modules.lua's.

One process for all of them. A feed is {"cmd": [...]}, or {"script": path, "args": [...]}
for a Python one, which runs in a fork and so shares this process's memory. With
"interval" it is rerun that many seconds after it ends; without, it streams."""
import gc
import html
import json
import os
import re
import runpy
import selectors
import sys
import time
import traceback
from pathlib import Path

# Not used here: loaded before the fork, so the feed scripts share them.
import random  # noqa: F401
import select  # noqa: F401
import signal  # noqa: F401
import subprocess  # noqa: F401

RESTART = 3  # seconds before a stream that ended starts again

SQUIRREL = "\uf483"


def words(frame):
    return html.unescape(re.sub(r"<[^>]*>", "", str(frame.get("text") or ""))).split()


def classes(frame):
    c = frame.get("class") or []
    return set(c.split() if isinstance(c, str) else c)


def volume(w, c):
    role = "dim" if "muted" in c else "alert" if "full" in c else "text"
    return w[0], w[1].rstrip("%") if len(w) > 1 else None, role


def network(w, c):
    return w[0], None, "alert" if "offline" in c else "dim" if "airplane" in c else "text"


def bluetooth(w, c):
    return w[0], None, "live" if "on" in c else "dim" if "off" in c else "text"


def sqlch(_w, c):
    return SQUIRREL, None, "live" if "playing" in c else "text" if "paused" in c else "dim"


def weather(w, c):
    value = next((re.sub(r"[CF]$", "", x) for x in w[1:] if re.match(r"[-−]?\d", x)), None)
    return w[0], value, "alert" if "warning" in c else "text"


def battery(w, c):
    pct = next((x[:-1] for x in w if re.fullmatch(r"\d+%", x)), None)
    role = "alert" if c & {"critical", "low"} else "live" if w[0] == "↑" else "text"
    return w[-1], pct, role


# Pango sizes are 1024ths of a point: 13824 is 18px, 7680 is 10px.
RULES = {f.__name__: f for f in (volume, network, bluetooth, sqlch, weather, battery)}


def render(module, line):
    try:
        frame = json.loads(line)
        glyph, value, role = RULES[module](words(frame), classes(frame))
    except (ValueError, IndexError, AttributeError):
        return {"text": "·", "alt": "·", "tooltip": "", "class": "dim"}
    text = alt = f"<span size='13824'>{html.escape(glyph)}</span>"
    if value:
        # A lone degree sign would push the digits off the icon's centre line.
        text += f"\n<span size='7680'>{html.escape(value.rstrip('°'))}</span>"
        alt += f" <span size='8448' rise='1792'>{html.escape(value)}</span>"
    return {"text": text, "alt": alt, "tooltip": frame.get("tooltip") or "", "class": role}


class Feed:
    def __init__(self, name, spec, directory):
        self.name, self.spec, self.path = name, spec, directory / f"{name}.json"
        self.due, self.pid, self.buf, self.last = 0.0, 0, b"", None

    def start(self):
        """Run it; returns the pipe its lines arrive on."""
        r, w = os.pipe()
        self.pid, self.buf = os.fork(), b""
        if self.pid:
            os.close(w)
            return r
        status = 1
        try:
            os.dup2(w, 1)
            if "cmd" in self.spec:
                os.execvp(self.spec["cmd"][0], self.spec["cmd"])
            script = os.path.expanduser(self.spec["script"])
            sys.argv = [script, *self.spec.get("args", [])]
            sys.path.insert(0, os.path.dirname(script))
            runpy.run_path(script, run_name="__main__")
            status = 0
        except SystemExit as e:
            status = e.code if isinstance(e.code, int) else int(e.code is not None)
        except BaseException:  # noqa: BLE001 the fork must never return into the parent's loop
            traceback.print_exc()
        finally:
            try:
                sys.stdout.flush()
            finally:
                os._exit(status)

    def read(self, fd):
        """False once the feed has ended."""
        chunk = os.read(fd, 1 << 16)
        self.buf += chunk
        *lines, self.buf = self.buf.split(b"\n")
        if not chunk:
            os.waitpid(self.pid, 0)
            lines.append(self.buf)
            self.due = time.monotonic() + self.spec.get("interval", RESTART)
        lines = [line for line in lines if line.strip()]
        if lines:
            self.show(lines[-1])
        elif not chunk and self.last is None:
            self.show(b"")
        return bool(chunk)

    def show(self, line):
        out = json.dumps(render(self.name, line))
        if out != self.last:
            self.last = out
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(out + "\n")
            os.replace(tmp, self.path)


def main():
    specs, directory = json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2])
    idle = [Feed(name, spec, directory) for name, spec in specs.items()]
    running = selectors.DefaultSelector()
    gc.freeze()  # a collection in a fork would copy every page it looks at
    while True:
        for feed in [f for f in idle if f.due <= time.monotonic()]:
            idle.remove(feed)
            running.register(feed.start(), selectors.EVENT_READ, feed)
        wait = max(0, min(f.due for f in idle) - time.monotonic()) if idle else None
        for key, _ in running.select(wait):
            if not key.data.read(key.fd):
                running.unregister(key.fd)
                os.close(key.fd)
                idle.append(key.data)


if __name__ == "__main__":
    main()
