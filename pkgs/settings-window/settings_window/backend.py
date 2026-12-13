"""Reads and changes system state by running commands. No GTK.

Changes that need care (monitor layouts during a stream, the output pin) go
through the settings-* handlers, so the window and the quick menu share them.
"""
from __future__ import annotations

import json
import os
import platform
import re
import shutil
import subprocess
import time
from pathlib import Path

RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
STATE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))


class CommandError(Exception):
    pass


# drmis copies the live theme's palette here on every switch
PALETTE = Path.home() / ".config/waybar/palette.sh"


def theme_is_light(palette: Path = PALETTE) -> bool:
    m = re.search(r'^export NIGHT="#([0-9a-fA-F]{6})"', palette.read_text() if palette.is_file() else "",
                  re.MULTILINE)
    if not m:
        return False
    r, g, bl = (int(m[1][i:i + 2], 16) for i in (0, 2, 4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * bl > 128


def run(*argv: str, timeout: float = 15) -> str:
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout, check=False,
                           stdin=subprocess.DEVNULL)
    except FileNotFoundError:
        raise CommandError(f"{argv[0]} isn't installed here") from None
    except subprocess.TimeoutExpired:
        raise CommandError(f"{argv[0]} didn't answer") from None
    if p.returncode != 0:
        lines = (p.stderr or p.stdout).strip().splitlines()
        raise CommandError(lines[-1] if lines else f"{argv[0]} failed")
    return p.stdout.strip()


def start(*argv: str) -> None:
    """Open something that outlives the window."""
    if not shutil.which(argv[0]):
        raise CommandError(f"{argv[0]} isn't installed here")
    subprocess.Popen(argv, start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def handler(name: str, *call: str) -> str:
    return run(f"settings-{name}", "--do", *call)


def unit_active(unit: str) -> bool:
    return subprocess.run(["systemctl", "--user", "is-active", "--quiet", unit], check=False).returncode == 0


# network / bluetooth

def wifi_on() -> bool:
    return run("nmcli", "radio", "wifi") == "enabled"


def network_summary() -> str:
    names = [line.split(":", 1)[0] for line in
             run("nmcli", "-t", "-f", "NAME,TYPE", "connection", "show", "--active").splitlines()
             if line.rsplit(":", 1)[-1] in ("802-11-wireless", "802-3-ethernet")]
    if demo_on():
        return "Connected" if names else "Not connected"
    return "Connected to " + ", ".join(names) if names else "Not connected"


def vpn_available() -> bool:
    return bool(run("systemctl", "list-unit-files", "wg-quick-protonvpn-*", "--no-legend"))


def bluetooth_on() -> bool:
    return bool(re.search(r"Powered:\s*yes", run("bluetoothctl", "show")))


# audio

def parse_nodes(dump: str, kind: str) -> tuple[list[tuple[str, str]], str | None]:
    """[(node id, description)] for kind sink|source, and the default's id."""
    objs = json.loads(dump)
    default = None
    for o in objs:
        if (o.get("props") or {}).get("metadata.name") == "default":
            for m in o.get("metadata") or []:
                if m.get("key") == f"default.audio.{kind}":
                    default = (m.get("value") or {}).get("name")
    nodes, current = [], None
    for o in objs:
        if o.get("type") != "PipeWire:Interface:Node":
            continue
        props = (o.get("info") or {}).get("props") or {}
        if props.get("media.class") != f"Audio/{kind.capitalize()}":
            continue
        nodes.append((str(o["id"]), props.get("node.description") or props.get("node.name") or str(o["id"])))
        if props.get("node.name") == default:
            current = str(o["id"])
    return nodes, current


def audio_nodes(kind: str) -> tuple[list[tuple[str, str]], str | None]:
    return parse_nodes(run("pw-dump"), kind)


def parse_volume(text: str) -> tuple[int, bool]:
    m = re.search(r"Volume:\s*([\d.]+)", text)
    return (round(float(m.group(1)) * 100) if m else 0), "MUTED" in text


def volume(kind: str) -> tuple[int, bool]:
    return parse_volume(run("wpctl", "get-volume", f"@DEFAULT_AUDIO_{kind.upper()}@"))


def set_volume(kind: str, pct: float) -> None:
    run("wpctl", "set-volume", "-l", "1.0", f"@DEFAULT_AUDIO_{kind.upper()}@", f"{round(pct)}%")


def set_mute(kind: str, on: bool) -> None:
    run("wpctl", "set-mute", f"@DEFAULT_AUDIO_{kind.upper()}@", "1" if on else "0")


def output_pinned() -> bool:
    return (RUNTIME / "audio-output-pinned").exists()


EQ_PRESETS = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "easyeffects/output"


def eq_running() -> bool:
    return unit_active("easyeffects.service")


def easyeffects(*args: str) -> str:
    # With no service running the CLI blocks forever, hence the guard. It is a
    # Qt app even when only talking to the service; offscreen keeps it windowless.
    if not eq_running():
        raise CommandError("EasyEffects isn't running")
    return run("env", "QT_QPA_PLATFORM=offscreen", "easyeffects", *args, timeout=5)


def eq_presets() -> list[tuple[str, str]]:
    return [("off", "Off")] + [(p.stem, p.stem) for p in sorted(EQ_PRESETS.glob("*.json"))]


def eq_preset() -> str:
    if easyeffects("--bypass", "3") == "1":
        return "off"
    return easyeffects("--last-loaded-preset", "output")


def set_eq_preset(name: str) -> None:
    if name == "off":
        easyeffects("--bypass", "1")
        return
    easyeffects("--load-preset", name)
    easyeffects("--bypass", "2")


# display

def streaming() -> bool:
    return (RUNTIME / "sunshine-streaming").exists()


def outputs() -> dict:
    return {n: o for n, o in json.loads(run("niri", "msg", "--json", "outputs")).items() if o.get("logical")}


def monitor(side: str) -> str:
    """The connector the left or right desktop monitor is on now, or "".

    Not a constant: it changes when a cable moves port (lib/monitors.nix)."""
    try:
        return run("monitor-port", side)
    except CommandError:
        return ""


def layout() -> str:
    names = set(outputs())
    left, right = monitor("left"), monitor("right")
    if left in names and right in names:
        return "desktop-dual"
    return "desktop-single-dp2" if right and names == {right} else ""


SCALES = ("1", "1.25", "1.5", "1.75", "2")


def focused_output() -> dict:
    return json.loads(run("niri", "msg", "--json", "focused-output"))


def scale() -> str:
    return f"{focused_output()['logical']['scale']:g}"


def set_scale(value: str) -> None:
    run("niri", "msg", "output", focused_output()["name"], "scale", value)


def moonlight_on() -> bool:
    out = outputs().get(monitor("right"))
    return bool(out and out["logical"]["scale"] == 1.75)


def brightness() -> int:
    return int(run("brightnessctl", "-m").split(",")[3].rstrip("%"))


def set_brightness(pct: float) -> None:
    run("brightnessctl", "-n2%", "set", f"{round(pct)}%")


# appearance

def themes() -> list[tuple[str, str]]:
    return [(s, s.replace("-", " ").title()) for s in os.environ.get("SETTINGS_THEMES", "").split()]


def theme() -> str:
    try:
        return (STATE / "theme").read_text().strip()
    except OSError:
        return ""


# date and region

# Shared with the bar clock, lock screen, greeter, panel and notification times.
CLOCK_24H = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "quantum_clock" / "24h"


def clock_24h() -> bool:
    try:
        return CLOCK_24H.read_text().strip() == "1"
    except OSError:
        return False


def set_clock_24h(on: bool) -> None:
    CLOCK_24H.parent.mkdir(parents=True, exist_ok=True)
    CLOCK_24H.write_text("1\n" if on else "0\n")
    run("systemctl", "--user", "kill", "-s", "USR2", "notif-history.service")


CLOCK_FACE = CLOCK_24H.with_name("face")


def clock_face() -> str:
    try:
        return CLOCK_FACE.read_text().strip() or "rings"
    except OSError:
        return "rings"


def set_clock_face(face: str) -> None:
    CLOCK_FACE.parent.mkdir(parents=True, exist_ok=True)
    CLOCK_FACE.write_text(face + "\n")


def time_zone() -> str:
    target = os.path.realpath("/etc/localtime")
    name = target.split("zoneinfo/", 1)[1] if "zoneinfo/" in target else "Unknown"
    return f"{name.replace('_', ' ')} ({time.strftime('%Z')})"


def language() -> str:
    code = (os.environ.get("LC_ALL") or os.environ.get("LANG") or "").split(".")[0]
    return {"en_US": "English (United States)"}.get(code, code or "Unknown")


def clock_synced() -> str:
    on = run("timedatectl", "show", "-p", "NTPSynchronized", "--value") == "yes"
    return "Set from the internet" if on else "Not checked yet"


# notifications / privacy

def dnd_on() -> bool:
    return run("swaync-client", "-D") == "true"


def set_dnd(on: bool) -> None:
    run("swaync-client", "-dn" if on else "-df")


def sound_on() -> bool:
    return not (STATE / "notify-quiet").exists()


def set_sound(on: bool) -> None:
    flag = STATE / "notify-quiet"
    if on:
        flag.unlink(missing_ok=True)
    else:
        STATE.mkdir(parents=True, exist_ok=True)
        flag.touch()


def pref(key: str) -> str:
    return run("desktop-prefs", "effective", key)


def set_pref(key: str, value: str) -> None:
    run("desktop-prefs", "set", key, value)


def pref_on(key: str) -> bool:
    return pref(key) == "1"


def set_pref_on(key: str, on: bool) -> None:
    set_pref(key, "1" if on else "0")


def touchpad_connected(udev: Path = Path("/run/udev/data")) -> bool:
    """Includes NiriBridge's virtual touchpad: niri gives it the touchpad settings."""
    for f in udev.glob("c13:*"):
        try:
            if "E:ID_INPUT_TOUCHPAD=1" in f.read_text(errors="replace").splitlines():
                return True
        except OSError:
            continue
    return False


def reset_input() -> None:
    run("desktop-prefs", "reset-input")


def _app_list(which: str) -> list[tuple[str, str]]:
    return [(a, a) for a in run("desktop-prefs", which).splitlines() if a]


def seen_apps() -> list[tuple[str, str]]:
    return _app_list("apps")


def muted_apps() -> list[tuple[str, str]]:
    return _app_list("muted")


def stay_awake_on() -> bool:
    return run("desktop-prefs", "awake", "status") == "on"


def set_stay_awake(on: bool) -> None:
    run("desktop-prefs", "awake", "on" if on else "off")


def idle_running() -> bool:
    return unit_active("hypridle.service")


def snark_on() -> bool:
    return run("snark", "status") == "snark: on"


BAR_FADE_MS = 150  # a third of a theme switch's dip: the bar is all that changes


def bar_surfaces() -> int:
    """waybar's layer surfaces (gtk-layer-shell, Top layer) across outputs; same count as drmis."""
    try:
        out = run("niri", "msg", "layers", timeout=2)
    except CommandError:
        return 0
    n, in_top = 0, False
    for line in out.splitlines():
        s = line.strip()
        if line.startswith("Output "):
            in_top = False
        elif s.endswith((" layer:", "(empty)")):
            in_top = s.startswith("Top layer")
        elif in_top and 'Namespace: "gtk-layer-shell"' in line:
            n += 1
    return n


def redraw_bar() -> None:
    """Restart waybar behind a quick dip, so settings it reads only at start show up."""
    want = bar_surfaces()
    fade = shutil.which("theme-fade")
    if fade:
        subprocess.run([fade, "out", str(BAR_FADE_MS)], check=False, stderr=subprocess.DEVNULL)
    try:
        # restart, not SIGUSR2: a reload leaks waybar's children (drmis apply_set)
        run("systemctl", "--user", "restart", "waybar.service")
        deadline = time.monotonic() + 5
        while want and bar_surfaces() < want and time.monotonic() < deadline:
            time.sleep(0.1)
        time.sleep(0.2)  # mapped is not yet painted
    finally:
        if fade:
            subprocess.run([fade, "in"], check=False, stderr=subprocess.DEVNULL)


def demo_on() -> bool:
    return (RUNTIME / "demo-mode").exists()


def set_demo(on: bool) -> None:
    run("demo-mode", "on" if on else "off")


def clear_clipboard() -> None:
    run("cliphist", "wipe")
    run("wl-copy", "--clear")


# power

def profiles() -> list[tuple[str, str]]:
    names = {"power-saver": "Power saver", "balanced": "Balanced", "performance": "Performance"}
    found = re.findall(r"^[* ]*([a-z-]+):$", run("powerprofilesctl", "list"), re.MULTILINE)
    return [(f, names.get(f, f)) for f in names if f in found]


def profile() -> str:
    return run("powerprofilesctl", "get")


def set_profile(name: str) -> None:
    run("powerprofilesctl", "set", name)


# about

def about() -> list[tuple[str, str]]:
    def read(path: str) -> str:
        try:
            return Path(path).read_text()
        except OSError:
            return ""

    osr = dict(re.findall(r'^(\w+)="?([^"\n]*)"?$', read("/etc/os-release"), re.MULTILINE))
    mem = re.search(r"MemTotal:\s+(\d+)", read("/proc/meminfo"))
    cpu = re.search(r"model name\s*:\s*(.+)", read("/proc/cpuinfo"))
    disk = shutil.disk_usage(Path.home())
    rows = [
        ("Computer", "hidden" if demo_on() else platform.node()),
        ("System", osr.get("PRETTY_NAME", "NixOS")),
        ("Kernel", platform.release()),
        ("Desktop", "niri, a scrolling window manager"),
        ("Processor", cpu.group(1) if cpu else "unknown"),
        ("Memory", f"{int(mem.group(1)) / 1048576:.0f} GB" if mem else "unknown"),
        ("Storage", f"{disk.free / 1e9:.0f} GB free of {disk.total / 1e9:.0f} GB"),
    ]
    return rows
