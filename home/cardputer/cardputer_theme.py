#!/usr/bin/env python3
"""Paint the Cardputer in the active drmis palette, over USB.

roro9stack draws in 256 colours (RGB332), so each role gets the nearest of those
that keeps the contrast the firmware asks of its own themes (test/test_palette).
"""
import fcntl
import glob
import os
import re
import select
import sys
import termios
import time

PALETTE = os.path.expanduser("~/.config/waybar/palette.sh")
PORTS = "/dev/serial/by-id/usb-Espressif_USB_JTAG_serial_debug_unit_*"

# (role, palette key, [(minimum contrast, role already picked)]), in the order they are picked.
RULES = [
    ("background", "NIGHT", []),
    ("text", "LIGHT", [(4.5, "background")]),
    ("bar", "FADE", [(4.5, "text")]),
    ("accent", "SUN", [(3, "background"), (2, "bar")]),
    ("onAccent", "NIGHT", [(3, "accent")]),
    ("muted", "HAZE", [(3, "background"), (1.3, "text")]),
    ("barMuted", "HAZE", [(2.5, "bar")]),
    ("faint", "FADE", [(1.15, "background"), (2, "accent")]),
    ("warning", "METEOR", [(3, "background"), (3, "onAccent")]),
    ("message", "MOON", [(3, "background"), (3, "onAccent")]),
    ("good", "AURORA", [(3, "background")]),
    ("red", "FLARE", [(2.5, "background")]),
    ("yellow", "SPOT", [(2.5, "background")]),
    ("violet", "ECLIPSE", [(2.5, "background")]),
]
# The firmware's Palette, in its order: what `theme set` takes.
ORDER = ["background", "text", "muted", "faint", "bar", "barMuted", "accent", "onAccent",
         "warning", "message", "good", "red", "yellow", "violet"]

# Every colour the frame buffer holds, as it shows them.
SHOWN = [(r * 0x49 >> 1, g * 0x49 >> 1, b * 0x55) for r in range(8) for g in range(8) for b in range(4)]


def linear(v):
    v /= 255
    return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4


def luminance(rgb):
    r, g, b = map(linear, rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def lab(rgb):
    r, g, b = map(linear, rgb)
    x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
    x, y, z = (t ** (1 / 3) if t > 0.008856 else 7.787 * t + 16 / 116 for t in (x, y, z))
    return 116 * y - 16, 500 * (x - y), 200 * (y - z)


def pick(want, rules):
    """The shown colour nearest `want` that meets every rule; if none does, the one that comes closest."""
    target = lab(want)
    ok = [c for c in SHOWN if all(contrast(c, other) >= least for least, other in rules)]
    if ok:
        return min(ok, key=lambda c: sum((p - q) ** 2 for p, q in zip(lab(c), target)))
    return max(SHOWN, key=lambda c: min(contrast(c, other) / least for least, other in rules))


def colours(palette):
    out = {}
    for role, key, rules in RULES:
        h = palette[key].lstrip("#")
        want = tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))
        out[role] = pick(want, [(least, out[other]) for least, other in rules])
    return out


def encode(c):
    return "".join("{:02x}{:02x}{:02x}".format(*c[role]) for role in ORDER)


def read_palette(path):
    with open(path) as f:
        return dict(re.findall(r'^\s*(?:export\s+)?([A-Z_]+)=["\']?(#[0-9a-fA-F]{6})', f.read(), re.MULTILINE))


def send(port, line, timeout=4):
    """The console's answer to one line, or None. The port opens without resetting the chip."""
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    try:
        fcntl.ioctl(fd, termios.TIOCEXCL)
        attrs = termios.tcgetattr(fd)
        attrs[0] = attrs[1] = attrs[3] = 0
        attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
        termios.tcsetattr(fd, termios.TCSANOW, attrs)
        termios.tcflush(fd, termios.TCIFLUSH)
        os.write(fd, line.encode() + b"\n")
        got, end = b"", time.monotonic() + timeout
        while (left := end - time.monotonic()) > 0:
            if not select.select([fd], [], [], left)[0]:
                break
            got += os.read(fd, 4096)
            for answer in got.split(b"\n")[:-1]:
                if answer.startswith((b"theme:", b"unknown", b"not available")):
                    return answer.decode(errors="replace").strip()
        return None
    finally:
        os.close(fd)


def main():
    line = "theme set " + encode(colours(read_palette(PALETTE)))
    if "--print" in sys.argv[1:]:
        print(line)
        return 0
    failed = 0
    for port in glob.glob(PORTS):
        # On a plug-in the firmware is still starting: ask again until its console answers.
        for _ in range(4):
            try:
                answer = send(port, line)
            except OSError as e:
                answer = f"{e.strerror}"
            if answer == "theme: set":
                break
            time.sleep(1)
        print(f"{os.path.basename(port)}: {answer or 'no answer'}")
        failed |= answer != "theme: set"
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
