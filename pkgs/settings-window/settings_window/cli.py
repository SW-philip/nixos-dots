"""The settings window's readings as lines, for the Pinnacle control panel.

  apps | set-app KIND ID | info | eq | set-eq NAME
"""
from __future__ import annotations

import sys

from . import apps, health
from . import backend as b


def list_apps() -> None:
    for kind in apps.TYPES:
        try:
            now = apps.current(kind)
            for app, name in apps.options(kind):
                print(kind, app, name, int(app == now), sep="\t")
        except b.CommandError as e:
            print(f"settings-data: {kind}: {e}", file=sys.stderr)


def info() -> None:
    rows = [
        ("This computer's drive", lambda: health.space(health.Path.home())),
        ("Media drive", lambda: health.space(health.MEDIA) if health.has_media() else None),
        ("Background services", health.failed_services),
        ("Restart needed", lambda: "Yes" if health.restart_needed() else None),
        ("Last updated", health.updated),
        ("On for", health.running_since),
        ("Battery wear", lambda: health.battery_health() if health.battery_dir() else None),
        ("Last overnight check", lambda: health.overnight() if health.has_report() else None),
        ("Backups", lambda: health.backups() if health.has_report() else None),
        ("Time zone", b.time_zone),
        ("Clock accuracy", b.clock_synced),
    ]
    for label, read in rows:
        try:
            value = read()
        except (b.CommandError, OSError) as e:
            value = str(e)
        if value is not None:
            print(label, value, sep="\t")


def eq() -> None:
    """Every preset, the current one marked; nothing where EasyEffects isn't running."""
    if not b.eq_running():
        return
    now = b.eq_preset()
    for name, _ in b.eq_presets():
        print(name, int(name == now), sep="\t")


def main(argv: list[str]) -> None:
    match argv:
        case ["apps"]:
            list_apps()
        case ["set-app", kind, app] if kind in apps.TYPES:
            apps.choose(kind, app)
        case ["info"]:
            info()
        case ["eq"]:
            eq()
        case ["set-eq", name] if name in dict(b.eq_presets()):
            b.set_eq_preset(name)
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except b.CommandError as e:
        sys.exit(f"settings-data: {e}")
