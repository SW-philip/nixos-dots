"""Pure action -> argv mapping. No subprocess execution, no GTK."""
from __future__ import annotations

ACTIONS: dict[str, list[str]] = {
    "lock":     ["lock-screen"],
    "logout":   ["systemctl", "--user", "stop", "graphical-session.target"],
    "reboot":   ["systemctl", "reboot"],
    "shutdown": ["systemctl", "poweroff"],
}


def command_for(action: str) -> list[str]:
    try:
        return ACTIONS[action]
    except KeyError:
        raise ValueError(f"unknown action: {action!r}") from None
