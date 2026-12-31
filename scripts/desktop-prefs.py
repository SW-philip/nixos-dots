#!/usr/bin/env python3
"""Saved desktop choices laid over the Nix-written swaync, hypridle and niri configs.

  desktop-prefs get KEY | set KEY VALUE | effective KEY
  desktop-prefs mute APP | unmute APP | muted | apps
  desktop-prefs awake on|off|toggle|status
  desktop-prefs reset-input
  desktop-prefs reload-swaync
  desktop-prefs render swaync|hypridle   (prints the config path; the units run this)

Keys: popup (seconds), history (count), dim, lock, off (seconds),
      key-delay (ms), key-rate (per second), pointer-speed (-100 to 100),
      mouse-natural, mouse-left, pad-natural, pad-tap, pad-typing (0 or 1)
"""
import fcntl
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HOME = Path.home()
STATE = Path(os.environ.get("XDG_STATE_HOME", HOME / ".local/state"))
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config"))
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
PREFS = STATE / "desktop-prefs.json"
MUTED = STATE / "desktop-prefs-muted"  # one app per line, read by notify-sound-once
OUT = RUNTIME / "desktop-prefs"
BASE = {"swaync": CONFIG / "swaync/config.json", "hypridle": CONFIG / "hypr/hypridle.conf"}
TARGET = {"swaync": OUT / "swaync.json", "hypridle": OUT / "hypridle.conf"}
LIMITS = {"popup": (2, 60), "history": (10, 1000), "dim": (30, 3600), "lock": (60, 3600), "off": (60, 7200),
          "key-delay": (150, 1500), "key-rate": (5, 80), "pointer-speed": (-100, 100),
          "mouse-natural": (0, 1), "mouse-left": (0, 1),
          "pad-natural": (0, 1), "pad-tap": (0, 1), "pad-typing": (0, 1)}
# What home/niri/config.kdl.nix sets.
INPUT = {"key-delay": 250, "key-rate": 40, "pointer-speed": 0, "mouse-natural": 0, "mouse-left": 0,
         "pad-natural": 1, "pad-tap": 1, "pad-typing": 0}
PAD_SCROLL = "0.6"
IDLE = ("dim", "lock", "off")
AWAKE = "stay-awake.service"


def load() -> dict:
    """Only values that are in range; anything else counts as unset."""
    try:
        raw = json.loads(PREFS.read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(raw, dict):
        return {}
    out = {k: raw[k] for k, (lo, hi) in LIMITS.items()
           if type(raw.get(k)) is int and lo <= raw[k] <= hi}
    muted = raw.get("muted")
    if isinstance(muted, list):
        out["muted"] = [a for a in muted if isinstance(a, str) and a]
    return out


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text)
    os.replace(tmp, path)


def update(change) -> dict:
    STATE.mkdir(parents=True, exist_ok=True)
    with open(STATE / "desktop-prefs.lock", "a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        prefs = load()
        change(prefs)
        write(PREFS, json.dumps(prefs))
        write(MUTED, "".join(a + "\n" for a in prefs.get("muted", [])))
    return prefs


# swaync

def labwc_bar() -> str:
    try:
        return json.loads((STATE / "labwc-prefs.json").read_text()).get("bar", "left")
    except (OSError, ValueError, AttributeError):
        return "left"


def swaync_config(base: str, prefs: dict) -> str:
    cfg = json.loads(base)
    if os.environ.get("XDG_CURRENT_DESKTOP") == "labwc":
        # The panel opens on the bell's side of the screen.
        cfg["control-center-positionX"] = "left" if labwc_bar() == "left" else "right"
    if "popup" in prefs:
        cfg["timeout"] = prefs["popup"]
        cfg["timeout-low"] = max(2, round(prefs["popup"] * 0.6))
    vis = cfg.setdefault("notification-visibility", {})
    for i, app in enumerate(prefs.get("muted", [])):
        # No Critical entry: urgent warnings get through a mute.
        for urgency in ("Low", "Normal"):
            vis[f"muted-{i}-{urgency.lower()}"] = {
                "state": "muted", "app-name": f"^{re.escape(app)}$", "urgency": urgency}
    return json.dumps(cfg, indent=2)


# hypridle

BLOCK = re.compile(r"^listener\s*\{.*?^\}", re.MULTILINE | re.DOTALL)
TIMEOUT = re.compile(r"^(\s*timeout\s*=\s*)(\d+)", re.MULTILINE)
# surface's `lock-sync hold <name> <secs>` waits for desktop to be idle as long as the listener
HOLD = re.compile(r"(lock-sync hold \S+ )(\d+)")


def role(block: str) -> str:
    m = re.search(r"^\s*on-timeout\s*=\s*(.*)$", block, re.MULTILINE)
    cmd = m.group(1) if m else ""
    for name, mark in (("quit", "hypridle-quit-guard"), ("off", "idle-screen-off"),
                       ("lock", "pidof hyprlock"), ("dim", "idle-dim dim"),
                       # home/labwc's plainer listeners
                       ("off", "wlopm --off"), ("lock", "loginctl lock-session"), ("dim", "brightnessctl -s")):
        if mark in cmd:
            return name
    return ""


def base_times(base: str) -> dict:
    return {r: int(m.group(2)) for b in BLOCK.findall(base) if (r := role(b)) and (m := TIMEOUT.search(b))}


def idle_times(base: str, prefs: dict) -> dict:
    first = base_times(base)
    t = {**first, **{k: prefs[k] for k in IDLE if k in prefs and k in first}}
    if "lock" in t and "dim" in t:
        t["dim"] = min(t["dim"], t["lock"] - 15)  # the dim is the warning before the lock
    if "lock" in t and "quit" in t:
        t["quit"] = t["lock"] + first["quit"] - first["lock"]
    return t


def hypridle_config(base: str, prefs: dict) -> str:
    t = idle_times(base, prefs)

    def block(m):
        r = role(m.group(0))
        if r not in t:
            return m.group(0)
        b = TIMEOUT.sub(lambda n: f"{n.group(1)}{t[r]}", m.group(0))
        return HOLD.sub(lambda n: f"{n.group(1)}{t[r]}", b)
    return BLOCK.sub(block, base)


# niri

def input_config(prefs: dict) -> str:
    """niri replaces mouse and touchpad whole (an absent flag is off), so a
    changed section is written complete. keyboard merges."""
    mine = {k: prefs[k] for k in INPUT if k in prefs and prefs[k] != INPUT[k]}
    v = {**INPUT, **mine}
    out = []

    def section(name, *prefix, lines):
        if any(k.startswith(prefix) for k in mine):
            out.append(f"    {name} {{\n" + "".join(f"        {x}\n" for x in lines if x) + "    }\n")
    section("keyboard", "key-", lines=[f"repeat-delay {v['key-delay']}", f"repeat-rate {v['key-rate']}"])
    section("mouse", "mouse-", "pointer-", lines=[f"accel-speed {v['pointer-speed'] / 100}", v["mouse-natural"] and "natural-scroll",
                                v["mouse-left"] and "left-handed"])
    section("touchpad", "pad-", "pointer-", lines=[f"accel-speed {v['pointer-speed'] / 100}", f"scroll-factor {PAD_SCROLL}",
                                 v["pad-tap"] and "tap", v["pad-natural"] and "natural-scroll",
                                 v["pad-typing"] and "dwt"])
    return "input {\n" + "".join(out) + "}\n" if out else ""


def check_input(text: str) -> None:
    """A bad include takes the whole niri config down, so try it on a copy first."""
    with tempfile.TemporaryDirectory() as d:
        main = Path(d) / "config.kdl"
        main.write_text((CONFIG / "niri/config.kdl").read_text())
        (Path(d) / "input.kdl").write_text(text)
        if subprocess.run(["niri", "validate", "-c", str(main)], check=False,
                          capture_output=True).returncode != 0:
            sys.exit("niri didn't accept that, so nothing was changed")


def set_input(changes: dict | None) -> None:
    """None: back to the Nix values."""
    def change(p):
        for k in INPUT:
            if changes is None:
                p.pop(k, None)
        p.update(changes or {})
        text = input_config(p)
        if text:
            check_input(text)
            write(CONFIG / "niri/input.kdl", text)
        else:
            (CONFIG / "niri/input.kdl").unlink(missing_ok=True)
    update(change)


def render(name: str) -> Path:
    base = BASE[name].read_text()
    make = {"swaync": swaync_config, "hypridle": hypridle_config}[name]
    try:
        text = make(base, load())
    except (ValueError, KeyError, TypeError, AttributeError) as e:
        print(f"desktop-prefs: {name}: {e!r}, using the built-in config", file=sys.stderr)
        text = base
    write(TARGET[name], text)
    return TARGET[name]


def apply(key: str) -> None:
    if key in IDLE:
        render("hypridle")
        # try-restart: an idle timer the user switched off stays off
        subprocess.run(["systemctl", "--user", "try-restart", "hypridle.service"], check=True)
    elif key == "history":
        subprocess.run(["systemctl", "--user", "kill", "-s", "USR2", "notif-history.service"], check=True)
    else:
        reload_swaync()


def uses_overlay() -> bool:
    """Whether the running swaync was started on the rendered config."""
    pid = subprocess.run(["systemctl", "--user", "show", "-p", "MainPID", "--value", "swaync.service"],
                         capture_output=True, text=True, check=True).stdout.strip()
    try:
        return os.fsencode(TARGET["swaync"]) in Path(f"/proc/{int(pid)}/cmdline").read_bytes().split(b"\0")
    except (OSError, ValueError):
        return False


def reload_swaync() -> None:
    # Pinnacle's cairn reads the muted list itself, and starting swaync would fight it
    if os.environ.get("XDG_CURRENT_DESKTOP") == "pinnacle":
        return
    render("swaync")
    if uses_overlay():
        subprocess.run(["swaync-client", "-R"], check=True, stdout=subprocess.DEVNULL)
        return
    # A notification sent mid-switch can D-Bus-activate swaync from the old unit,
    # where a reload would re-read the Nix config and drop the choice silently.
    subprocess.run(["systemctl", "--user", "restart", "swaync.service"], check=True)
    if not uses_overlay():
        sys.exit("Saved, but notifications aren't reading it. Log out and back in.")


def effective(key: str) -> int:
    prefs = load()
    if key in INPUT:
        return prefs.get(key, INPUT[key])
    if key == "history":
        return prefs.get(key, 100)
    if key == "popup":
        return prefs.get(key) or json.loads(BASE["swaync"].read_text())["timeout"]
    return idle_times(BASE["hypridle"].read_text(), prefs)[key]


def seen_apps() -> list[str]:
    try:
        items = json.loads((RUNTIME / "notif-history.json").read_text())["items"]
    except (OSError, ValueError, KeyError):
        return []
    hidden = {*load().get("muted", []), "", "Settings"}
    return sorted({i["app"] for i in items} - hidden, key=str.lower)


def awake_on() -> bool:
    return subprocess.run(["systemctl", "--user", "is-active", "--quiet", AWAKE], check=False).returncode == 0


def awake(how: str) -> None:
    if how == "toggle":
        how = "off" if awake_on() else "on"
    if how == "on":
        if awake_on():
            return
        # An inhibitor, not a stopped hypridle: the screen still locks before sleep.
        subprocess.run(["systemd-run", "--user", "--quiet", "--collect", f"--unit={AWAKE}",
                        "--property=PartOf=graphical-session.target",
                        "systemd-inhibit", "--what=idle", "--who=Settings", "--why=Stay awake",
                        "--mode=block", "sleep", "infinity"], check=True)
    elif how == "off":
        subprocess.run(["systemctl", "--user", "stop", AWAKE], check=True)
    else:
        print("on" if awake_on() else "off")


def main(argv) -> None:
    match argv:
        case ["get", key] if key in LIMITS:
            print(load().get(key, ""))
        case ["effective", key] if key in LIMITS:
            print(effective(key))
        case ["set", key, value] if key in LIMITS:
            lo, hi = LIMITS[key]
            if not re.fullmatch(r"-?[0-9]{1,5}", value) or not lo <= int(value) <= hi:
                sys.exit(f"{key} must be {lo} to {hi}")
            if key in INPUT:
                set_input({key: int(value)})
                return
            update(lambda p: p.__setitem__(key, int(value)))
            apply(key)
        case ["mute", app] if app and app.isprintable():
            update(lambda p: p.__setitem__("muted", [*(a for a in p.get("muted", []) if a != app), app]))
            apply("muted")
        case ["unmute", app]:
            update(lambda p: p.__setitem__("muted", [a for a in p.get("muted", []) if a != app]))
            apply("muted")
        case ["reset-input"]:
            set_input(None)
        case ["muted"]:
            print("\n".join(load().get("muted", [])))
        case ["apps"]:
            print("\n".join(seen_apps()))
        case ["awake", ("on" | "off" | "toggle" | "status") as how]:
            awake(how)
        case ["reload-swaync"]:
            reload_swaync()
        case ["render", ("swaync" | "hypridle") as name]:
            print(render(name))
        case _:
            sys.exit(__doc__)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except subprocess.CalledProcessError as e:
        sys.exit(f"{e.cmd[0]} failed")
