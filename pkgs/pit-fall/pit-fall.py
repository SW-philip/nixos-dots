#!/usr/bin/env python3
"""Animated overview pit: nested workspaces drawn from the shapes in pit_bg.py's
wallpaper-pit.json. Squares occasionally fade, dissolve, return or fall off the
wall, and the outer rim of the screen they're square ash.

Textures are painted once (skin.py) and cached on disk. Squares at rest share one
render node, so a frame only draws what is changing.

Each monitor has its own animation, and its own layout and wear as long as there
are enough workspaces to go round.

One layer-shell BACKGROUND surface per monitor in the `wallpaper` namespace,
so niri's place-within-backdrop rule pins it exactly as it did swaybg. niri keeps
frame callbacks flowing to the backdrop even when nothing shows it, so the
animation runs only while niri's event stream reports the overview open;
otherwise the surfaces sit on their last frame and cost nothing.

  pit-fall [json]     default: ~/.local/state/wallpaper-pit.json
"""
import functools
import hashlib
import json
import math
import os
import random
import struct
import sys
import zlib
from dataclasses import dataclass
from pathlib import Path

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("Gsk", "4.0")
gi.require_version("Graphene", "1.0")
gi.require_version("Gtk4LayerShell", "1.0")
import skin
from gi.repository import Gdk, Gio, GLib, GLibUnix, Graphene, Gsk, Gtk
from gi.repository import Gtk4LayerShell as LS

STATE = Path.home() / ".local/state"
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "pit-fall"
LOOKS = STATE / "pit-fall-looks.json"  # connector -> look, so a monitor keeps its own
CACHE_KEEP = 24           # paintings kept on disk; one per theme and look
FPS = 30
RES = 1.25                # texture px per design px
DIM = 0.88                # light left after each step down into a nested workspace
DEPTH = 6                 # nested workspaces drawn; the last is a few px wide
PIECE_MIN = 16            # px; smaller squares stay part of the pane they sit in
GHOST = 0.07              # what stays on the wall where a square used to be
CHANGE_MAX = 60_000       # px²; bigger panes never leave, or the wall goes bald
GRAVITY = 1100.0          # px/s² in the 1920-wide design space
CHANGE_EVERY = (2.0, 5.0)   # seconds between quiet fades and dissolves starting
FALL_EVERY = (11.0, 26.0)   # seconds between falls
AWAY = (25.0, 80.0)
INCH = 92                 # design px, when a monitor won't say how big it is
INCH_RANGE = (70, 160)    # a TV across the room still needs a visible rim
DECAY = 1.35              # inches; how far in the fixed erosion reaches
MOTES = 260               # ash in flight, before splits
CELLS = 70                # rim cells dark at once
MAX_AWAY = 0.28           # share of squares that may be missing at once


def rgba(hexcol, alpha):
    c = Gdk.RGBA()
    c.parse(hexcol)
    c.alpha = max(0.0, min(1.0, alpha))
    return c


# Graphene.Rect().init(...) hands back a pointer into the temporary, which Python
# frees at once: GTK then reads garbage bounds and draws nothing. Keep the object.
def rect(x, y, w, h):
    r = Graphene.Rect()
    r.init(x, y, w, h)
    return r


def point(x, y):
    p = Graphene.Point()
    p.init(x, y)
    return p


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


class Painter:
    """Paints textures and caches them on disk, one file per theme and look. A file is
    a run of (width, height, size) headers and deflated pixels, in paint order."""

    HEADER = struct.Struct("<3I")

    def __init__(self, data, look, inch):
        self.shadow, self.inch = data["shadow"], inch
        # multiples of 64, the largest decay cell, keep the cells on their grid
        self.wear = look * 320, look * 576
        self.hue = data["levels"][0]["hue"]
        self.light = skin.hex_rgb(data.get("light") or self.hue)  # absent in older files
        self.screen = data["W"], data["H"]
        seed = json.dumps([data, look, inch], sort_keys=True).encode()
        for src in (__file__, skin.__file__):
            seed += Path(src).read_bytes()
        self.path = CACHE / f"{hashlib.sha256(seed).hexdigest()[:24]}.bin"
        self.cached = self.load()
        self.fresh = []

    def load(self):
        """Every cached texture, or none: a partial set would land on the wrong squares."""
        try:
            raw, at, out = self.path.read_bytes(), 0, []
            while at < len(raw):
                w, h, size = self.HEADER.unpack_from(raw, at)
                at += self.HEADER.size
                px = zlib.decompress(raw[at:at + size])
                if len(px) != w * h * 4:
                    raise ValueError("wrong texture size")
                out.append(self.texture(w, h, px))
                at += size
            self.path.touch()
            return iter(out)
        except FileNotFoundError:
            return None
        except (OSError, ValueError, struct.error, zlib.error) as e:
            print(f"pit-fall: repainting, bad cache: {e}", file=sys.stderr)
            return None

    @staticmethod
    @functools.cache
    def maps():
        return skin.Maps()

    def __call__(self, box, scale, x, y, draw):
        """A texture covering box (local units), whose corner is at x, y on screen."""
        if self.cached:
            return next(self.cached)
        origin = int(y * RES), int(x * RES)
        cv = skin.Canvas(self.maps(), box, scale, RES, self.shadow, self.light, origin, self.wear)
        draw(cv)
        cv.decay(*self.screen, RES, skin.hex_rgb(self.hue), self.inch * DECAY)
        px = cv.bytes()
        self.fresh.append((cv.w, cv.h, zlib.compress(px, 1)))
        return self.texture(cv.w, cv.h, px)

    @staticmethod
    def texture(w, h, px):
        return Gdk.MemoryTexture.new(w, h, Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED, GLib.Bytes.new(px), w * 4)

    def save(self):
        if not self.fresh:
            return
        try:
            CACHE.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(f".{os.getpid()}")
            with tmp.open("wb") as f:
                for w, h, blob in self.fresh:
                    f.write(self.HEADER.pack(w, h, len(blob)) + blob)
            tmp.replace(self.path)
            for old in sorted(CACHE.glob("*.bin"), key=lambda p: p.stat().st_mtime, reverse=True)[CACHE_KEEP:]:
                old.unlink()
        except OSError as e:
            print(f"pit-fall: cache not written: {e}", file=sys.stderr)


def quarters(x, y, w, h, rng, depth, out):
    """Fractal tiling of a square, each tile with its own moment to go."""
    for i in range(4):
        q = (x + (i % 2) * w / 2, y + (i // 2) * h / 2, w / 2, h / 2)
        if min(q[2], q[3]) > 12 and (depth < 1 or (depth < 3 and rng.random() < 0.45)):
            quarters(*q, rng, depth + 1, out)
        else:
            out.append((*q, rng.random()))


def group(shapes, scale):
    """Split a pane into its frame and the squares hung directly inside it."""
    base, groups, home = [], [], None
    for i, s in enumerate(shapes):
        x, y, w, h = s[:4]
        if home and x >= home[0] - 1 and y >= home[1] - 1 and x + w <= home[2] + 1 and y + h <= home[3] + 1:
            groups[-1].append(s)
        elif i and min(w, h) * scale >= PIECE_MIN:
            home = (x, y, x + w, y + h)
            groups.append([s])
        else:
            home = None
            base.append(s)
    return base, groups


class Square:
    """A picture on the wall: its own paint plus any squares hung on it."""

    def __init__(self, shapes, ox, oy, scale, rng, paint):
        x0 = min(s[0] for s in shapes) - 6
        y0 = min(s[1] for s in shapes) - 6
        x1 = max(s[0] + s[2] for s in shapes) + 6
        y1 = max(s[1] + s[3] for s in shapes) + 6
        self.x, self.y = ox + x0 * scale, oy + y0 * scale
        self.w, self.h = (x1 - x0) * scale, (y1 - y0) * scale
        # the texture also has to hold the shadows, which reach past the square
        pad = 2 * max(0, *(s[-1] for s in shapes))
        box = (x0 - pad, y0 - pad, x1 - x0 + 2 * pad, y1 - y0 + 2 * pad)
        self.area = (ox + box[0] * scale, oy + box[1] * scale, box[2] * scale, box[3] * scale)

        def draw(cv):
            for shape in shapes:
                cv.shape(shape)

        self.texture = paint(box, scale, *self.area[:2], draw)
        self.kids, self.parent = [], None
        # some were always fainter: a still, uneven memory
        self.alpha = rng.choice((1.0, 1.0, 0.95, 0.85, 0.65))
        self.state = "home"
        self.t = 0.0

    def busy(self):
        return self.state not in ("home", "away")


@dataclass(slots=True)
class Mote:
    x: float
    y: float
    size: float
    rgb: tuple
    strength: float
    vx: float
    vy: float
    age: float = 0.0


@dataclass(slots=True)
class Hole:
    x: float
    y: float
    size: float
    life: float
    age: float = 0.0


class Ash:
    """Squares that break off the rim of the screen and drift outward, splitting as
    they go, and the holes they briefly leave."""

    def __init__(self, data, inch):
        self.W, self.H, self.inch = data["W"], data["H"], inch
        self.rng = random.Random()
        self.ground, self.hue = data["ground"], data["levels"][0]["hue"]
        self.panes = []
        for (px, py, pw, ph), shapes in zip(data["panes"], data["levels"][0]["panes"]):
            fills = [s[6] for s in shapes if s[6]] or [self.hue]
            self.panes.append((px * self.W, py * self.H, pw * self.W, ph * self.H, fills))
        self.motes, self.holes = [], []
        for _ in range(300):  # already under way when first shown
            self.advance(0.1)

    def rim(self, bias):
        """A point within an inch of the edge; a higher bias puts it further in."""
        rng = self.rng
        deep = self.inch * rng.random() ** (1 / bias)
        along = rng.random() * (self.W + self.H)
        if along < self.W:
            return along, deep if rng.random() < 0.5 else self.H - deep
        return deep if rng.random() < 0.5 else self.W - deep, along - self.W

    def colour(self, x, y):
        rng = self.rng
        if rng.random() < 0.3:
            return self.hue
        nearest = min(self.panes, key=lambda p: max(p[0] - x, x - p[0] - p[2], 0) + max(p[1] - y, y - p[1] - p[3], 0))
        return rng.choice(nearest[4])

    def shed(self, x, y, size, faintest):
        rng = self.rng
        rgb = skin.hex_rgb(self.colour(x, y))
        strength = rng.uniform(faintest, 0.9)
        # tinted toward the edge colour, or a dark pane's ash vanishes against the ground
        k = 0.4 if sum(rgb) < 1.2 else 0.1
        rgb = tuple(c + (e - c) * k for c, e in zip(rgb, skin.hex_rgb(self.hue)))
        # mostly straight at the nearest edge, partly away from the centre
        cx, cy = (x - self.W / 2) / (self.W / 2), (y - self.H / 2) / (self.H / 2)
        nx = math.copysign(math.exp(-min(x, self.W - x) / self.inch), cx) + cx * 0.35
        ny = math.copysign(math.exp(-min(y, self.H - y) / self.inch), cy) + cy * 0.35
        norm, pace = math.hypot(nx, ny), rng.uniform(5, 13)
        vx = nx / norm * pace + rng.uniform(-1.5, 1.5)
        vy = ny / norm * pace + rng.uniform(-1.5, 1.5)
        self.motes.append(Mote(x, y, size, rgb, strength, vx, vy))

    def split(self, m):
        rng, half = self.rng, m.size / 2
        for i in rng.sample(range(4), 3):  # the fourth quarter is lost
            col, row = i % 2, i // 2
            vx = m.vx * rng.uniform(0.7, 1.4) + (col - 0.5) * 3
            vy = m.vy * rng.uniform(0.7, 1.4) + (row - 0.5) * 3
            self.motes.append(Mote(m.x + col * half, m.y + row * half, half, m.rgb, m.strength * 0.92, vx, vy, m.age))

    def advance(self, dt):
        rng = self.rng
        if len(self.holes) < CELLS and rng.random() < dt * 10:
            x, y = self.rim(1.6)
            size = rng.choice((3.2, 3.2, 6.4, 6.4, 6.4, 12.8, 12.8))
            x, y = x // size * size, y // size * size
            self.holes.append(Hole(x, y, size, rng.uniform(4, 11)))
            self.shed(x, y, size, faintest=0.6)
        if len(self.motes) < MOTES and rng.random() < dt * 22:
            self.shed(*self.rim(2.2), rng.choice((2, 3, 3, 5)), faintest=0.45)
        for h in self.holes:
            h.age += dt
        self.holes = [h for h in self.holes if h.age < h.life]
        whole, breaking = [], []
        for m in self.motes:
            m.age += dt
            if not (-m.size < m.x < self.W and -m.size < m.y < self.H):
                continue
            pull = smooth(m.age / 2) * (1 + 0.06 * m.age)
            m.x += m.vx * pull * dt
            m.y += m.vy * pull * dt
            breaks = m.size > 4 and m.age > 1.5 and rng.random() < dt * 0.35
            (breaking if breaks else whole).append(m)
        self.motes = whole
        for m in breaking:
            self.split(m)

    def draw(self, snap, k, ox, oy, dpr):
        """Draw in widget px (design px * k + offset), on whole device px (dpr per widget
        px) and with alpha in steps, so edges stay hard."""

        def snapped(v):
            return round(v * dpr) / dpr

        def block(q):
            side = max(1 / dpr, snapped(q.size * k))
            return rect(snapped(ox + q.x * k), snapped(oy + q.y * k), side, side)

        for h in self.holes:
            alpha = math.ceil(4 * min(1, h.age, h.life - h.age)) / 4
            snap.append_color(rgba(self.ground, 0.92 * alpha), block(h))
        for m in self.motes:
            margin = min(m.x, m.y, self.W - m.x - m.size, self.H - m.y - m.size)
            near_edge = max(0.12, min(1, margin / (self.inch * 0.7) + 0.15))
            c = Gdk.RGBA()
            c.red, c.green, c.blue = m.rgb
            c.alpha = math.ceil(6 * m.strength * min(1, m.age / 0.8) * near_edge) / 6 * 0.85
            snap.append_color(c, block(m))


class Sim:
    """One monitor's pit. Looks start from different workspaces of the same theme."""

    def __init__(self, data, look=0, inch=INCH):
        start = look % len(data["levels"])
        data = {**data, "levels": data["levels"][start:] + data["levels"][:start]}
        W, H = self.W, self.H = data["W"], data["H"]
        self.rng = random.Random()
        rng = random.Random(3)  # the hanging itself never changes
        sx, sy, sc = data["spine"]
        fx, fy = W * sx / (1 - sc), H * sy / (1 - sc)
        paint = Painter(data, look, inch)
        self.walls, self.squares = [], []
        for d in range(DEPTH):
            lv = data["levels"][d % len(data["levels"])]
            s = sc ** d
            ox, oy = fx * (1 - s), fy * (1 - s)
            tops = []
            for (px, py, _, _), shapes in zip(data["panes"], lv["panes"]):
                base, groups = group(shapes, s)
                x, y = ox + px * W * s, oy + py * H * s
                top = Square(base, x, y, s, rng, paint)
                for g in groups:
                    kid = Square(g, x, y, s, rng, paint)
                    kid.parent = top
                    top.kids.append(kid)
                for q in (top, *top.kids):
                    q.alpha *= DIM ** d
                tops.append(top)
                self.squares += [top, *top.kids]
            draw = functools.partial(skin.Canvas.wall, w=W, h=H, bg=lv["bg"], hue=lv["hue"], depth=d, dim=DIM)
            wall = paint((0, 0, W, H), s, ox, oy, draw)
            self.walls.append((rect(ox, oy, W * s, H * s), wall, tops))
        paint.save()
        # what the overview's cards leave in view is where things should happen
        self.seen = [q for q in self.squares if min(q.w, q.h) >= 10 and q.w * q.h < CHANGE_MAX
                     and not (W * 0.25 < q.x and q.x + q.w < W * 0.75 and H * 0.25 < q.y)]
        for q in self.rng.sample(self.seen, int(len(self.seen) * MAX_AWAY * 0.6)):
            q.state, q.t = "away", self.rng.uniform(0, AWAY[1])
        self.next_change, self.next_fall = 0.5, self.rng.uniform(3, 8)
        self.still = None
        self.ash = Ash(data, inch)

    def free(self, q):
        """Hanging at rest, with nothing above or below it in the middle of changing."""
        return (q.state == "home" and (q.parent is None or q.parent.state == "home")
                and not any(k.busy() for k in q.kids))

    def begin(self, q, state):
        rng = self.rng
        q.state, q.age = state, 0.0
        q.life = rng.uniform(8, 18)
        if state in ("dissolve", "gather"):
            q.tiles = []
            quarters(*q.area, rng, 0, q.tiles)
        elif state == "fall":
            q.side = rng.choice((-1, 1))  # which top corner still holds
            q.angle = q.spin = q.dx = q.dy = q.vx = q.vy = 0.0
            q.slip, q.hang = rng.uniform(0.5, 1.1), rng.uniform(1.2, 2.6)
        self.still = None

    def advance(self, dt):
        rng = self.rng
        self.ash.advance(dt)
        self.next_change -= dt
        self.next_fall -= dt
        if self.next_change <= 0:
            self.next_change = rng.uniform(*CHANGE_EVERY)
            away = sum(q.state != "home" for q in self.seen)
            home = [q for q in self.seen if self.free(q)]
            if home and away < len(self.seen) * MAX_AWAY:
                # mostly small ones: the fewer px that change, the less sure you are
                q = rng.choices(home, [1 / (q.w * q.h) ** 0.4 for q in home])[0]
                self.begin(q, rng.choice(("fade", "dissolve")))
        if self.next_fall <= 0:
            self.next_fall = rng.uniform(*FALL_EVERY)
            able = [q for q in self.seen if self.free(q) and 22 <= min(q.w, q.h)]
            if able:
                self.begin(rng.choices(able, [1 / (q.w * q.h) ** 0.3 for q in able])[0], "fall")
        for q in self.squares:
            if q.state == "away":
                q.t -= dt
                if q.t <= 0 and (q.parent is None or q.parent.state == "home"):
                    self.begin(q, rng.choice(("return", "gather")))
            elif q.state == "fall":
                self.fall(q, dt)
            elif q.busy():
                q.age += dt
                if q.age >= q.life:
                    self.settle(q, "home" if q.state in ("return", "gather") else "away")

    def settle(self, q, state):
        q.state, q.t = state, self.rng.uniform(*AWAY)
        self.still = None

    def fall(self, q, dt):
        q.age += dt
        if q.age < q.slip:
            # the first corner gives a hair, and holds
            q.angle = q.side * 0.045 * smooth(q.age / 0.25)
            return
        if q.age < q.slip + q.hang:
            # a pendulum on the remaining corner, settling toward hanging plumb
            rest = math.atan2(q.w, q.h)
            pull = 1.5 * GRAVITY / math.hypot(q.w, q.h) * math.sin(rest - q.side * q.angle)
            q.spin += (q.side * pull - 2.2 * q.spin) * dt
            q.angle += q.spin * dt
            return
        if not q.vy:
            q.vy = 1.0
            q.spin *= 0.5
        q.vy += GRAVITY * dt
        q.dy += q.vy * dt
        q.angle += q.spin * dt
        if q.y + q.dy > self.H + q.w:
            self.settle(q, "away")

    def draw(self, snap):
        if self.still is None:
            s = Gtk.Snapshot()
            for box, wall, tops in self.walls:
                s.append_scaled_texture(wall, Gsk.ScalingFilter.LINEAR, box)
                for top in tops:
                    self.hang(s, top, False)
            self.still = s.to_node()
        snap.append_node(self.still)
        for q in self.squares:
            if q.busy():
                self.changing(snap, q)

    def hang(self, snap, q, whole, alpha=1.0):
        """q and its kids at rest; busy ones are left out unless they travel with q."""
        if q.busy() and not whole:
            return
        a = q.alpha * alpha * (GHOST if q.state == "away" else 1)
        self.texture(snap, q.texture, rect(*q.area), a)
        for k in q.kids:
            self.hang(snap, k, False, alpha * (GHOST if q.state == "away" else 1))

    def changing(self, snap, q):
        if q.state == "fall":
            self.texture(snap, q.texture, rect(*q.area), q.alpha * GHOST)
            px = q.x if q.side > 0 else q.x + q.w
            snap.save()
            snap.translate(point(px + q.dx, q.y + q.dy))
            snap.rotate(math.degrees(q.angle))
            snap.translate(point(-px, -q.y))
            self.hang(snap, q, True, 1 - 0.7 * smooth(q.dy / 700))
            snap.restore()
            return
        k = q.age / q.life
        if q.state in ("return", "gather"):
            k = 1 - k
        if q.state in ("fade", "return"):
            self.hang(snap, q, True, 1 - (1 - GHOST) * smooth(k))
            return
        # dissolve: tiles go quietly, each in its own time, without moving
        for tx, ty, tw, th, hold in q.tiles:
            x0, y0 = round(tx), round(ty)
            x1, y1 = round(tx + tw), round(ty + th)
            snap.push_clip(rect(x0, y0, x1 - x0, y1 - y0))
            self.hang(snap, q, True, 1 - (1 - GHOST) * smooth(k * 2.2 - hold * 1.2))
            snap.pop()

    @staticmethod
    def texture(snap, tex, box, alpha):
        snap.push_opacity(alpha)
        snap.append_scaled_texture(tex, Gsk.ScalingFilter.LINEAR, box)
        snap.pop()


class Pit(Gtk.Widget):
    def __init__(self, sim, ground, running):
        super().__init__()
        self.sim, self.ground = sim, ground
        self.last = None
        self.tick_id = 0
        self.animate(running)

    def animate(self, on):
        if on and not self.tick_id:
            self.last = None  # resume rather than jump
            self.tick_id = self.add_tick_callback(self.tick)
        elif not on and self.tick_id:
            self.remove_tick_callback(self.tick_id)
            self.tick_id = 0

    def tick(self, widget, clock):
        now = clock.get_frame_time() / 1e6
        if self.last is None:
            self.last = now
        dt = now - self.last
        if dt >= 1 / FPS - 0.002:
            self.last = now
            self.sim.advance(min(dt, 0.1))
            self.queue_draw()
        return GLib.SOURCE_CONTINUE

    def do_snapshot(self, snap):
        w, h = self.get_width(), self.get_height()
        sim = self.sim
        k = max(w / sim.W, h / sim.H)
        ox, oy = (w - sim.W * k) / 2, (h - sim.H * k) / 2
        snap.push_clip(rect(0, 0, w, h))
        snap.append_color(self.ground, rect(0, 0, w, h))
        snap.save()
        snap.translate(point(ox, oy))
        snap.scale(k, k)
        sim.draw(snap)
        snap.restore()
        # drawn unscaled, so it can land on whole pixels
        sim.ash.draw(snap, k, ox, oy, self.get_native().get_surface().get_scale())
        snap.pop()


def inch_on(mon, W, H):
    """An inch of this monitor in design px."""
    geo, mm = mon.get_geometry(), mon.get_width_mm()
    if not mm:
        return INCH
    k = max(geo.width / W, geo.height / H)
    return min(max(round(25.4 * geo.width / mm / k), INCH_RANGE[0]), INCH_RANGE[1])


class App:
    def __init__(self, data):
        self.data = data
        self.ground = rgba(data["ground"], 1)
        self.windows = {}
        self.sims = {}  # outlive their windows: kanshi drops and re-adds monitors often
        try:
            self.looks = json.loads(LOOKS.read_text())
        except (OSError, ValueError):
            self.looks = {}
        self.overview = False
        self.watch_overview()
        self.display = Gdk.Display.get_default()
        self.monitors = self.display.get_monitors()
        self.monitors.connect("items-changed", lambda *_: self.sync())
        self.sync()

    def watch_overview(self):
        try:
            proc = Gio.Subprocess.new(["niri", "msg", "--json", "event-stream"],
                                      Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error:
            self.set_overview(True)  # no niri IPC: just animate
            return
        self.events = Gio.DataInputStream.new(proc.get_stdout_pipe())
        self.events.read_line_async(GLib.PRIORITY_DEFAULT, None, self.on_event)

    def on_event(self, stream, res):
        line, _ = stream.read_line_finish_utf8(res)
        if line is None:
            self.set_overview(True)  # stream died (niri restart): fail animated, not frozen
            return
        if '"OverviewOpenedOrClosed"' in line:
            self.set_overview(json.loads(line)["OverviewOpenedOrClosed"]["is_open"])
        stream.read_line_async(GLib.PRIORITY_DEFAULT, None, self.on_event)

    def set_overview(self, is_open):
        self.overview = is_open
        for win in self.windows.values():
            win.get_child().animate(is_open)

    def look_for(self, connector):
        """The connector's own look, or the lowest one nobody has."""
        if connector not in self.looks:
            taken = set(self.looks.values())
            self.looks[connector] = next(n for n in range(len(taken) + 1) if n not in taken)
            try:
                LOOKS.write_text(json.dumps(self.looks))
            except OSError as e:
                print(f"pit-fall: looks not saved: {e}", file=sys.stderr)
        return self.looks[connector]

    def sim_for(self, mon):
        connector = mon.get_connector() or "unknown"
        key = connector, inch_on(mon, self.data["W"], self.data["H"])
        if key not in self.sims:
            self.sims[key] = Sim(self.data, self.look_for(connector), key[1])
        return self.sims[key]

    def sync(self):
        current = [self.monitors.get_item(i) for i in range(self.monitors.get_n_items())]
        for mon in list(self.windows):
            if mon not in current:
                self.windows.pop(mon).destroy()
        # left to right, so the first ever run hands out looks in that order
        for mon in sorted(current, key=lambda m: (m.get_geometry().x, m.get_geometry().y)):
            if mon not in self.windows:
                self.windows[mon] = self.make_window(mon)

    def make_window(self, mon):
        win = Gtk.Window()
        LS.init_for_window(win)
        LS.set_layer(win, LS.Layer.BACKGROUND)
        LS.set_namespace(win, "wallpaper")
        LS.set_monitor(win, mon)
        for edge in (LS.Edge.TOP, LS.Edge.BOTTOM, LS.Edge.LEFT, LS.Edge.RIGHT):
            LS.set_anchor(win, edge, True)
        LS.set_exclusive_zone(win, -1)
        LS.set_keyboard_mode(win, LS.KeyboardMode.NONE)
        win.set_child(Pit(self.sim_for(mon), self.ground, self.overview))
        win.present()
        return win


def main():
    meta = Path(sys.argv[1]) if len(sys.argv) > 1 else STATE / "wallpaper-pit.json"
    data = json.loads(meta.read_text())
    if not LS.is_supported():
        sys.exit("pit-fall: compositor lacks wlr-layer-shell")
    Gtk.init()
    _app = App(data)  # held for the life of the loop
    loop = GLib.MainLoop()
    GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, 15, loop.quit)
    loop.run()


if __name__ == "__main__":
    main()
