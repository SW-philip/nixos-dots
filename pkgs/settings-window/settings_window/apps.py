"""Default apps, kept in ~/.config/mimeapps.list through xdg-mime. No GTK."""
from __future__ import annotations

import os
from pathlib import Path

from . import backend as b

# The first type is the one read back and the one an app must open to be offered.
TYPES = {
    "web": ["x-scheme-handler/https", "x-scheme-handler/http", "text/html", "application/xhtml+xml"],
    "files": ["inode/directory"],
    "video": ["video/mp4", "video/x-matroska", "video/webm", "video/quicktime", "video/x-msvideo", "video/mpeg"],
    "music": ["audio/mpeg", "audio/flac", "audio/ogg", "audio/mp4", "audio/x-wav", "audio/opus", "audio/aac"],
    "photos": ["image/png", "image/jpeg", "image/gif", "image/webp"],
    "pdf": ["application/pdf"],
    "text": ["text/plain"],
}


def data_dirs() -> list[Path]:
    home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    rest = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
    return [Path(p) for p in [home, *rest.split(":")] if p]


def parse(text: str) -> dict:
    """The [Desktop Entry] group's plain keys."""
    out, inside = {}, False
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("["):
            inside = line == "[Desktop Entry]"
        elif inside and "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            out.setdefault(k.strip(), v.strip())
    return out


def installed() -> dict[str, dict]:
    """{desktop id: entry}; an earlier directory hides a later one."""
    found = {}
    for d in data_dirs():
        for f in sorted((d / "applications").glob("*.desktop")):
            if f.name not in found:
                try:
                    found[f.name] = parse(f.read_text(errors="replace"))
                except OSError:
                    continue
    return found


def opens(entry: dict, mime: str) -> bool:
    return mime in entry.get("MimeType", "").split(";")


def current(kind: str) -> str:
    return b.run("xdg-mime", "query", "default", TYPES[kind][0])


def options(kind: str) -> list[tuple[str, str]]:
    now, names, out = current(kind), set(), []
    apps = installed()
    # the current app first: a hidden entry (Firefox's own) must win over its twin
    for i in sorted(apps, key=lambda i: (i != now, apps[i].get("Name", i).lower())):
        e = apps[i]
        name = e.get("Name", i.removesuffix(".desktop"))
        # NoDisplay (hide-apps) only means "not in menus"; Hidden means deleted
        if i != now and (e.get("Hidden") == "true" or not opens(e, TYPES[kind][0])):
            continue
        if name not in names:
            names.add(name)
            out.append((i, name))
    return sorted(out, key=lambda o: o[1].lower())


def choose(kind: str, app: str) -> None:
    entry = installed().get(app)
    if entry is None:
        raise b.CommandError("that app isn't installed any more")
    first, *rest = TYPES[kind]
    b.run("xdg-mime", "default", app, first, *(t for t in rest if opens(entry, t)))
    if current(kind) != app:
        raise b.CommandError("the choice didn't stick")
