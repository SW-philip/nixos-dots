"""Do-not-disturb while the page is open, put back as it was found."""

import contextlib
import json
import os
import socket
import subprocess
from pathlib import Path


def _cairn(command):
    """One line to Pinnacle's notification daemon; returns its first line back."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(2)
        s.connect(str(Path(os.environ["XDG_RUNTIME_DIR"]) / "cairn.sock"))
        s.sendall(command.encode() + b"\n")
        return s.makefile("rb").readline()


def _swaync(*args):
    """niri's; -sw returns at once when the daemon isn't there."""
    return subprocess.run(["swaync-client", "-sw", *args], capture_output=True, text=True,
                          timeout=2, check=True).stdout.strip()


BACKENDS = (
    (lambda: json.loads(_cairn("watch"))["dnd"], lambda on: _cairn(f"dnd {'on' if on else 'off'}")),
    (lambda: {"true": True, "false": False}[_swaync("-D")], lambda on: _swaync("-dn" if on else "-df")),
)
FAILURES = (OSError, ValueError, KeyError, subprocess.SubprocessError)


@contextlib.contextmanager
def quiet():
    restore = None
    for get, put in BACKENDS:
        try:
            if not get():
                put(True)
                restore = put
            break
        except FAILURES:
            continue
    try:
        yield
    finally:
        if restore:
            with contextlib.suppress(*FAILURES):
                restore(False)
