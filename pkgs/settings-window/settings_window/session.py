"""What changed since the window opened, so the footer can undo it or redraw for it. No GTK.

Changes still take effect the moment they are made. A row with `redraw` set
(the bar's sarcastic comments) is saved at once but only shows after that part
of the desktop redraws, so it stays pending until `drawn()`.
"""
from __future__ import annotations

from dataclasses import dataclass


@dataclass
class Change:
    row: object
    before: object  # the value when the window opened
    now: object
    shown: object  # what the redrawn part shows; == before until the first redraw


class Session:
    def __init__(self):
        self.changes: dict[int, Change] = {}

    def note(self, row, before, now) -> None:
        c = self.changes.get(id(row))
        if c is None:
            c = self.changes[id(row)] = Change(row, before, now, before)
        c.now = now
        if c.now == c.before and c.shown == c.before:
            del self.changes[id(row)]

    def changed(self) -> list[Change]:
        return [c for c in self.changes.values() if c.now != c.before]

    def pending(self) -> list[Change]:
        return [c for c in self.changes.values() if c.row.redraw and c.now != c.shown]

    def drawn(self) -> None:
        for c in list(self.changes.values()):
            c.shown = c.now
            if c.now == c.before:
                del self.changes[id(c.row)]
