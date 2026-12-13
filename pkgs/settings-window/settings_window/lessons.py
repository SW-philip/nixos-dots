"""The welcome tour's lessons as data: what to press, and the niri event that shows it was done."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass

from .niri_events import State


@dataclass(frozen=True)
class Lesson:
    title: str
    help: str
    combo: str
    done: Callable[[dict, State, State], bool] | None = None
    action: tuple[str, ...] = ()  # no niri event to wait for: the card runs this on Show me
    needs: int = 0  # windows that must be open for the lesson to be doable
    adds: int = 0   # net windows it leaves open


def _new_window(e: dict, before: State, _after: State) -> bool:
    w = e.get("WindowOpenedOrChanged")
    return before.seeded and w is not None and w["window"]["id"] not in before.windows


def _focus_moved(e: dict, before: State, _after: State) -> bool:
    f = e.get("WindowFocusChanged")
    return before.seeded and f is not None and f["id"] is not None and f["id"] != before.focused


def _floated(e: dict, before: State, _after: State) -> bool:
    w = e.get("WindowOpenedOrChanged")
    return (before.seeded and w is not None
            and before.windows.get(w["window"]["id"]) is False and w["window"]["is_floating"])


def _workspace_changed(e: dict, before: State, _after: State) -> bool:
    a = e.get("WorkspaceActivated")
    return before.seeded and a is not None and a["focused"] and a["id"] != before.workspace


def _overview_opened(e: dict, before: State, _after: State) -> bool:
    o = e.get("OverviewOpenedOrClosed")
    return before.seeded and o is not None and o["is_open"] and not before.overview


def _closed(e: dict, before: State, _after: State) -> bool:
    return before.seeded and "WindowClosed" in e


LESSONS = [
    Lesson("Open an app", "Press the keys, type part of an app's name, and press Enter. Any app will do.",
           "Mod + Space", _new_window, adds=1),
    Lesson("Open Files directly", "Some apps have their own shortcut. This one opens the file browser.",
           "Mod + E", _new_window, adds=1),
    Lesson("Move between windows", "Windows sit side by side in one long row. Step along it to the other one.",
           "Mod + ← →", _focus_moved, needs=2),
    Lesson("Float a window", "Lifts the window out of the row. Drag it with Mod held and the mouse.",
           "Mod + Shift + F", _floated, needs=1),
    Lesson("Change workspace", "Workspaces are separate rows of windows. Any number from 1 to 5 works.",
           "Mod + 2", _workspace_changed),
    Lesson("See everything", "Zooms out to show every workspace. Click a window to go back to it.",
           "Mod + O", _overview_opened),
    Lesson("Close a window", "Closes the window you're in. Most windows have no close button.",
           "Mod + Q", _closed, needs=1, adds=-1),
    Lesson("Show every shortcut", "A cheat sheet over the screen. Press Escape to close it.",
           "Mod + /", action=("niri", "msg", "action", "show-hotkey-overlay")),
]
