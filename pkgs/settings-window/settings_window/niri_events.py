"""niri's event stream, folded into the few facts the welcome tour's lessons check."""
from __future__ import annotations

import json
import subprocess
import threading
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field, replace


@dataclass(frozen=True)
class State:
    windows: dict[int, bool] = field(default_factory=dict)  # id -> is_floating
    focused: int | None = None
    workspace: int | None = None
    overview: bool = False
    # niri opens the stream with a burst of current state; nothing before its
    # WindowsChanged may count as something the user just did.
    seeded: bool = False


class Tracker:
    def __init__(self) -> None:
        self.state = State()

    def apply(self, event: dict) -> tuple[State, State]:
        before = s = self.state
        (name, body), = event.items()
        if name == "WindowsChanged":
            ws = body["windows"]
            s = replace(s, windows={w["id"]: w["is_floating"] for w in ws},
                        focused=next((w["id"] for w in ws if w["is_focused"]), None), seeded=True)
        elif name == "WindowOpenedOrChanged":
            w = body["window"]
            s = replace(s, windows={**s.windows, w["id"]: w["is_floating"]},
                        focused=w["id"] if w["is_focused"] else s.focused)
        elif name == "WindowClosed":
            gone = body["id"]
            s = replace(s, windows={k: v for k, v in s.windows.items() if k != gone},
                        focused=None if s.focused == gone else s.focused)
        elif name == "WindowFocusChanged":
            s = replace(s, focused=body["id"])
        elif name == "WorkspacesChanged":
            s = replace(s, workspace=next((w["id"] for w in body["workspaces"] if w["is_focused"]), None))
        elif name == "WorkspaceActivated":
            if body["focused"]:
                s = replace(s, workspace=body["id"])
        elif name == "OverviewOpenedOrClosed":
            s = replace(s, overview=body["is_open"])
        self.state = s
        return before, s


class Stream:
    def __init__(self, on_event: Callable[[dict, State, State], None], on_end: Callable[[], None],
                 post: Callable[[Callable[[], None]], None],
                 argv: Sequence[str] = ("niri", "msg", "--json", "event-stream")) -> None:
        self.on_event, self.on_end, self.post, self.argv = on_event, on_end, post, list(argv)
        self.tracker = Tracker()
        self.proc: subprocess.Popen | None = None

    def start(self) -> None:
        threading.Thread(target=self._run, daemon=True).start()

    def stop(self) -> None:
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()

    def _run(self) -> None:
        try:
            # The with-block reaps the child; without it the exited stream leaks a zombie.
            with subprocess.Popen(self.argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  stdin=subprocess.DEVNULL, text=True) as proc:
                self.proc = proc
                for line in proc.stdout:
                    try:
                        event = json.loads(line)
                    except ValueError:
                        continue
                    if not isinstance(event, dict) or len(event) != 1:
                        continue
                    try:
                        before, after = self.tracker.apply(event)
                    except (KeyError, TypeError):
                        # A future niri changed this event's shape; apply() raises before
                        # touching state, so skipping it leaves the tracker as it was.
                        continue
                    self.post(lambda e=event, b=before, a=after: self.on_event(e, b, a))
        except OSError:
            pass
        finally:
            self.post(self.on_end)
