#!/usr/bin/env python3
"""Quantum Clock v4 — waybar custom module, streaming.

Modes: moon (default) · progress · natural · caliper · binary.
Modes latch until cycled back to moon; the hourly surprise fires from the
default mode only. Lunar phase: synodic reference-epoch method.

  quantum_clock.py stream   one JSON line per second (waybar exec)
  quantum_clock.py [show]   print one JSON line
  quantum_clock.py next     cycle mode      quantum_clock.py toggle  flip 12/24h
  quantum_clock.py lock     natural-language time (hyprlock)
  quantum_clock.py face [rings|hands|binary|glance]   tooltip face (no arg: cycle)

State lives in ~/.cache/quantum_clock/{mode,24h,face}; the 24h file is also read by
hyprlock and the greeter, so keep its format ("0"/"1").
"""
from __future__ import annotations

import json
import math
import os
import random
import signal
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from waybar_palette import Palette, sparkle

CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "quantum_clock"
MODE_FILE = CACHE_DIR / "mode"
H24_FILE = CACHE_DIR / "24h"
FACE_FILE = CACHE_DIR / "face"

CLOCK_DEFAULT = "moon"
CLOCK_MODES = ["moon", "progress", "natural", "caliper", "binary"]
SURPRISE_SECS = 5
SURPRISE_FADE = 0.3  # = the #custom-clock.dim opacity transition in style.nix

SYNODIC = 29.530588853
REF_NEW_JD = 2451550.259  # 2000-01-06 18:14 UTC

MOON_NAMES = ["New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous",
              "Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent"]
MOON_GLYPHS = ["󰽤", "󰽧", "󰽡", "󰽨", "󰽢", "󰽦", "󰽣", "󰽥"]

# Time-of-day arc (16 stops, 90 min apart): night->dawn->day->dusk->night.
# progress and binary both tint themselves from it via day_color().
HOUR_COLORS_HEX = [
    "0d1b2a", "1b2838", "2d1b69", "1d4ed8",
    "ea580c", "f59e0b", "22c55e", "14b8a6",
    "e0f2fe", "fde68a", "f97316", "ef4444",
    "ec4899", "f43f5e", "4f46e5", "1d4ed8",
]

AM_OBJECTS = ["A mote of dust", "A grain of pollen", "A poppy seed", "A sesame seed",
              "A lentil", "A green pea", "A blueberry", "A cherry", "A walnut",
              "A lime", "An orange", "A grapefruit", "A pomelo"]
PM_OBJECTS = ["A shadow", "A BB pellet", "A marble", "A film canister", "A golf ball",
              "A billiard ball", "A tennis ball", "A baseball", "A softball",
              "A bocce ball", "A grapefruit", "A cantaloupe", "A basketball"]

HOUR_NAMES = ["midnight", "one", "two", "three", "four", "five",
              "six", "seven", "eight", "nine", "ten", "eleven",
              "noon", "one", "two", "three", "four", "five",
              "six", "seven", "eight", "nine", "ten", "eleven"]
PAST_WORDS = ["", "five past", "ten past", "quarter past",
              "twenty past", "twenty-five past", "half past"]
NATURAL_LIT = 2
NATURAL_ACCENTS = ("SUN", "MOON", "METEOR", "STAR", "SPOT")
TO_WORDS = ["", "five to", "ten to", "quarter to", "twenty to", "twenty-five to"]


# ── State ─────────────────────────────────────────────────────

def read_text(path: Path, default: str) -> str:
    try:
        return path.read_text().strip() or default
    except OSError:
        return default


def write_text(path: Path, value: str) -> None:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    path.write_text(value + "\n")


def current_mode() -> str:
    return read_text(MODE_FILE, CLOCK_DEFAULT)


def next_mode() -> None:
    cur = current_mode()
    i = CLOCK_MODES.index(cur) if cur in CLOCK_MODES else -1
    write_text(MODE_FILE, CLOCK_MODES[(i + 1) % len(CLOCK_MODES)])


def toggle_24h() -> None:
    write_text(H24_FILE, "0" if read_text(H24_FILE, "0") == "1" else "1")


# ── Time ──────────────────────────────────────────────────────

def now_dt(ep: float | None = None) -> datetime:
    ep = time.time() if ep is None else ep
    tz = os.environ.get("CLOCK_TZ")
    return datetime.fromtimestamp(ep, ZoneInfo(tz) if tz else None)


def fmt(dt: datetime, h24: bool, seconds: bool = False) -> str:
    if h24:
        return dt.strftime("%H:%M:%S" if seconds else "%H:%M")
    return dt.strftime("%-I:%M:%S %p" if seconds else "%-I:%M %p")


def span(color: str, text: str, q: str = '"') -> str:
    return f"<span foreground={q}{color}{q}>{text}</span>"


# ── Lunar ─────────────────────────────────────────────────────

def lunar(ep: float):
    """-> (glyph, name, illum%, days_to_full, days_to_new)"""
    jd = ep / 86400.0 + 2440587.5
    frac = ((jd - REF_NEW_JD) / SYNODIC) % 1.0
    phase_days = frac * SYNODIC
    illum = int((1 - math.cos(frac * 2 * math.pi)) / 2 * 100 + 0.5)
    idx = int(frac * 8 + 0.5) % 8
    to_full = SYNODIC / 2 - phase_days
    if to_full < 0:
        to_full += SYNODIC
    return (MOON_GLYPHS[idx], MOON_NAMES[idx], illum,
            f"{to_full:.0f}", f"{SYNODIC - phase_days:.0f}")


# ── Time-of-day color ─────────────────────────────────────────

def hex_fields(h: int, m: int, s: int):
    """day = 4096 ticks (~21s): (hexhour, hexminute, hexsecond), shown in tooltips"""
    tick = (h * 3600 + m * 60 + s) * 4096 // 86400
    return tick // 256, (tick // 16) % 16, tick % 16


def lerp_rgb(a: str, b: str, blend: int) -> str:
    ca = [int(a[i:i + 2], 16) for i in (0, 2, 4)]
    cb = [int(b[i:i + 2], 16) for i in (0, 2, 4)]
    return "".join(f"{(x * (1000 - blend) + y * blend) // 1000:02x}" for x, y in zip(ca, cb))


def day_color(secs: int, p) -> str:
    """arc color at `secs` into the day, lifted 30% toward LIGHT so the near-black
    night stops stay visible on a dark bar"""
    pos = secs * 16 * 1000 // 86400
    i, blend = pos // 1000, pos % 1000
    arc = lerp_rgb(HOUR_COLORS_HEX[i % 16], HOUR_COLORS_HEX[(i + 1) % 16], blend)
    return "#" + lerp_rgb(arc, p["LIGHT"].lstrip("#"), 300)


# ── Other faces ───────────────────────────────────────────────

def render_progress(dt: datetime, h24: bool, p) -> str:
    secs = dt.hour * 3600 + dt.minute * 60 + dt.second
    filled = secs * 10 // 86400
    # each filled block carries the arc color of the time it stands for
    bar = "".join(span(day_color((i * 2 + 1) * 86400 // 20, p), "█") for i in range(filled))
    bar += span(p["HORIZON"], "░") * (10 - filled)
    return f'{bar} {span(day_color(secs, p), f"{secs * 100 // 86400}%")}  {fmt(dt, h24)}'


def render_caliper(dt: datetime, h24: bool, p) -> str:
    is_pm = dt.hour >= 12
    h12_secs = (dt.hour % 12) * 3600 + dt.minute * 60 + dt.second
    # 80 positions across 12h: a full ━ every ~9 min, fractional tip every ~67 s
    arm_x8 = (43200 - h12_secs if is_pm else h12_secs) * 80 // 43200
    arm_len, tip_idx = arm_x8 // 8, arm_x8 % 8
    level = 12 - dt.hour % 12 if is_pm else dt.hour % 12
    obj = (PM_OBJECTS if is_pm else AM_OBJECTS)[level]

    # the tip brightens toward the top of each hour
    tip_color = (p["MOON"], p["METEOR"], p["STAR"], p["LIGHT"])[dt.minute // 15]
    arm = span(p["MOON"], "━") * arm_len
    tip = span(tip_color, "▏▎▍▌▋▊▉"[tip_idx - 1]) if tip_idx else ""
    left, right = span(p["HAZE"], "┤"), span(p["HAZE"], "├")
    if arm_len or tip_idx:
        jaw = f'{arm}{tip}{left} {span(p["METEOR"], obj)} {right}{tip}{arm}'
    else:
        jaw = f'{left}{span(p["METEOR"], obj)}{right}'
    return f"{jaw}  {fmt(dt, h24)}"


def natural(dt: datetime) -> str:
    h, r = dt.hour, (dt.minute + 2) // 5 * 5
    if r == 60:
        r, h = 0, (h + 1) % 24
    if r == 0:
        return HOUR_NAMES[h] if h in (0, 12) else f"{HOUR_NAMES[h]} o'clock"
    if r <= 30:
        return f"{PAST_WORDS[r // 5]} {HOUR_NAMES[h]}"
    return f"{TO_WORDS[(60 - r) // 5]} {HOUR_NAMES[(h + 1) % 24]}"


def natural_markup(dt: datetime, p, base: str | None = None) -> str:
    """natural() with a couple of random letters in accent colors. Seeded by date +
    phrase so the picks hold still between ticks and reshuffle only when the phrase
    changes. `base` colors the rest; None leaves it to the host's text color."""
    phrase = natural(dt)
    rng = random.Random(dt.strftime("%Y%m%d ") + phrase)
    pool = [p[k] for k in NATURAL_ACCENTS if k in p]
    letters = [i for i, ch in enumerate(phrase) if ch.isalpha()]
    lit = {i: rng.choice(pool) for i in rng.sample(letters, min(NATURAL_LIT, len(letters)))} if pool else {}
    out = []
    for i, ch in enumerate(phrase):
        color = lit.get(i, base if ch.isalpha() else None)
        out.append(span(color, ch) if color else ch)
    return "".join(out)


def bcd_bits(dt: datetime):
    """rows of bit weights 8,4,2,1 x 6 digits of HHMMSS"""
    digits = [int(c) for c in dt.strftime("%H%M%S")]
    return digits


def render_binary(dt: datetime, p) -> str:
    lit = day_color(dt.hour * 3600 + dt.minute * 60 + dt.second, p)
    panel = ""
    for i, d in enumerate(bcd_bits(dt)):
        panel += "".join(span(lit, "█") if d & bit else span(p["HORIZON"], "░")
                         for bit in (8, 4, 2, 1))
        if i in (1, 3):
            panel += f' {span(p["HAZE"], ":")} '
        elif i < 5:
            panel += " "
    return panel


def binary_grid(dt: datetime, p) -> str:
    lit = day_color(dt.hour * 3600 + dt.minute * 60 + dt.second, p)
    digits = bcd_bits(dt)
    rows = []
    for bit in (8, 4, 2, 1):
        row = ""
        for i, d in enumerate(digits):
            row += span(lit, "█") if d & bit else span(p["HORIZON"], "░")
            row += "  " if i in (1, 3) else " " if i < 5 else ""
        rows.append(row)
    return "\n".join(rows)


# ── Tooltip face ──────────────────────────────────────────────

FACE_COLS, FACE_ROWS = 16, 8      # braille cells; 2x4 dots each -> a 32x32 dot face
FACE_W, FACE_H = FACE_COLS * 2, FACE_ROWS * 4
BRAILLE_BITS = ((0x01, 0x08), (0x02, 0x10), (0x04, 0x20), (0x40, 0x80))
FACES = ("rings", "hands", "binary", "glance")

Dots = dict[tuple[int, int], tuple[object, str]]  # (x, y) -> (rank, color)


def plot(dots: Dots, x: float, y: float, rank, color: str) -> None:
    key = (round(x), round(y))
    if 0 <= key[0] < FACE_W and 0 <= key[1] < FACE_H and (key not in dots or dots[key][0] < rank):
        dots[key] = (rank, color)


def braille(dots: Dots) -> list[str]:
    """one markup string per cell row; a cell takes the color of its highest-ranked dot"""
    rows = []
    for row in range(FACE_ROWS):
        out = ""
        for col in range(FACE_COLS):
            bits, best = 0, None
            for dy in range(4):
                for dx in range(2):
                    d = dots.get((col * 2 + dx, row * 4 + dy))
                    if d:
                        bits |= BRAILLE_BITS[dy][dx]
                        best = d if best is None or d[0] > best[0] else best
            ch = chr(0x2800 + bits)
            out += span(best[1], ch, "'") if best else ch
        rows.append(f"<span font_family='Hack Nerd Font Mono'>{out}</span>")
    return rows


def face_rings(dt: datetime, p) -> Dots:
    """three progress rings filling clockwise from 12: seconds outside, minutes in
    the middle, hours at the centre in the time-of-day arc color, on dim tracks"""
    cx, cy = (FACE_W - 1) / 2, (FACE_H - 1) / 2
    secs = dt.hour * 3600 + dt.minute * 60 + dt.second
    rings = (  # radius, fraction filled, lit color
        (FACE_W / 2 - 0.5, dt.second / 60, p["METEOR"]),
        (FACE_W / 2 - 5.5, (dt.minute + dt.second / 60) / 60, p["SPOT"]),
        (FACE_W / 2 - 10.5, (secs % 43200) / 43200, day_color(secs, p)),
    )
    dots: Dots = {}
    for ring, (r, frac, color) in enumerate(rings):
        n = int(2 * math.pi * r * 4)
        for i in range(n):
            t, lit = i / n, i / n < frac
            plot(dots, cx + r * math.sin(t * 2 * math.pi), cy - r * math.cos(t * 2 * math.pi),
                 (int(lit), ring), color if lit else p["HORIZON"])
    return dots


def face_hands(dt: datetime, p) -> Dots:
    """rim, twelve ticks (longer at the quarters) and hour/minute/second hands"""
    cx, cy, r = (FACE_W - 1) / 2, (FACE_H - 1) / 2, FACE_W / 2 - 0.5
    dots: Dots = {}

    def ray(turns: float, r0: float, r1: float, rank: int, color: str) -> None:
        a = turns * 2 * math.pi
        for i in range(int((r1 - r0) * 3) + 1):
            d = r0 + i / 3
            plot(dots, cx + d * math.sin(a), cy - d * math.cos(a), rank, color)

    for i in range(128):
        a = i / 128 * 2 * math.pi
        plot(dots, cx + r * math.sin(a), cy - r * math.cos(a), 0, p["HORIZON"])
    for i in range(12):
        ray(i / 12, r - (3.5 if i % 3 == 0 else 2), r - 1, 1, p["HAZE"])
    mins = dt.minute + dt.second / 60
    secs = dt.hour * 3600 + dt.minute * 60 + dt.second
    ray(((dt.hour % 12) + mins / 60) / 12, 0, r * 0.5, 2, day_color(secs, p))
    ray(mins / 60, 0, r * 0.78, 3, p["MOON"])
    ray(dt.second / 60, 0, r * 0.88, 4, p["SUN"])
    plot(dots, cx, cy, 5, p["LIGHT"])
    return dots


def face_binary(dt: datetime, p) -> Dots:
    """BCD lamps for HH MM SS: a column per digit, bit 8 on top; lit lamps are solid
    squares in the arc color, dark ones hollow"""
    lit = day_color(dt.hour * 3600 + dt.minute * 60 + dt.second, p)
    dots: Dots = {}
    xs = (0, 5, 11, 16, 22, 27)  # pairs grouped: HH  MM  SS
    for col, d in enumerate(bcd_bits(dt)):
        for row, bit in enumerate((8, 4, 2, 1)):
            x0, y0 = xs[col] + 1, row * 8 + 2
            on = bool(d & bit)
            for dx in range(4):
                for dy in range(4):
                    if on or dx in (0, 3) or dy in (0, 3):
                        plot(dots, x0 + dx, y0 + dy, int(on), lit if on else p["HORIZON"])
    return dots


# 3x5 pixel digits, drawn 2 wide x 3 tall like a phone's always-on screen
GLYPHS = {
    "0": ("###", "#.#", "#.#", "#.#", "###"), "1": (".#.", "##.", ".#.", ".#.", "###"),
    "2": ("###", "..#", "###", "#..", "###"), "3": ("###", "..#", ".##", "..#", "###"),
    "4": ("#.#", "#.#", "###", "..#", "..#"), "5": ("###", "#..", "###", "..#", "###"),
    "6": ("###", "#..", "###", "#.#", "###"), "7": ("###", "..#", ".#.", ".#.", ".#."),
    "8": ("###", "#.#", "###", "#.#", "###"), "9": ("###", "#.#", "###", "..#", "###"),
}
UNREAD_EVERY = 10  # seconds between swaync-client calls
_unread = (0.0, 0)


def unread() -> int:
    global _unread
    now = time.monotonic()
    if now - _unread[0] >= UNREAD_EVERY:
        try:
            out = subprocess.run(["swaync-client", "-c"], capture_output=True, text=True, timeout=1, check=False).stdout
            _unread = (now, int(out.strip() or 0))
        except (OSError, ValueError, subprocess.TimeoutExpired):
            _unread = (now, 0)
    return _unread[1]


def face_glance(dt: datetime, h24: bool, p) -> Dots:
    """always-on-display style: big dim pixel digits, a dot per unread notification
    underneath, and the whole thing drifting a dot each minute like the old phones
    did to dodge burn-in"""
    drift = dt.hour * 60 + dt.minute
    ox, oy = drift % 3, (drift // 3) % 4 + 5
    dots: Dots = {}
    draw_digits(dots, dt, h24, p["HAZE"], ox, oy)
    n = min(unread(), 8)
    start = ox + (29 - (n * 3 - 2)) // 2
    for i in range(n):
        plot(dots, start + i * 3, oy + 18, 2, p["SUN"])
        plot(dots, start + i * 3 + 1, oy + 18, 2, p["SUN"])
    return dots


# ── Natural mode's face: a car-stereo dot-matrix display ─────
# Small clock digits up top, the tooltip's facts crawling along the bottom as an
# LED ticker, and every few minutes a head-unit demo interlude takes the screen.

TICKER_FONT = {  # 3x5, one dot of spacing; digits come from GLYPHS
    "A": (".#.", "#.#", "###", "#.#", "#.#"), "B": ("##.", "#.#", "##.", "#.#", "##."),
    "C": (".##", "#..", "#..", "#..", ".##"), "D": ("##.", "#.#", "#.#", "#.#", "##."),
    "E": ("###", "#..", "##.", "#..", "###"), "F": ("###", "#..", "##.", "#..", "#.."),
    "G": (".##", "#..", "#.#", "#.#", ".##"), "H": ("#.#", "#.#", "###", "#.#", "#.#"),
    "I": ("###", ".#.", ".#.", ".#.", "###"), "J": ("..#", "..#", "..#", "#.#", ".#."),
    "K": ("#.#", "#.#", "##.", "#.#", "#.#"), "L": ("#..", "#..", "#..", "#..", "###"),
    "M": ("#.#", "###", "###", "#.#", "#.#"), "N": ("##.", "#.#", "#.#", "#.#", "#.#"),
    "O": (".#.", "#.#", "#.#", "#.#", ".#."), "P": ("##.", "#.#", "##.", "#..", "#.."),
    "Q": (".#.", "#.#", "#.#", "##.", ".##"), "R": ("##.", "#.#", "##.", "#.#", "#.#"),
    "S": (".##", "#..", ".#.", "..#", "##."), "T": ("###", ".#.", ".#.", ".#.", ".#."),
    "U": ("#.#", "#.#", "#.#", "#.#", "###"), "V": ("#.#", "#.#", "#.#", "#.#", ".#."),
    "W": ("#.#", "#.#", "###", "###", "#.#"), "X": ("#.#", "#.#", ".#.", "#.#", "#.#"),
    "Y": ("#.#", "#.#", ".#.", ".#.", ".#."), "Z": ("###", "..#", ".#.", "#..", "###"),
    ":": ("...", ".#.", "...", ".#.", "..."), "·": ("...", "...", ".#.", "...", "..."),
    ",": ("...", "...", "...", ".#.", "#.."), "-": ("...", "...", "###", "...", "..."),
    "'": (".#.", ".#.", "...", "...", "..."), " ": ("...",) * 5,
    **GLYPHS,
}
TICKER_Y = 25
TICKER_SPEED = 12          # dots per second
FAST_TICK = 0.1            # natural mode streams at 10 fps so the ticker can crawl
FX_SECS = 4.0
FX_GAP = (120, 360)        # seconds between interludes
FX_NAMES = ("spectrum", "tunnel", "wave", "burst")


def weekend_note(dt: datetime) -> tuple[str, str] | None:
    """-> (text, palette key)"""
    dow = dt.isoweekday()  # 1=Mon … 7=Sun
    if dow <= 4:
        n = 5 - dow
        return f"{n} day{'s' if n > 1 else ''} until the weekend", "SPOT"
    if dow == 5:
        return "weekend starts tomorrow", "SUN"
    return None


def ticker_segments(dt: datetime, h24: bool, p) -> list[tuple[str, str]]:
    """the tooltip_base facts as (text, color) runs, one loop of the crawl"""
    days = 366 if dt.year % 4 == 0 and (dt.year % 100 != 0 or dt.year % 400 == 0) else 365
    sep = (" · ", p["HORIZON"])
    segs = [(dt.strftime("%A, "), p["HAZE"]), (dt.strftime("%-d %B %Y"), p["LIGHT"]), sep,
            (f"week {dt.isocalendar()[1]} · day {dt.timetuple().tm_yday} of {days}", p["HAZE"]), sep]
    note = weekend_note(dt)
    if note:
        segs += [(note[0], p[note[1]]), sep]
    return segs + [(fmt(dt, h24, seconds=True), p["MOON"]), sep]


def draw_ticker(dots: Dots, segs: list[tuple[str, str]], ep: float) -> None:
    chars = [(ch, color) for text, color in segs for ch in text.upper() if ch in TICKER_FONT]
    loop = len(chars) * 4
    off = int(ep * TICKER_SPEED) % loop
    for start in (-off, loop - off):  # second copy so the loop wraps seamlessly
        for i, (ch, color) in enumerate(chars):
            x = start + i * 4
            if -3 < x < FACE_W:
                for gy, line in enumerate(TICKER_FONT[ch]):
                    for gx, px in enumerate(line):
                        if px == "#":
                            plot(dots, x + gx, TICKER_Y + gy, 1, color)


def draw_digits(dots: Dots, dt: datetime, h24: bool, color: str, ox: int, oy: int) -> None:
    """HH:MM in GLYPHS drawn 2x3, 29 dots wide and 15 tall; colon blinks"""
    hour = dt.hour if h24 else dt.hour % 12 or 12
    text = f"{hour:02d}{dt.minute:02d}" if h24 else f"{hour:>2}{dt.minute:02d}"
    x = ox
    for i, ch in enumerate(text):
        if ch in GLYPHS:
            for gy, line in enumerate(GLYPHS[ch]):
                for gx, px in enumerate(line):
                    if px == "#":
                        for dx in (0, 1):
                            for dy in (0, 1, 2):
                                plot(dots, x + gx * 2 + dx, oy + gy * 3 + dy, 1, color)
        x += 7
        if i == 1:
            if dt.second % 2 == 0:
                for y in (oy + 4, oy + 10):
                    plot(dots, x - 1, y, 1, color)
            x += 1


def face_natural(dt: datetime, h24: bool, p, ep: float) -> Dots:
    drift = dt.hour * 60 + dt.minute
    ox, oy = drift % 3, 1 + (drift // 3) % 2
    dots: Dots = {}
    draw_digits(dots, dt, h24, p["HAZE"], ox, oy)
    n = min(unread(), 8)
    start = ox + (29 - (n * 3 - 2)) // 2
    for i in range(n):
        plot(dots, start + i * 3, 21, 2, p["SUN"])
        plot(dots, start + i * 3 + 1, 21, 2, p["SUN"])
    draw_ticker(dots, ticker_segments(dt, h24, p), ep)
    return dots


def _wobble(t: float, seed: int) -> float:
    """0..1, smooth but busy: a few detuned sines per seed"""
    r = random.Random(seed)
    v = sum(math.sin(t * r.uniform(3, 11) + r.uniform(0, 6.3)) for _ in range(3))
    return min(1.0, max(0.0, 0.5 + v / 4.5))


def fx_spectrum(t: float, p, _dots: Dots) -> Dots:
    """eight analyzer bars with falling peak-hold dots"""
    def level(tt: float, b: int) -> int:
        return int(_wobble(tt, b) * 28 * max(0.0, min(1.0, tt * 2, (FX_SECS - tt) * 2)))

    dots: Dots = {}
    for b in range(8):
        h = level(t, b)
        peak = max(level(t - k * 0.05, b) - k for k in range(12))
        for x in range(b * 4, b * 4 + 3):
            for y in range(h):
                color = p["MOON"] if y < 12 else p["SPOT"] if y < 21 else p["SUN"]
                plot(dots, x, 31 - y, 1, color)
            if t < FX_SECS - 0.4:
                plot(dots, x, 31 - max(peak, h), 2, p["LIGHT"])
    return dots


def fx_tunnel(t: float, p, _dots: Dots) -> Dots:
    """squares zooming out of the centre, hue stepping per ring"""
    pool = [p[k] for k in NATURAL_ACCENTS if k in p]
    c = (FACE_W - 1) / 2
    dots: Dots = {}
    for k in range(5):
        z = (t * 1.6 + k / 5) % 1.0
        r = z * z * 17  # accelerate outward like a warp
        color = pool[(k + int(t * 1.6)) % len(pool)]
        steps = max(1, int(r * 8))
        for i in range(steps + 1):
            s = -r + 2 * r * i / steps
            for x, y in ((c + s, c - r), (c + s, c + r), (c - r, c + s), (c + r, c + s)):
                plot(dots, x, y, int(z * 10), color)
    return dots


def fx_wave(t: float, p, _dots: Dots) -> Dots:
    """two interfering sines sweeping across, joined into solid traces"""
    dots: Dots = {}
    amp = 13 * min(1.0, t * 2, (FX_SECS - t) * 2)
    for wave, (k, w, color) in enumerate(((0.28, 6.0, p["METEOR"]), (0.45, -8.5, p["SPOT"]))):
        prev = None
        for x in range(FACE_W):
            y = 15.5 + amp * math.sin(x * k + t * w) * math.cos(t * (1.3 + wave))
            lo, hi = (y, y) if prev is None else sorted((prev, y))
            for yy in range(round(lo), round(hi) + 1):
                plot(dots, x, yy, wave + 1, color)
            prev = y
    return dots


def fx_burst(t: float, p, dots: Dots) -> Dots:
    """the current screen flies apart and pulls itself back together"""
    pool = [p[k] for k in NATURAL_ACCENTS if k in p]
    u = math.sin(math.pi * t / FX_SECS) ** 2
    c = (FACE_W - 1) / 2
    out: Dots = {}
    for (x, y), (rank, color) in dots.items():
        r = random.Random(x * 97 + y)
        a, v = math.atan2(y - c, x - c) + r.uniform(-0.6, 0.6), r.uniform(8, 26)
        nx, ny = x + math.cos(a) * v * u, y + math.sin(a) * v * u + 9 * u * u
        plot(out, nx, ny, rank, r.choice(pool) if u > 0.15 else color)
    return out


FX = {"spectrum": fx_spectrum, "tunnel": fx_tunnel, "wave": fx_wave, "burst": fx_burst}


def current_face() -> str:
    face = read_text(FACE_FILE, FACES[0])
    return face if face in FACES else FACES[0]


def tooltip_face(dt: datetime, h24: bool, p) -> list[str]:
    face = current_face()
    if face == "hands":
        return braille(face_hands(dt, p))
    if face == "binary":
        return braille(face_binary(dt, p))
    if face == "glance":
        return braille(face_glance(dt, h24, p))
    return braille(face_rings(dt, p))


def beside_face(face: list[str], text: str) -> str:
    """face to the left of `text`, vertically centred against it"""
    lines = text.split("\n")
    blank = f"<span font_family='Hack Nerd Font Mono'>{chr(0x2800) * FACE_COLS}</span>"
    n = max(len(lines), len(face))
    top = (n - len(face)) // 2
    col = [blank] * top + face + [blank] * (n - len(face) - top)
    pad = (n - len(lines)) // 2
    lines = [""] * pad + lines + [""] * (n - len(lines) - pad)
    return "\n".join(f"{c}   {t}" for c, t in zip(col, lines))


# ── Tooltip + frame ───────────────────────────────────────────

def tooltip_base(dt: datetime, h24: bool, p) -> str:
    year = dt.year
    leap = year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
    q = lambda color, t: span(color, t, "'")  # noqa: E731
    note = weekend_note(dt)
    weekend = "\n" + q(p[note[1]], note[0]) if note else ""
    return (f"{q(p['HAZE'], dt.strftime('%A'))}, {q(p['LIGHT'], dt.strftime('%-d %B %Y'))}\n"
            f"{q(p['HAZE'], 'Week %d · Day %d of %d' % (dt.isocalendar()[1], dt.timetuple().tm_yday, 366 if leap else 365))}"
            f"{weekend}\n{q(p['MOON'], fmt(dt, h24, seconds=True))}")


def render(ep: float, mode: str, p, fx: tuple[str, float] | None = None) -> dict:
    """`fx` = (interlude name, start epoch); natural mode plays it while it runs"""
    dt = now_dt(ep)
    h24 = read_text(H24_FILE, "0") == "1"
    if mode == "natural":
        dots = face_natural(dt, h24, p, ep)
        if fx and 0 <= ep - fx[1] < FX_SECS:
            dots = FX[fx[0]](ep - fx[1], p, dots)
        return {"text": natural_markup(dt, p, p["HAZE"]), "tooltip": "\n".join(braille(dots)),
                "class": mode}
    base = tooltip_base(dt, h24, p)
    q = lambda color, t: span(color, t, "'")  # noqa: E731

    if mode == "moon":
        glyph, name, illum, to_full, to_new = lunar(ep)
        illum_color = (p["HORIZON"] if illum < 25 else p["HAZE"] if illum < 50
                       else p["MOON"] if illum < 75 else p["SPOT"])
        text = f'{span(p["SUN"], glyph)} {fmt(dt, h24)}'
        tip = (f"{q(p['SUN'], name)} · {q(illum_color, f'{illum}%')} illuminated\n"
               f"{q(p['MOON'], f'{to_full}d')} {q(p['HAZE'], 'to full moon')}  ·  "
               f"{q(p['HAZE'], f'{to_new}d to new moon')}\n\n{base}")
    elif mode == "progress":
        hh, mm, ss = hex_fields(dt.hour, dt.minute, dt.second)
        text = render_progress(dt, h24, p)
        tip = (f"{q(p['MOON'], 'Day progress')} · {q(p['HAZE'], 'hex')} "
               f"{q(p['SUN'], f'{hh:X}')}{q(p['HAZE'], '.')}{q(p['SPOT'], f'{mm:X}')}"
               f"{q(p['HAZE'], '.')}{q(p['METEOR'], f'{ss:X}')}\n\n{base}")
    elif mode == "caliper":
        text, tip = render_caliper(dt, h24, p), f"{q(p['METEOR'], 'Caliper clock')}\n\n{base}"
    elif mode == "binary":
        text = render_binary(dt, p)
        tip = (f"{q(p['MOON'], 'Binary clock (BCD)')} · {q(p['HAZE'], 'bit weights 8 4 2 1')}\n"
               f"{binary_grid(dt, p)}\n\n{base}")
    else:
        text, tip = fmt(dt, h24), base
    tip = beside_face(tooltip_face(dt, h24, p), tip)
    text = sparkle(text, p)
    return {"text": text, "tooltip": tip, "class": mode}


# ── Commands ──────────────────────────────────────────────────

def emit(frame: dict) -> None:
    sys.stdout.write(json.dumps(frame, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def stream() -> int:
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    palette = Palette()
    surprise_mode, surprise_until, last_stamp = None, 0.0, ""
    was_surprise = False
    fx, next_fx = None, time.time() + random.uniform(*FX_GAP)
    while True:
        ep = time.time()
        mode = current_mode()
        if ep >= next_fx:
            fx = (random.choice([n for n in FX_NAMES if not fx or n != fx[0]]), ep)
            next_fx = ep + FX_SECS + random.uniform(*FX_GAP)
        if mode == CLOCK_DEFAULT:
            dt = now_dt(ep)
            stamp = dt.strftime("%Y%m%d%H")
            # once per hour, flash a random non-default face for a few seconds
            if dt.minute == 0 and dt.second < SURPRISE_SECS and stamp != last_stamp:
                last_stamp = stamp
                surprise_mode = random.choice([m for m in CLOCK_MODES if m != CLOCK_DEFAULT])
                surprise_until = ep + SURPRISE_SECS
            if surprise_mode and ep < surprise_until:
                mode = surprise_mode
        is_surprise = mode == surprise_mode and ep < surprise_until
        try:
            if is_surprise != was_surprise:
                # dim the outgoing face; the new one fades up as the class drops
                frame = render(ep, current_mode() if is_surprise else surprise_mode, palette.get())
                emit({**frame, "class": [frame["class"], "dim"]})
                time.sleep(SURPRISE_FADE)
                ep = time.time()
            was_surprise = is_surprise
            emit(render(ep, mode, palette.get(), fx))
        except OSError as e:
            print(f"quantum-clock: palette: {e}", file=sys.stderr)
        tick = FAST_TICK if mode == "natural" else 1.0
        time.sleep(tick - time.time() % tick + 0.005)


def main(argv: list[str]) -> int:
    cmd = argv[1] if len(argv) > 1 else "show"
    if cmd == "stream":
        try:
            return stream()
        except BrokenPipeError:
            return 0
    if cmd == "next":
        next_mode()
    elif cmd == "toggle":
        toggle_24h()
    elif cmd == "face":
        if len(argv) > 2 and argv[2] not in FACES:
            print(f"faces: {' '.join(FACES)}", file=sys.stderr)
            return 2
        nxt = argv[2] if len(argv) > 2 else FACES[(FACES.index(current_face()) + 1) % len(FACES)]
        write_text(FACE_FILE, nxt)
    elif cmd == "lock":
        try:
            print(natural_markup(now_dt(), Palette().get()))
        except OSError:
            print(natural(now_dt()))
    elif cmd in ("help", "-h", "--help"):
        print(__doc__)
    else:
        emit(render(time.time(), current_mode(), Palette().get()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
