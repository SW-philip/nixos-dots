#!/usr/bin/env python3
"""theme-new.py — make a theme by picking its colours one at a time (`drmis new`).

Usage:
  theme-new.py [--light | --dark]
  theme-new.py --pair <theme>      its partner in the other mode, offering that
                                   theme's own colours first at every step
  theme-new.py --remake-lights     every light theme still on a glaring page, one after
                                   the other: keep the suggestion or pick your own
"""
import argparse
import random
import re
import subprocess
import sys
from pathlib import Path

import readchar
from rich.console import Console, Group
from rich.panel import Panel
from rich.style import Style
from rich.text import Text

sys.path.insert(0, str(Path(__file__).resolve().parent))

from theme_lib.legibility import legibility_problems
from theme_lib.naming import slugify
from theme_lib.pairs import find_theme, get_pair, join_group
from theme_lib.palette import lch
from theme_lib.paths import MAKE_WALLPAPER, THEMES_ROOT
from theme_lib.pick import (
    ACCENT_ORDER,
    ACCENT_STEPS,
    LIGHT_NIGHT_L,
    accent_options,
    clear_of,
    compose,
    fit_accent,
    fit_ground,
    ground_options,
    hue_name,
    suggest,
    surfaces_for,
)
from theme_lib.registry import _read_sh_palette, register_theme

STEPS = ("background", "main colour", "second colour", "third colour", "fourth colour",
         "error colour", "success colour")
SAMPLES = ("main", "second", "third", "fourth", "error", "success")
WIDTH = 66
K = readchar.key


class Session:
    """The picks so far and the options on offer. Knows nothing about the screen."""

    def __init__(self, light: bool, source: dict | None = None, rng: random.Random | None = None):
        self.light, self.source, self.rng = light, source, rng or random.Random()
        self.picks: list[str] = []
        self.shown: list[tuple[list[str], int]] = []  # options and cursor of each finished step
        self.deal()

    @property
    def done(self) -> bool:
        return len(self.picks) == len(STEPS)

    @property
    def current(self) -> str:
        return self.options[self.cursor]

    @property
    def own(self) -> str | None:
        """The paired theme's colour for this step, as it would look here."""
        if not self.source:
            return None
        if not self.picks:
            return fit_ground(self.source["NIGHT"], self.light)
        return fit_accent(self.picks[0], self.source[ACCENT_STEPS[len(self.picks) - 1][0]])

    def deal(self) -> None:
        self.cursor = 0
        if not self.picks:
            self.options = ground_options(self.light, self.rng, self.source)
        else:
            self.options = accent_options(self.picks[0], self.picks[1:], self.rng, self.source)

    def move(self, delta: int) -> None:
        self.cursor = (self.cursor + delta) % len(self.options)

    def pick(self) -> None:
        self.shown.append((self.options, self.cursor))
        self.picks.append(self.current)
        if not self.done:
            self.deal()

    def back(self) -> None:
        if self.picks:
            self.picks.pop()
            self.options, self.cursor = self.shown.pop()

    def add(self, color: str) -> str | None:
        """Offer a typed colour, fitted to the theme. Returns what to tell the user."""
        fitted = fit_accent(self.picks[0], color) if self.picks else fit_ground(color, self.light)
        self.options = [*self.options, fitted]
        self.cursor = len(self.options) - 1
        if not clear_of(fitted, self.picks[1:]):
            return "that is close to a colour you already picked"
        if fitted != color:
            return f"{color} became {fitted}, " + ("so text stays readable" if self.picks else "to suit a background")
        return None


def preview(night: str, accents: list[str]) -> Group:
    p = surfaces_for(night)

    def line(ground: str, *parts: tuple[str, str]) -> Text:
        t = Text(style=Style(bgcolor=p[ground]))
        for text, color in parts:
            t.append(text, Style(color=color, bgcolor=p[ground]))
        t.append(" " * max(0, WIDTH - t.cell_len))
        return t

    words = [(f"  {name}", c) for name, c in zip(SAMPLES, accents)]
    return Group(
        line("FADE", *[("  ●", c) for c in accents], ("   Wed 14:32", p["LIGHT"])),
        line("NIGHT"),
        line("NIGHT", ("  The quick brown fox jumps over the lazy dog", p["LIGHT"])),
        line("NIGHT", ("  softer text", p["DAWN"]), ("   faint text", p["HAZE"])),
        line("NIGHT", *words),
        line("NIGHT"),
        line("DUSK", ("  A card", p["LIGHT"]), *words),
        line("FADE", ("  A panel", p["LIGHT"]), *words),
    )


def render(console: Console, s: Session, note: str) -> None:
    console.clear()
    step = len(s.picks)
    rows = Text()
    for i, c in enumerate(s.options):
        here = i == s.cursor
        rows.append(" > " if here else "   ", style="bold")
        rows.append(f"{i + 1}  ", style="bold" if here else "dim")
        rows.append(" " * 10, Style(bgcolor=c))
        tag = ""
        if c in s.picks[1:]:
            tag = "  same as your " + STEPS[s.picks.index(c, 1)]
        elif c == s.own:
            tag = "  from the pair"
        rows.append(f"  {hue_name(c):<7} {c}{tag}\n", style="bold" if here else "")
    mode = "light" if s.light else "dark"
    console.print(Panel(rows, title=f"[bold]new {mode} theme[/bold]",
                        subtitle=f"{step + 1} of {len(STEPS)}: {STEPS[step]}", width=WIDTH + 4))
    trial = [*s.picks, s.current]
    console.print(Panel(preview(trial[0], trial[1:]), width=WIDTH + 4))
    if note:
        console.print(f"[yellow]{note}[/yellow]")
    console.print("[dim]↑↓ or 1-6 move · enter pick · r six more · backspace back · # own hex · q quit[/dim]")


def choose_mode(console: Console) -> bool | None:
    console.print("[bold]d[/bold]ark or [bold]l[/bold]ight?")
    while True:
        key = readchar.readkey().lower()
        if key in "dl":
            return key == "l"
        if key in ("q", K.ESC, K.CTRL_C):
            return None


def ask_hex(console: Console) -> str | None:
    raw = console.input("hex: #").strip().lstrip("#").lower()
    return f"#{raw}" if re.fullmatch(r"[0-9a-f]{6}", raw) else None


def run(console: Console, s: Session) -> bool:
    note = ""
    while not s.done:
        render(console, s, note)
        note = ""
        key = readchar.readkey()
        if key in ("q", "Q", K.ESC, K.CTRL_C):
            return False
        if key in (K.UP, "k"):
            s.move(-1)
        elif key in (K.DOWN, "j"):
            s.move(1)
        elif key.isdigit() and 1 <= int(key) <= len(s.options):
            s.cursor = int(key) - 1
        elif key in (K.ENTER, "\r", "\n"):
            s.pick()
        elif key in (K.BACKSPACE, "\x7f", "\x08"):
            s.back()
        elif key == "r":
            s.deal()
        elif key == "#":
            color = ask_hex(console)
            note = s.add(color) or "" if color else "that is not six hex digits"
    return True


def ask_name(console: Console, default: str | None, replaceable: str | None) -> str:
    """A free slug, or the current partner's once replacing it is confirmed."""
    while True:
        hint = f" [dim]({default})[/dim]" if default else ""
        slug = slugify(console.input(f"name it{hint}: ").strip() or default or "")
        if not slug:
            continue
        if find_theme(THEMES_ROOT, slug) is None:
            return slug
        if slug != replaceable:
            console.print(f"[red]{slug} already exists[/red]")
        elif console.input(f"replace the current {slug}? (y/N) ").strip().lower() == "y":
            return slug


def save(slug: str, light: bool, picks: list[str], source_dir: Path | None, root: Path = THEMES_ROOT,
         wallpaper: bool = True) -> list[str]:
    """Write the theme. Returns the slugs it pushed out of the pair group."""
    p = compose(picks[0], picks[1:])
    out = root / ("Light" if light else "Dark") / slug
    out.mkdir(parents=True, exist_ok=True)
    # Five seeds can't reproduce six picks, so `regen --force` must leave this alone.
    (out / "LOCKED").touch()
    (out / "wallpaper-blobs").write_text(f"{picks[1]} {picks[2]}\n")
    register_theme(slug, p, "picked", force=True, output_dir=out, accent_order=ACCENT_ORDER,
                   wallpaper=wallpaper)
    return join_group(out, source_dir, root) if source_dir else []


# Fitted by hand, and not to be replaced by a sweep.
KEEP = ("kid", "axolotl-light")


def to_remake(root: Path = THEMES_ROOT) -> list[tuple[Path, Path]]:
    """(light, dark partner) for each light theme whose page is outside the paper range.
    One that has been remade drops off the list, so a stopped run picks up where it was."""
    lo, hi = LIGHT_NIGHT_L
    found = []
    for d in sorted((root / "Light").iterdir()):
        dark = root / "Dark" / (get_pair(d) or "-")
        if d.name in KEEP or not dark.is_dir():
            continue
        page = lch(_read_sh_palette(d / f"palette-{d.name}.sh")["NIGHT"])[0]
        if not lo - 0.5 <= page <= hi + 0.5:
            found.append((d, dark))
    return found


def remake_lights(console: Console) -> None:
    todo, made = to_remake(), []
    for i, (light, dark) in enumerate(todo, 1):
        source = _read_sh_palette(dark / f"palette-{dark.name}.sh")
        night, accents = suggest(source, True)
        key = ""
        while key not in ("\r", "\n", "e", "s", "q"):
            console.clear()
            console.print(Panel(preview(source["NIGHT"], [source[slot] for slot, _ in ACCENT_STEPS]),
                                title=dark.name, width=WIDTH + 4))
            console.print(Panel(preview(night, accents), title=f"[bold]{light.name}[/bold]",
                                subtitle=f"{i} of {len(todo)}", width=WIDTH + 4))
            console.print("[dim]enter keep · e pick it yourself · s skip · q stop here[/dim]")
            key = readchar.readkey()
            if key in (K.ESC, K.CTRL_C, "Q"):
                key = "q"
            if key == "e":
                s = Session(True, source)
                if run(console, s):
                    night, accents = s.picks[0], s.picks[1:]
                key = ""  # back to this theme, to keep the result or not
        if key == "q":
            break
        if key != "s":
            save(light.name, True, [night, *accents], dark, wallpaper=False)
            made.append(light)

    console.clear()
    for i, d in enumerate(made, 1):
        console.print(f"wallpaper {i} of {len(made)}: {d.name}")
        if subprocess.run([sys.executable, str(MAKE_WALLPAPER), str(d)], stdout=subprocess.DEVNULL).returncode:
            console.print(f"[red]{d.name}: no wallpaper; run drmis regen --wallpapers-only[/red]")
    left = len(to_remake())
    console.print(f"\n{len(made)} remade, {left} left." + (" Run nrs to use them." if made else ""))


def main():
    ap = argparse.ArgumentParser(prog="drmis new", description="Make a theme by picking its colours one at a time.")
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--light", action="store_true")
    mode.add_argument("--dark", action="store_true")
    mode.add_argument("--pair", metavar="THEME", help="make this theme's partner in the other mode")
    mode.add_argument("--remake-lights", action="store_true", help="go through every light theme still on a glaring page")
    args = ap.parse_args()
    console = Console(highlight=False)
    if args.remake_lights:
        remake_lights(console)
        return

    source_dir = source = default = replaceable = None
    if args.pair:
        source_dir = find_theme(THEMES_ROOT, args.pair)
        if source_dir is None or source_dir.parent.name not in ("Dark", "Light"):
            sys.exit(f"drmis new: no theme '{args.pair}'")
        source = _read_sh_palette(source_dir / f"palette-{args.pair}.sh")
        light = source_dir.parent.name == "Dark"
        family = "Light" if light else "Dark"
        partner = get_pair(source_dir)
        if partner and (THEMES_ROOT / family / partner).is_dir():
            default = replaceable = partner
        else:
            default = f"{args.pair}-{family.lower()}"
    elif args.light or args.dark:
        light = args.light
    else:
        light = choose_mode(console)
        if light is None:
            return

    s = Session(light, source)
    try:
        finished = run(console, s)
        if finished:
            console.clear()
            console.print(Panel(preview(s.picks[0], s.picks[1:]), width=WIDTH + 4))
            slug = ask_name(console, default, replaceable)
    except (KeyboardInterrupt, EOFError):
        finished = False
    if not finished:
        console.print("nothing saved")
        return

    for problem in legibility_problems(compose(s.picks[0], s.picks[1:])):
        console.print(f"[yellow]{problem}[/yellow]")
    pushed = save(slug, light, s.picks, source_dir)
    console.print(f"\n[bold]{slug}[/bold] saved. Run nrs, then: drmis set {slug}")
    for old in pushed:
        console.print(f"{old} is no longer {args.pair}'s partner; it is still there on its own.")


if __name__ == "__main__":
    main()
