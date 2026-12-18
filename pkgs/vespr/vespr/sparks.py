"""Somewhere to start: a line of his own from an older draft, or a small rule to push against."""

import random
from pathlib import Path

from .draft import drafts

RULES = [
    "Eight lines. No adjectives.",
    "Begin with what the weather was doing.",
    "Write it as instructions.",
    "One sentence, as long as you can keep it going.",
    "Someone is at the door. Don't say who.",
    "Describe a room you can't go back to.",
    "Every line has a number in it.",
    "Write to the person who should have had this letter.",
    "Start in the middle of the argument.",
    "Only things you can hear.",
    "The last line first.",
    "Nobody in it may say how they feel.",
    "A list of what was in the pockets.",
    "Ten lines that each begin with the same word.",
    "Explain something ordinary to someone from 1800.",
    "Write the worst version on purpose.",
    "What was on the kitchen table?",
    "Short words only. One syllable each.",
    "Tell it from the object's side.",
    "Two people, one umbrella.",
    "Something you were wrong about.",
    "The hour before, not the thing itself.",
    "A place, by its smells.",
    "Ask a question in every line. Answer none.",
]


def old_lines(folder, skip):
    out = []
    for path in drafts(folder):
        if path == skip:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        out += [(line.strip(), path.stem) for line in text.splitlines()
                if 4 <= len(line.split()) <= 25]
    return out


class Sparks:
    def __init__(self, folder, skip, rng=random):
        self.folder, self.skip, self.rng = Path(folder), skip, rng
        self.given = set()

    def strike(self):
        mine = [f"\u201c{line}\u201d\nfrom {stem}" for line, stem in old_lines(self.folder, self.skip)]
        pools = [[s for s in pool if s not in self.given] for pool in (mine, RULES)]
        pools = [p for p in pools if p]
        if not pools:
            self.given.clear()
            pools = [RULES]
        spark = self.rng.choice(self.rng.choice(pools))
        self.given.add(spark)
        return spark
