"""Battery and weather lines for the login and lock screens. No GTK.

The lock screens run it as `lock-info battery|weather` (pkgs/lock-info)."""
from __future__ import annotations

import json
import sys
import time
from pathlib import Path

POWER = Path("/sys/class/power_supply")
FORECAST = Path.home() / ".cache/weather_forecast_cache.json"  # home/waybar/scripts/weather.py
_MAX_AGE_S = 24 * 3600
_SLOT_S = 3 * 3600  # the forecast comes in three-hour steps
_LEVELS = "\U000f008e\U000f007a\U000f007b\U000f007c\U000f007d\U000f007e\U000f007f\U000f0080\U000f0081\U000f0082\U000f0079"
_CHARGING = "\U000f0084"


def battery_text(power: Path = POWER) -> str:
    """Empty on a machine without a battery; a pad's or mouse's own doesn't count."""
    for bat in sorted(power.glob("BAT*")):
        try:
            pct = min(100, int((bat / "capacity").read_text()))
            state = (bat / "status").read_text().strip()
        except (OSError, ValueError):
            continue
        return f"{_CHARGING if state == 'Charging' else _LEVELS[pct // 10]} {pct}%"
    return ""


def weather_text(path: Path = FORECAST, now: float | None = None) -> str:
    """The saved forecast's step nearest to now; empty once the forecast is a day old."""
    now = time.time() if now is None else now
    try:
        d = json.loads(path.read_text())
        if now - d["ts"] > _MAX_AGE_S:
            return ""
        step = min(d["payload"]["list"], key=lambda s: abs(s["dt"] - now))
        if abs(step["dt"] - now) > _SLOT_S:
            return ""
        return f"{round(step['main']['temp'])}° {step['weather'][0]['description']}"
    except (OSError, ValueError, KeyError, IndexError, TypeError):
        return ""


if __name__ == "__main__":
    print({"battery": battery_text, "weather": weather_text}[sys.argv[1]]())
