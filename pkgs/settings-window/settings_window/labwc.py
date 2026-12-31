"""Saved choices for a labwc session, laid over the Nix-written config. Stdlib only.

  labwc-prefs get KEY | set KEY VALUE | reset
  labwc-prefs render   (home-manager activation: write rc.xml and the cursor size)
  labwc-prefs start    (labwc's autostart: render, then the screen scale)
  labwc-prefs depth    (labwc-depth.service: hold the colour depth while it runs)
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

STATE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "labwc"
PREFS = STATE / "labwc-prefs.json"
YES_NO = ("0", "1")

# key: (default, allowed)
KEYS = {
    "scale": ("1", ("1", "1.25", "1.5")),
    "text": ("1", ("1", "1.15", "1.3", "1.5")),
    # The sizes Posy's cursors are drawn at; anything else each app rounds its own way.
    "cursor": ("24", ("24", "30", "36", "42")),
    "motion": ("1", YES_NO),
    # Display gamma. Under 1 it darkens the middle tones, which also pulls the colour
    # channels apart: more contrast and stronger colours on a pale panel.
    "depth": ("0.8", ("1", "0.9", "0.8", "0.7")),
    "bar": ("left", ("left", "right", "top", "bottom")),
    "key-delay": ("600", ("300", "600", "1000", "1500")),
    "key-rate": ("25", ("10", "25", "40")),
    "pointer-speed": ("0", ("-0.8", "-0.4", "0", "0.4", "0.8")),
    "double-click": ("500", ("300", "500", "800", "1200")),
    "left-handed": ("0", YES_NO),
    "pad-tap": ("1", YES_NO),
    "pad-natural": ("1", YES_NO),
}
DCONF = {
    "cursor": ("/org/gnome/desktop/interface/cursor-size", str),
    "text": ("/org/gnome/desktop/interface/text-scaling-factor", lambda v: str(float(v))),
    "motion": ("/org/gnome/desktop/interface/enable-animations", lambda v: "true" if v == "1" else "false"),
    "double-click": ("/org/gnome/desktop/peripherals/mouse/double-click", str),
}


def load() -> dict[str, str]:
    """Only values still on offer; anything else counts as unset."""
    try:
        raw = json.loads(PREFS.read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(raw, dict):
        return {}
    return {k: raw[k] for k, (_, allowed) in KEYS.items() if raw.get(k) in allowed}


def get(key: str) -> str:
    return load().get(key, KEYS[key][0])


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text)
    os.replace(tmp, path)


def child(parent: ET.Element, tag: str, **attrs: str) -> ET.Element:
    for e in parent.findall(tag):
        if all(e.get(k) == v for k, v in attrs.items()):
            return e
    return ET.SubElement(parent, tag, attrs)


def rc_xml(base: str, prefs: dict[str, str]) -> str:
    v = {k: prefs.get(k, default) for k, (default, _) in KEYS.items()}
    root = ET.fromstring(base)

    for size in root.findall("theme/font/size"):
        size.text = str(round(int(size.text) * float(v["text"])))
    keyboard = child(root, "keyboard")
    child(keyboard, "repeatDelay").text = v["key-delay"]
    child(keyboard, "repeatRate").text = v["key-rate"]
    mouse = root.find("mouse")
    if mouse is None:
        # A mouse section without <default/> would drop labwc's own bindings.
        mouse = ET.SubElement(root, "mouse")
        ET.SubElement(mouse, "default")
    child(mouse, "doubleClickTime").text = v["double-click"]

    def yes(key: str) -> str:
        return "yes" if v[key] == "1" else "no"
    libinput = child(root, "libinput")
    for category in ("touchpad", "non-touch"):
        device = child(libinput, "device", category=category)
        child(device, "pointerSpeed").text = v["pointer-speed"]
        child(device, "leftHanded").text = yes("left-handed")
    pad = child(libinput, "device", category="touchpad")
    child(pad, "tap").text = yes("pad-tap")
    child(pad, "naturalScroll").text = yes("pad-natural")
    return '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(root, encoding="unicode") + "\n"


def render() -> None:
    write(CONFIG / "rc.xml", rc_xml(Path(os.environ["LABWC_RC_BASE"]).read_text(), load()))
    write(CONFIG / "environment.d/prefs.env", f"XCURSOR_SIZE={get('cursor')}\n")


def dconf(key: str) -> None:
    path, form = DCONF[key]
    subprocess.run(["dconf", "write", path, form(get(key))], check=True)


def dconf_saved() -> None:
    """home-manager's activation puts its own cursor size back, so say it again."""
    for key in DCONF.keys() & load().keys():
        try:
            dconf(key)
        except (OSError, subprocess.CalledProcessError) as e:
            print(f"labwc-prefs: {key}: {e}", file=sys.stderr)


def scale_screens() -> None:
    out = subprocess.run(["wlr-randr", "--json"], capture_output=True, text=True, check=True).stdout
    for o in json.loads(out):
        if o.get("enabled"):
            subprocess.run(["wlr-randr", "--output", o["name"], "--scale", get("scale")], check=True)


def apply(keys) -> None:
    render()
    for key in keys:
        if key in DCONF:
            dconf(key)
    if "cursor" in keys:
        # What the rail and D-Bus start from here on.
        subprocess.run(["dbus-update-activation-environment", "--systemd", f"XCURSOR_SIZE={get('cursor')}"], check=True)
    if "scale" in keys:
        scale_screens()
    if "bar" in keys:
        subprocess.run(["systemctl", "--user", "restart", "labwc-rail.service"], check=True)
        subprocess.run(["desktop-prefs", "reload-swaync"], check=False)
    if "depth" in keys:
        subprocess.run(["systemctl", "--user", "restart", "labwc-depth.service"], check=True)
    subprocess.run(["pkill", "-HUP", "-x", "-u", str(os.getuid()), "labwc"], check=False)


def main(argv: list[str]) -> None:
    match argv:
        case ["get", key] if key in KEYS:
            print(get(key))
        case ["set", key, value] if key in KEYS:
            allowed = KEYS[key][1]
            if value not in allowed:
                sys.exit(f"{key} must be one of {', '.join(allowed)}")
            write(PREFS, json.dumps({**load(), key: value}))
            apply([key])
        case ["reset"]:
            changed = list(load())
            PREFS.unlink(missing_ok=True)
            apply(changed)
        case ["render"]:
            render()
            dconf_saved()
        case ["start"]:
            render()
            dconf_saved()
            if get("scale") != "1":
                scale_screens()
        case ["depth"]:
            if get("depth") != "1":
                # 6500 K is its neutral: gamma only, no tint.
                os.execvp("gammastep", ["gammastep", "-m", "wayland", "-O", "6500", "-g", get("depth")])
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except subprocess.CalledProcessError as e:
        sys.exit(f"{e.cmd[0]} failed")
