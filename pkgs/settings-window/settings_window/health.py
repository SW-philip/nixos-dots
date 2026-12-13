"""Read-only answers to "is this computer okay?". No GTK."""
from __future__ import annotations

import json
import os
import shutil
import time
from pathlib import Path

from . import backend as b

REPORT = b.STATE / "goodnight" / "report.json"
BATTERIES = Path("/sys/class/power_supply")
SYSTEM_PROFILE = Path("/nix/var/nix/profiles/system")
MEDIA = Path("/srv")
LATE = 36 * 3600  # goodnight runs nightly


def ago(seconds: float) -> str:
    for size, name in ((86400, "day"), (3600, "hour"), (60, "minute")):
        n = int(seconds // size)
        if n >= 1:
            return f"{n} {name}{'s' if n > 1 else ''} ago"
    return "Just now"


def size(n: float) -> str:
    return f"{n / 1e12:.1f} TB" if n >= 1e12 else f"{n / 1e9:.0f} GB"


def space(path: Path) -> str:
    d = shutil.disk_usage(path)
    text = f"{size(d.free)} free of {size(d.total)}"
    return f"{text}, nearly full" if d.free < d.total * 0.1 else text


def has_media() -> bool:
    return MEDIA.is_mount()


def battery_dir() -> Path | None:
    """The computer's own battery; controllers and mice list theirs here too."""
    return next(iter(sorted(BATTERIES.glob("BAT*"))), None)


def battery_health() -> str:
    d = battery_dir()
    for kind in ("energy", "charge"):
        try:
            full, design = (int((d / f"{kind}_{k}").read_text()) for k in ("full", "full_design"))
            return f"{min(100, round(100 * full / design))}% of its original capacity"
        except (OSError, ValueError, ZeroDivisionError, TypeError):
            continue
    return "Unknown"


def failed_services() -> str:
    n = sum(len(b.run("systemctl", *scope, "--failed", "--no-legend", "--plain").splitlines())
            for scope in ((), ("--user",)))
    return "All running" if n == 0 else f"{n} stopped with an error"


def restart_needed(root: Path = Path("/run")) -> bool:
    """A new kernel is installed but the old one is still running."""
    try:
        return os.path.realpath(root / "booted-system/kernel", strict=True) \
            != os.path.realpath(root / "current-system/kernel", strict=True)
    except OSError:
        return False


def updated() -> str:
    try:
        return ago(time.time() - SYSTEM_PROFILE.lstat().st_mtime)
    except OSError:
        return "Unknown"


def running_since() -> str:
    up = float(Path("/proc/uptime").read_text().split()[0])
    return ago(up).replace(" ago", "") if up >= 60 else "Less than a minute"


# overnight report (goodnight, desktop only)

def has_report() -> bool:
    return REPORT.exists()


def _report() -> dict:
    try:
        data = json.loads(REPORT.read_text())
        if isinstance(data["phases"], dict) and isinstance(data["generated_at"], (int, float)):
            return data
    except (OSError, ValueError, KeyError, TypeError):
        pass
    raise b.CommandError("the overnight report is damaged")


def overnight() -> str:
    r = _report()
    notes = sum(p.get("status") != "ok" for p in r["phases"].values())
    age = time.time() - r["generated_at"]
    result = "all good" if not notes else f"{notes} thing{'s' if notes > 1 else ''} to look at"
    return f"{ago(age)}, {result}" + (" (late)" if age > LATE else "")


def backups() -> str:
    r = _report()
    phase = r["phases"].get("backups")
    if not phase:
        return "Not checked"
    details = phase.get("details") or []
    bad = sum(not d.startswith("ok:") for d in details)
    late = " (old result)" if time.time() - r["generated_at"] > LATE else ""
    if bad or phase.get("status") != "ok":
        return f"{bad or 'Something'} of {len(details)} need attention{late}" if details else f"Needs attention{late}"
    return f"All {len(details)} checks passed{late}"
