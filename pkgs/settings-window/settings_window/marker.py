"""The once-only marker: present means this user has seen (or dismissed) the welcome tour."""
from __future__ import annotations

import os
from pathlib import Path


def path() -> Path:
    # systemd's %S for user units; the autostart unit's ConditionPathExists checks the same file.
    state = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(state) / "hrzn" / "welcomed"


def seen() -> bool:
    return path().exists()


def mark() -> None:
    p = path()
    p.parent.mkdir(parents=True, exist_ok=True)
    p.touch()
