#!/usr/bin/env python3
"""idle-blank: turn retro's TV output off when idle, then suspend (hosts/retro/idle-blank.nix)."""
import glob
import os
import pwd
import select
import subprocess
import time

IDLE_SECS = 11 * 60
SUSPEND_SECS = 20 * 60  # further idle time after the blank point
SYSTEMCTL = "systemctl"
EVENT_SIZE = 24  # struct input_event on 64-bit
WLR_RANDR = "wlr-randr"
RUNUSER = "runuser"
# cage always lights an output at its preferred mode (the TV's 4K30) on start and hotplug;
# hold it at this one instead. Unset: leave cage's choice alone.
MODE = os.environ.get("RETRO_MODE")

fds = {}
last_activity = time.monotonic()
last_stream_check = 0.0
blanked = False
blank_tried = False


def randr(*args):
    uid = pwd.getpwnam("retro").pw_uid
    return subprocess.run(
        [RUNUSER, "-u", "retro", "--", "env",
         f"XDG_RUNTIME_DIR=/run/user/{uid}", "WAYLAND_DISPLAY=wayland-0",
         WLR_RANDR, *args],
        capture_output=True, text=True,
    )


def set_output(on):
    listing = randr().stdout.splitlines()
    names = [ln.split()[0] for ln in listing if ln[:1].isalpha()]
    for name in names:
        if on and MODE:
            randr("--output", name, "--on", "--mode", MODE)
        else:
            randr("--output", name, "--on" if on else "--off")
    return bool(names)


def enforce_mode():
    """Put every enabled output back on MODE if cage reset it."""
    want_res, _, want_hz = MODE.partition("@")
    name = None
    for ln in randr().stdout.splitlines():
        if ln[:1].isalpha():
            name = ln.split()[0]
        elif name and "current)" in ln:
            res, hz = ln.split()[0], ln.split(",")[1].split()[0]
            if res != want_res or abs(float(hz) - float(want_hz or hz)) > 0.01:
                randr("--output", name, "--mode", MODE)


def rescan():
    for path in glob.glob("/dev/input/event*"):
        if path not in fds:
            try:
                fds[path] = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
            except OSError:
                pass


def hdmi_connected():
    for path in glob.glob("/sys/class/drm/card*-HDMI-*/status"):
        try:
            with open(path) as f:
                if f.read().strip() == "connected":
                    return True
        except OSError:
            pass
    return False


def streaming():
    out = subprocess.run(
        ["ss", "-uHnp"], capture_output=True, text=True
    ).stdout
    return "moonlight" in out


while True:
    rescan()
    if fds:
        ready, _, _ = select.select(list(fds.values()), [], [], 5)
        for fd in ready:
            try:
                data = os.read(fd, EVENT_SIZE * 64)
            except OSError:
                data = b""
            if data:
                last_activity = time.monotonic()
                blank_tried = False
                if blanked:
                    blanked = not set_output(True)
            else:
                for p, f in list(fds.items()):
                    if f == fd:
                        os.close(fd)
                        del fds[p]
    else:
        time.sleep(5)
    now = time.monotonic()
    if now - last_stream_check > 5:
        last_stream_check = now
        if streaming():
            last_activity = now
        if MODE and not blanked and hdmi_connected():
            enforce_mode()
    if not hdmi_connected():
        # The TV is on another input (or off), so nobody is watching retro: stay awake and
        # reachable, and restart the idle clock so it doesn't suspend the moment the signal returns.
        last_activity = now
        blanked = False
        blank_tried = False
        continue
    idle = now - last_activity
    if idle > IDLE_SECS + SUSPEND_SECS:
        # Not gated on blanked: with the kiosk stopped there is no output to blank, but the
        # machine should still sleep. Resume restarts this service (system-sleep hook in
        # config.nix), which re-lights the output.
        subprocess.run([SYSTEMCTL, "suspend"])
        last_activity = time.monotonic()
    elif not blank_tried and idle > IDLE_SECS:
        blank_tried = True
        blanked = set_output(False)
