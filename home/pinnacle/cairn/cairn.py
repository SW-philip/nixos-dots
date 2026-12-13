#!/usr/bin/env python3
"""cairn COMMAND: talk to cairnd.
  watch                    stream state frames ({"down": true} while cairnd is gone)
  dismiss ID | action ID KEY | clear [APP] | read-all
  dnd on|off|toggle | quiet on|off|toggle | center on|off"""
import json
import os
import socket
import sys
import time
from pathlib import Path

SOCK = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp") / "cairn.sock"


def connect():
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(str(SOCK))
    return s


class StdoutGone(Exception):
    """Our reader hung up; distinct from the socket's own BrokenPipeError."""


def out(data):
    try:
        sys.stdout.buffer.write(data)
        sys.stdout.flush()
    except BrokenPipeError as e:
        raise StdoutGone from e


def watch():
    down = False
    fresh = True  # last write ended a line
    while True:
        try:
            with connect() as s:
                s.sendall(b"watch\n")
                for line in s.makefile("rb"):
                    out(line)
                    fresh = line.endswith(b"\n")
                    down = False
        except OSError:
            pass
        if not down:
            # cairnd may have died mid-frame; never glue {"down"} onto its tail
            out((b"" if fresh else b"\n") + json.dumps({"down": True}, separators=(",", ":")).encode()
                + b"\n")
            fresh = True
            down = True
        time.sleep(2)


def main(argv):
    if not argv:
        print(__doc__, file=sys.stderr)
        return 2
    if argv == ["watch"]:
        try:
            watch()
        except StdoutGone:
            # keep interpreter shutdown from flushing into the dead pipe again
            os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
            return 0
        except KeyboardInterrupt:
            return 0
    try:
        with connect() as s:
            s.sendall((" ".join(argv) + "\n").encode())
            reply = s.makefile("r").readline().strip()
    except OSError as e:
        print(f"cairn: cairnd is not running ({e})", file=sys.stderr)
        return 1
    if not reply:
        print("cairn: no reply from cairnd", file=sys.stderr)
        return 1
    if reply != "ok":
        print(f"cairn: {reply}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
