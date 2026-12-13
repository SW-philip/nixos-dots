"""Per-pixel materials for pit-fall, themed as decade-old shop-window hardware.

Panels are smoked glass over circuit traces, chips are keycaps, wells are dead
screens, notes are LEDs and outlines are burn-in. Colours come from the theme;
wear comes from seeded tileable maps, so a theme always renders the same.
"""
import functools
import math

import numpy as np

N = 1024  # side of the tileable maps, in texture px
F = np.float32
SUNBURN = np.array([1.13, 1.02, 0.80], F)  # UV yellowing, as an RGB gain
DUST = np.array([1.0, 0.97, 0.90], F)      # RGB gain on the light colour
SUN = np.array([-0.50, -0.66, 0.56], F)
SUN /= np.linalg.norm(SUN)
HALF = SUN + np.array([0, 0, 1], F)
HALF /= np.linalg.norm(HALF)


def hex_rgb(h):
    return tuple(int(h[i:i + 2], 16) / 255 for i in (1, 3, 5))


def step(lo, hi, v):
    t = np.clip((v - lo) / (hi - lo), 0, 1)
    return t * t * (3 - 2 * t)


class Maps:
    """Surface detail as tileable height and mask fields."""

    def __init__(self):
        self.rng = np.random.default_rng(11)
        fy = np.fft.fftfreq(N)[:, None] * N
        fx = np.fft.rfftfreq(N)[None, :] * N
        self.f = np.hypot(fx, fy)
        self.f[0, 0] = 1
        self.cloud = self.noise(self.f ** -2.2)
        self.grain = self.noise(self.f ** -0.8 * (self.f > 12) * (self.f < 330))
        self.traces, self.vias = self.circuit(34)
        self.smear = self.wipes(7)
        self.prints = self.fingers(7)
        self.specks = np.clip(self.blur(self.rng.random((N, N)) > 0.9985, 0.75) * 4, 0, 1)
        self.scuff = self.scratches(26)
        self.crumble = self.cells()

    def noise(self, spectrum):
        out = np.fft.irfft2(np.fft.rfft2(self.rng.standard_normal((N, N))) * spectrum, s=(N, N))
        out -= out.mean()
        return (out / out.std()).astype(F)

    def blur(self, img, sigma):
        k = np.exp(-2 * (math.pi * sigma * self.f / N) ** 2)
        k[0, 0] = 1
        return np.fft.irfft2(np.fft.rfft2(img) * k, s=(N, N)).astype(F)

    def circuit(self, runs):
        """Bundles of parallel traces with 45 degree turns, and the vias at their ends."""
        line, via = np.zeros((N, N), F), np.zeros((N, N), F)
        turns = np.array([(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)])
        for _ in range(runs):
            x, y = self.rng.integers(0, N // 8, 2) * 8
            way = int(self.rng.integers(0, 4)) * 2
            legs, n = [], int(self.rng.integers(1, 5))
            for i in range(int(self.rng.integers(2, 5))):
                legs.append((way, int(self.rng.integers(6, 26 if i % 2 == 0 else 10)) * 8))
                way = (way + int(self.rng.choice((-1, 1)))) % 8
            side = turns[(legs[0][0] + 2) % 8]
            for k in range(n):
                px, py = x + side[0] * 9 * k, y + side[1] * 9 * k
                via[py % N, px % N] = 1
                for w, length in legs:
                    t = np.arange(length)
                    line[(py + turns[w][1] * t) % N, (px + turns[w][0] * t) % N] = 1
                    px, py = px + turns[w][0] * length, py + turns[w][1] * length
                via[py % N, px % N] = 1
        dot = self.blur(via, 2.2) * 2 * math.pi * 2.2 ** 2
        return np.clip(self.blur(line, 0.8) * 2, 0, 1), np.clip(dot * 1.4, 0, 1)

    def cells(self):
        """Blocky fractal noise, equalised so a threshold of 0.3 takes 30% of cells."""
        out = np.zeros((N, N), F)
        for size, weight in ((64, 0.24), (32, 0.26), (16, 0.22), (8, 0.18), (4, 0.10)):
            n = N // size
            out += weight * np.kron(self.rng.random((n, n)), np.ones((size, size))).astype(F)
        rank = np.searchsorted(np.sort(out[::4, ::4].ravel()), out) / (N // 4) ** 2
        return rank.astype(F)

    def wipes(self, n):
        """Arcs left by a dry cloth."""
        out = np.zeros((N, N), F)
        yy, xx = np.mgrid[0:N, 0:N].astype(F)
        for _ in range(n):
            cx, cy = self.rng.uniform(0, N, 2)
            dx, dy = (xx - cx + N / 2) % N - N / 2, (yy - cy + N / 2) % N - N / 2
            r, a = np.hypot(dx, dy), np.arctan2(dy, dx) - self.rng.uniform(-math.pi, math.pi)
            a = np.abs((a + math.pi) % (2 * math.pi) - math.pi)
            mid = self.rng.uniform(110, 260)
            hairs = np.convolve(self.rng.random(N), np.ones(3) / 3, "same")
            streak = np.interp(r, np.arange(N), hairs)
            out = np.maximum(out, streak * np.exp(-((r - mid) / 34) ** 2) * (1 - step(0.25, 1.0, a)))
        return out.astype(F)

    def fingers(self, n):
        """Fingerprints: warped concentric ridges inside an oval."""
        out = np.zeros((N, N), F)
        for _ in range(n):
            oy, ox = self.rng.integers(0, N, 2)
            ang = self.rng.normal(0.4, 0.4)
            yy, xx = np.mgrid[-22:23, -22:23].astype(F)
            u, v = xx * math.cos(ang) + yy * math.sin(ang), yy * math.cos(ang) - xx * math.sin(ang)
            pad = 1 - step(0.75, 1.05, np.hypot(u / 12, v / 17))
            whorl = np.hypot(u * 1.25 + 0.06 * v * v / 4, v * 0.8 + 5)
            ridges = 0.5 + 0.5 * np.sin(whorl * 2.0)
            at = np.ix_((yy[:, 0].astype(int) + oy) % N, (xx[0].astype(int) + ox) % N)
            out[at] = np.maximum(out[at], pad * (0.3 + 0.7 * ridges))
        return out

    def scratches(self, n):
        img = np.zeros((N, N), F)
        for _ in range(n):
            x, y = self.rng.uniform(0, N, 2)
            length = int(self.rng.exponential(60)) + 20
            t = np.arange(length * 2) / 2
            a = self.rng.normal(0.6, 0.6) + self.rng.normal(0, 0.002) * t
            xs, ys = x + np.cumsum(np.cos(a)) / 2, y + np.cumsum(np.sin(a)) / 2
            fade = np.sin(np.pi * t / length) * self.rng.uniform(0.3, 1)
            np.maximum.at(img, (ys.astype(int) % N, xs.astype(int) % N), fade.astype(F))
        return self.blur(img, 0.55) * 1.7

    def window(self, name, oy, ox, h, w):
        m = getattr(self, name)
        return m[np.ix_((np.arange(h) + oy) % N, (np.arange(w) + ox) % N)]


class Look:
    """The maps cropped to one patch of screen, fetched on first use."""

    def __init__(self, maps, shape, oy, ox):
        self.maps, self.shape, self.oy, self.ox = maps, shape, oy, ox

    def __getattr__(self, name):
        val = self.maps.window(name, self.oy, self.ox, *self.shape)
        setattr(self, name, val)
        return val


def leaf_sdf(px, py, w, h, a, b):
    """Signed distance to a leaf at the origin: a rounds TL and BR, b the others."""
    a, b = min(a, w / 2, h / 2), min(b, w / 2, h / 2)
    cx, cy = px - w / 2, py - h / 2
    r = np.where((cx < 0) == (cy < 0), F(a), F(b))
    qx, qy = np.abs(cx) - w / 2 + r, np.abs(cy) - h / 2 + r
    return np.minimum(np.maximum(qx, qy), 0) + np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) - r


def dome(u, v):
    """A cushion profile. Built from u and v because an SDF creases on the diagonals."""
    u, v = np.clip(2 * u - 1, -1, 1), np.clip(2 * v - 1, -1, 1)
    return (1 - u ** 4) * (1 - v ** 4)


def normals(height):
    # the deepest workspaces have textures a single pixel wide
    gy, gx = np.gradient(height) if min(height.shape) > 1 else (np.zeros_like(height),) * 2
    inv = 1 / np.sqrt(gx * gx + gy * gy + 1)
    return -gx * inv, -gy * inv, inv


def lit(nx, ny, nz, amb):
    return amb + (1 - amb) * np.maximum(nx * SUN[0] + ny * SUN[1] + nz * SUN[2], 0) / SUN[2]


def glint(nx, ny, nz, power):
    return np.maximum(nx * HALF[0] + ny * HALF[1] + nz * HALF[2], 0) ** power


def mix(col, other, k):
    k = k[..., None] if isinstance(k, np.ndarray) else k
    return col + (np.asarray(other, F) - col) * k


def rounded(t):
    """Quarter-circle profile for a bevel, t running 0 to 1 inward."""
    return np.sqrt(np.clip(1 - (1 - t) ** 2, 0, 1))


def pixels(xx, yy):
    """Screen pixel grid: 0 in the gaps, 1 at a cell's centre."""
    return np.sqrt(np.abs(np.sin(xx * (math.pi / 5))) * np.abs(np.sin(yy * (math.pi / 5))))


def sweep(u, v, at, width):
    """A hard-edged window reflection slanting across a pane."""
    t = u + v * 0.42
    return step(at, at + 0.012, t) * (1 - step(at + width, at + width + 0.012, t))


def pale(fill):
    """0 for dark paint, 1 for white. Pale paint needs softer shading."""
    return float(step(0.3, 0.85, np.asarray(fill).mean()))


def wet(fill, stroke):
    """Tint of a broad highlight."""
    return np.clip(fill * 1.5 + stroke * 0.22, 0, 1) * (1 - 0.9 * pale(fill))


class Patch:
    """A leaf shape on a canvas, with its lengths and coordinates in texture px."""

    def __init__(self, cv, box, pad=2):
        x, y, w, h, a, b = box
        k = cv.k
        x0, y0 = (x - cv.box[0]) * k, (y - cv.box[1]) * k
        i0, j0 = max(0, int(y0 - pad) - 1), max(0, int(x0 - pad) - 1)
        i1, j1 = min(cv.h, int(y0 + h * k + pad) + 2), min(cv.w, int(x0 + w * k + pad) + 2)
        self.sl = slice(i0, i1), slice(j0, j1)
        self.yy = (np.arange(i0, i1, dtype=F) + 0.5 - y0)[:, None]
        self.xx = (np.arange(j0, j1, dtype=F) + 0.5 - x0)[None, :]
        self.w, self.h, self.a, self.b = w * k, h * k, a * k, b * k
        self.size = min(self.w, self.h)
        self.u, self.v = self.xx / self.w, self.yy / self.h
        self.look = Look(cv.maps, (i1 - i0, j1 - j0), i0 + cv.worn[0], j0 + cv.worn[1])
        # keyed to the shape, so each one ages its own way on every run
        self.rng = np.random.default_rng(int(x * 7 + y * 131 + w * 17 + h * 1009) & 0x7FFFFFFF)

    def sdf(self, dx=0.0, dy=0.0):
        return leaf_sdf(self.xx - dx, self.yy - dy, self.w, self.h, self.a, self.b)

    @functools.cached_property
    def d(self):
        return self.sdf()

    @functools.cached_property
    def cov(self):
        return np.clip(0.5 - self.d, 0, 1)

    def flat(self, fill, gain):
        return np.broadcast_to(fill, (*self.d.shape, 3)) * gain[..., None]


class Canvas:
    """A premultiplied float picture, painted back to front."""

    def __init__(self, maps, box, scale, res, shadow, light, origin, wear):
        self.k = scale * res  # texture px per local unit
        self.w, self.h = max(1, math.ceil(box[2] * self.k)), max(1, math.ceil(box[3] * self.k))
        self.box, self.maps = box, maps
        self.origin = origin  # (y, x) on screen, in texture px
        self.worn = origin[0] + wear[0], origin[1] + wear[1]  # where in the maps that falls
        self.cast = np.array(shadow[:3], F) / 255
        self.dark = shadow[3]
        self.light = np.array(light, F)
        self.px = np.zeros((self.h, self.w, 4), F)

    def over(self, sl, rgb, alpha):
        dst = self.px[sl]
        a = alpha[..., None]
        dst[..., :3] = rgb * a + dst[..., :3] * (1 - a)
        dst[..., 3:] = a + dst[..., 3:] * (1 - a)

    def finish(self, p, rgb, spec):
        rgb = np.maximum(rgb + self.light * spec[..., None], 0)
        # roll highlights off rather than clip: pale paint has no headroom
        self.over(p.sl, np.where(rgb > 0.72, 0.72 + 0.28 * (1 - np.exp(-(rgb - 0.72) / 0.28)), rgb), p.cov)

    def decay(self, sw, sh, res, hue, reach):
        """Erode cells within reach of the edges of an sw by sh screen (design px).
        Uses screen coordinates so stacked textures lose the same cells."""
        cell = 4
        gy = ((np.arange(self.h) + self.origin[0]) // cell * cell + cell / 2) / res
        gx = ((np.arange(self.w) + self.origin[1]) // cell * cell + cell / 2) / res
        ex = np.clip(np.minimum(gx, sw - gx) / reach, 0, 1)[None, :]
        ey = np.clip(np.minimum(gy, sh - gy) / reach, 0, 1)[:, None]
        inner = np.clip(1 - np.hypot(ex - 1, ey - 1), 0, 1)
        lost = 0.9 * (1 - inner) ** 1.4
        if lost.max() < 0.01:
            return
        left = self.maps.window("crumble", *self.worn, self.h, self.w) - lost
        rim = (left > 0) * (left < 0.07) * (lost > 0.03)
        self.px[..., :3] += np.array(hue, F) * (0.22 * self.px[..., 3] * rim)[..., None]
        self.px *= ((left > 0) * (1 - 0.45 * lost)).astype(F)[..., None]

    def bytes(self):
        out = np.clip(self.px, 0, 1)
        out[..., :3] = np.minimum(out[..., :3], out[..., 3:])
        # dithered, because dark 8-bit gradients band
        d = self.maps.window("grain", 0, 0, self.h, self.w)[..., None] * 0.22
        out = np.clip(out * 255 + 0.5 + d * (out[..., 3:] > 0), 0, 255).astype(np.uint8)
        return out[..., [2, 1, 0, 3]].tobytes()

    def shape(self, s):
        """Paint one pit_bg.py shape."""
        *box, fill, stroke, stroke_op, _width, mat, lift = s
        stroke = np.array(hex_rgb(stroke), F)
        if fill is None:
            return self.ghost(box, stroke, stroke_op)
        fill = np.array(hex_rgb(fill), F)
        if lift < 0:
            return self.well(box, fill, stroke, -lift)
        self.drop(box, lift)
        if stroke_op > 0.5:
            self.halo(box, stroke, 7, 0.16 * (1 - pale(fill)))
            self.glass(box, fill, stroke, mat, lift)
        # the shape list doesn't mark notes; accents are the saturated or mid-tone fills
        elif fill.max() - fill.min() > 0.28 or abs(fill.mean() - 0.5) < 0.12:
            self.led(box, fill)
        else:
            self.key(box, fill, stroke)

    def drop(self, box, lift):
        """Cast shadow: a soft one thrown by the height, a tight one at the contact."""
        high = lift * self.k
        p = Patch(self, box, high * 2.2 + 3)
        far = p.sdf(high * 0.45, high * 0.85)
        near = p.sdf(high * 0.12, high * 0.24)
        blur = max(1.0, high * 0.95)
        soft = (1 - step(-blur, blur, far)) * 0.95
        tight = 1 - step(-max(0.7, high * 0.1), max(1.0, high * 0.28), near)
        self.over(p.sl, self.cast, np.clip(np.maximum(soft, tight) * self.dark * 1.5, 0, 0.92))

    def halo(self, box, colour, reach, power):
        """Light spilling from an edge onto whatever is behind it."""
        reach = max(1.5, reach * self.k)
        p = Patch(self, box, reach * 3)
        self.over(p.sl, colour, np.clip(power * np.exp(-np.maximum(p.d, 0) / reach), 0, 1) * (p.d < reach * 3))

    def faded(self, col, u, v, look, fill, amount):
        """Sun bleaching from the top left."""
        burn = np.clip(1.0 - 0.55 * (u + v) + 0.16 * look.cloud, 0, 1) * amount
        grey = col.mean(-1, keepdims=True)
        col = mix(col, np.maximum(grey * 1.12, 0) * SUNBURN, 0.62 * burn)
        return mix(col, self.light, 0.07 * burn * (1 - pale(fill)))

    def sticker(self, p, col, fresh):
        """Unfaded patch and gum where a price sticker came off."""
        w, h = min(p.w * 0.4, 62), min(p.h * 0.28, 34)
        x = p.rng.uniform(0.08, 0.5) * (p.w - w)
        y = p.h - h - p.rng.uniform(0.06, 0.2) * p.h
        d = leaf_sdf(p.xx - x, p.yy - y, w, h, 4, 4)
        under = np.clip(0.5 - d, 0, 1)
        gum = under * step(0.25, 0.75, 0.5 * p.look.grain + 0.4 * p.look.cloud) * step(-9, -1, d + 2 * p.look.grain)
        col = mix(col, fresh, 0.75 * under)
        col = mix(col, self.cast, 0.32 * np.exp(-(d / 1.3) ** 2))
        return mix(col, self.light, 0.20 * gum)

    def dust(self, rgb, look, ledge, paleness):
        """A thin film everywhere, plus whatever collects on the ledge mask."""
        film = 0.030 * np.clip(1 + 0.6 * look.cloud, 0.2, 2) + 0.06 * look.specks + ledge
        return mix(rgb, self.light * (1 - 0.35 * paleness) * DUST, np.clip(film, 0, 0.45))

    def glass(self, box, fill, stroke, mat, lift):
        k, p = self.k, Patch(self, box)
        u, v, d, look = p.u, p.v, p.d, p.look
        paleness = pale(fill)
        torn = p.size > 60
        if torn:
            rag = np.clip(0.8 * np.exp(np.minimum(d, 0) / (p.size * 0.035 + 4)) * step(0.3, 1.6, look.cloud), 0, 0.7)
            left = look.crumble - rag
            p.cov = p.cov * (left > 0)

        bevel = min(max(lift * k * 0.5, 1.4), 10)
        t = np.clip(-d / bevel, 0, 1)
        height = bevel * 0.95 * (1 - (1 - t) ** 2.4) + p.size * 0.03 * dome(u, v)
        if mat:
            groove = np.exp(-((d + mat * k) / max(0.8, 0.45 * k)) ** 2)
            height = height - groove
        n = normals(height)

        fresh = mix(p.flat(fill, 1.28 - 0.42 * v), stroke, 0.10)
        col = self.faded(fresh, u, v, look, fill, 0.8)
        if p.size > 90 and p.rng.random() < 0.4:
            col = self.sticker(p, col, fresh)
        fine = step(40, 120, p.size)  # small panes are too small for surface detail
        inside = step(0, bevel * 2, -d - (mat or 2) * k)
        col = mix(col, stroke, fine * inside * (0.14 * look.traces + 0.34 * look.vias))

        fall = 1.05 - 0.05 * paleness - (0.24 - 0.12 * paleness) * (u + v) / 2
        rgb = col * (lit(*n, 0.5 + 0.2 * paleness) * fall)[..., None]
        rgb = rgb + wet(fill, stroke) * (0.30 * glint(*n, 12) * fall)[..., None]
        gloss = (0.055 * sweep(u, v, 0.14, 0.26) + 0.03 * sweep(u, v, 0.45, 0.05)) * (1 - 0.75 * v) * (1 + paleness)
        marks = 0.06 * look.smear * (1.2 - u * 0.6) + 0.075 * look.prints + 0.09 * look.scuff
        gloss = gloss * (1 - 0.5 * look.smear) + fine * marks * (1 - 0.6 * paleness)

        # the inlay is lit: a hot core, blooming into the glass, dimmer where its backlight is failing
        tired = np.clip(0.62 + 0.45 * look.cloud, 0.10, 1) * (0.45 if p.rng.random() < 0.3 else 1)
        core = np.exp(-((d + max(1.4, k)) / max(0.8, 0.6 * k)) ** 2)
        rgb = rgb + stroke * (0.14 * tired * (1 - paleness) * np.exp(np.minimum(d, 0) / max(2.0, 5 * k)))[..., None]
        rgb = mix(rgb, np.clip(stroke * (1.2 - 0.2 * paleness), 0, 1), 0.9 * core * (0.35 + 0.65 * tired))
        if mat:
            rgb = mix(rgb, mix(stroke, self.cast, 0.45), 0.5 * groove)
        rgb = self.dust(rgb, look, 0.20 * (t < 1) * np.clip(-n[1] * 1.6, 0, 1), paleness)
        if torn:
            rgb = mix(rgb, stroke, 0.5 * (left > 0) * (left < 0.06) * (rag > 0.05))
        self.finish(p, rgb, 0.55 * glint(*n, 60) * (t < 1) + gloss)

    def key(self, box, fill, stroke):
        p = Patch(self, box)
        u, v, d, look = p.u, p.v, p.d, p.look
        paleness = pale(fill)
        bevel = min(max(p.size * 0.12, 1.4), 12)
        t = np.clip(-d / bevel, 0, 1)
        n = normals(bevel * 0.8 * rounded(t) - p.size * 0.035 * dome(u, v))  # face slightly dished

        col = self.faded(p.flat(fill, 1.25 - 0.3 * v), u * 0.6, v * 0.6, look, fill, p.rng.uniform(0.35, 1.0))
        col = mix(col, self.cast, 0.45 * np.exp(d / max(1.0, bevel * 0.3)))
        rgb = col * (lit(*n, 0.5 + 0.2 * paleness) * (1 - 0.06 * paleness))[..., None]
        rgb = rgb + wet(fill, stroke) * (0.30 * glint(*n, 14))[..., None]
        rgb = self.dust(rgb, look, 0.18 * (t < 1) * np.clip(-n[1] * 1.6, 0, 1), paleness)
        thumbed = np.exp(-(((u - 0.5) / 0.3) ** 2 + ((v - 0.45) / 0.3) ** 2))
        gloss = 0.05 * thumbed * (p.size > 24) + 0.03 * sweep(u, v, 0.2, 0.3) * (1 - v) * (p.size > 50)
        self.finish(p, rgb, 0.6 * glint(*n, 70) * (t < 1) + gloss)

    def led(self, box, fill):
        p = Patch(self, box)
        u, v, d = p.u, p.v, p.d
        life = float(p.rng.choice((0.12, 0.45, 0.7, 0.9, 1.0)))
        self.halo(box, fill, 5, 0.40 * life ** 2)
        t = np.clip(-d / max(1.4, p.size * 0.16), 0, 1)
        n = normals(max(1.4, p.size * 0.16) * 0.6 * rounded(t))

        hot = np.exp(-(((u - 0.5) / 0.5) ** 2 + ((v - 0.5) / 0.5) ** 2))
        col = p.flat(fill, 0.72 + 0.5 * hot)
        col = mix(col, self.light, 0.22 * life * hot ** 2)
        if p.size > 26:
            dead = int(p.rng.integers(1, max(2, int(p.w / 5))))  # one column of pixels
            col = mix(col, self.cast, 0.75 * ((p.xx // 5).astype(int) == dead))
        col = mix(col, mix(fill.mean() * SUNBURN * 0.45, self.cast, 0.35), 0.8 * (1 - life))
        col = mix(col, col * 0.62, (1 - pixels(p.xx, p.yy)) * float(step(16, 30, p.size)))
        col = mix(col, self.cast, 0.4 * np.exp(d / max(1.0, p.size * 0.04)))
        gloss = 0.22 * sweep(u, v, 0.1, 0.34) * (1 - v) + 0.5 * glint(*n, 60) * (t < 1)
        self.finish(p, self.dust(col, p.look, 0.0, 0.0), gloss)

    def screen(self, p, fill, deep, grid):
        """A powered-off display: its colour, the backlight bleed mask, its gloss."""
        u, v, paleness = p.u, p.v, pale(fill)
        col = p.flat(fill, 1.0 + 0.16 * v)
        col = mix(col, self.cast, 0.16 * grid * (1 - 0.6 * paleness) * (1 - pixels(p.xx, p.yy)))
        bleed = np.exp(np.minimum(p.d, 0) / max(2.0, deep * 0.9)) * step(0.45, 1.0, v)
        gloss = (0.035 * sweep(u, v, 0.5, 0.22) + 0.02 * sweep(u, v, 0.78, 0.04)) * v * (1 + paleness)
        return col, bleed, gloss

    def sunk(self, p, deep):
        """Shadow a hole's walls throw on its floor."""
        thrown = step(-deep * 1.1, deep * 0.45, p.sdf(deep * 0.5, deep * 0.9)) * 0.95
        return np.clip(thrown + 0.4 * np.exp(p.d / max(1.0, deep * 0.35)), 0, 1) * min(0.95, self.dark * 1.4)

    def lip(self, p):
        """The lit far edge of a hole."""
        side = np.clip((p.u + p.v) - 0.9, 0, 1)
        line = np.exp(-((p.d + 0.9) / 0.8) ** 2) * p.cov
        self.over(p.sl, self.light, np.clip(0.5 * line * side, 0, 0.8))

    def well(self, box, fill, stroke, depth):
        p = Patch(self, box)
        deep = depth * self.k * 1.5
        rgb, bleed, gloss = self.screen(p, fill, deep, float(step(14, 40, p.size)))
        hid = self.sunk(p, deep)
        rgb = mix(rgb, self.cast, hid)
        rgb = mix(rgb, stroke, 0.08 * bleed)
        drift = np.exp(np.minimum(p.d, 0) / max(2.0, deep * 0.6)) * step(0.6, 1.0, p.v)
        drift = drift * np.clip(1 + 0.4 * p.look.cloud + 0.2 * p.look.grain, 0, 2)
        rgb = self.dust(rgb, p.look, 0.15 * drift, pale(fill))
        self.finish(p, rgb, gloss * (1 - hid))
        self.lip(p)

    def ghost(self, box, ink, opacity):
        """Burn-in: scanlines and a doubled outline."""
        p = Patch(self, box)
        thick = max(0.8, 0.8 * self.k)
        scan = 0.5 + 0.5 * np.sin(p.yy * (2 * math.pi / 5))
        self.over(p.sl, ink, np.clip(p.cov * (0.045 + 0.03 * scan), 0, 0.1))
        edge = np.exp(-(p.d / thick) ** 2)
        double = np.exp(-(p.sdf(1.8 * self.k) / thick) ** 2)
        self.over(p.sl, ink, np.clip((0.9 * edge + 0.35 * double) * opacity * (0.75 + 0.25 * scan), 0, 0.55))

    def wall(self, w, h, bg, hue, depth, dim):
        """A workspace's back wall; nested ones are sunk into the one above and darker."""
        k, p = self.k, Patch(self, (0, 0, w, h, 48, 12))
        u, v, look = p.u, p.v, p.look
        hue = np.array(hex_rgb(hue), F)
        fill = mix(np.array(hex_rgb(bg), F), self.cast, 1 - dim ** depth)
        paleness = pale(fill)
        deep = 70 * k
        rgb, bleed, _ = self.screen(p, fill, deep * 0.6, 0.55)
        rgb = self.faded(rgb, u, v, look, fill, 0.5)
        rgb = mix(rgb, hue, 0.08 * look.traces + 0.18 * look.vias)
        hid = self.sunk(p, deep) if depth else np.zeros(p.d.shape, F)
        fall = 1.1 - (0.4 - 0.25 * paleness) * (u + v) / 2
        rgb = mix(mix(rgb * fall[..., None], self.cast, hid), hue, 0.10 * bleed)
        rgb = self.dust(rgb, look, 0.10 * np.exp(np.minimum(p.d, 0) / (22 * k)) * step(0.7, 1.0, v), paleness)
        self.finish(p, rgb, 0.03 * look.smear * (1 - hid))
        core = np.exp(-((p.d + 1.4) / 1.0) ** 2)
        glow = np.exp(np.minimum(p.d, 0) / max(2.0, 7 * k))
        self.over(p.sl, hue, np.clip(0.7 * core + 0.12 * glow, 0, 0.8) * p.cov)
        if depth:
            self.lip(p)
