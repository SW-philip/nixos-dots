"""What comes out every ten minutes: (name, line, palette colour, weight)."""

import random

SKY = [
    ("Vega", "Once the pole star. It will be again.", "METEOR", 1),
    ("Polaris", "Everything else turns around it.", "LIGHT", 1),
    ("Sirius", "The brightest one in the night sky.", "METEOR", 1),
    ("Betelgeuse", "It will explode. Soon, for a star.", "AURORA", 1),
    ("Rigel", "The name means foot. Orion stands on it.", "METEOR", 1),
    ("Algol", "The demon's head. It winks about every three days.", "LIGHT", 1),
    ("Antares", "Rival of Mars.", "AURORA", 1),
    ("Arcturus", "Guardian of the bear.", "STAR", 1),
    ("Aldebaran", "The follower. It trails the Pleiades all night.", "AURORA", 1),
    ("Altair", "Spins so fast it bulges.", "LIGHT", 1),
    ("Deneb", "Very far away, and still this bright.", "LIGHT", 1),
    ("Capella", "The little goat. Really four stars.", "STAR", 1),
    ("Mizar", "Look closer. There's another one beside it.", "LIGHT", 1),
    ("Spica", "An ear of wheat, held up.", "METEOR", 1),
    ("Fomalhaut", "Alone in its part of the autumn sky.", "LIGHT", 1),
    ("Regulus", "The little king.", "METEOR", 1),
    ("Canopus", "Spacecraft steer by it.", "LIGHT", 1),
    ("Bellatrix", "The warrior at Orion's shoulder.", "METEOR", 1),
    ("Procyon", "Rises just before the dog.", "STAR", 1),
    ("Mira", "It fades out, and it comes back.", "AURORA", 1),
    ("Albireo", "Two of them: one gold, one blue.", "STAR", 1),
    ("Proxima", "The nearest one. You can't see it.", "AURORA", 1),
    ("A shooting star", "Make it a good one.", "SUN", 0.5),
    ("A comet", "See you in a few thousand years.", "SUN", 0.5),
]


class Stars:
    def __init__(self, rng=random):
        self.rng = rng
        self.out = []  # (name, colour, height 0..1)

    def rise(self):
        """(name, line) of the next star; no repeats until all have been out."""
        seen = {name for name, *_ in self.out}
        pool = [s for s in SKY if s[0] not in seen] or SKY
        name, line, colour, _ = self.rng.choices(pool, weights=[s[3] for s in pool])[0]
        self.out.append((name, colour, self.rng.random()))
        return name, line
