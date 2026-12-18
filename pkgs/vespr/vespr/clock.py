"""Writing time, counted in stars: one rises every ten minutes, with a chime halfway."""

STAR_SECONDS = 600
IDLE_SECONDS = 300  # away this long and the sky waits for you


class StarClock:
    def __init__(self, star=STAR_SECONDS, idle=IDLE_SECONDS):
        self.star, self.idle = star, idle
        self.elapsed = 0.0
        self.last_key = None
        self.last_tick = None

    @property
    def progress(self):
        return self.elapsed % self.star / self.star

    def key(self, now):
        if self.last_key is None:
            self.last_tick = now
        self.last_key = now

    def skip(self, now):
        """Let time go by without counting it."""
        self.last_tick = now

    def tick(self, now):
        """Advance to now; returns the events crossed, of "half" and "star"."""
        if self.last_key is None:
            return []
        step, self.last_tick = now - self.last_tick, now
        if now - self.last_key > self.idle:
            return []
        half = self.star / 2
        before = int(self.elapsed // half)
        self.elapsed += step
        after = int(self.elapsed // half)
        return ["star" if n % 2 == 0 else "half" for n in range(before + 1, after + 1)]
