import json

import pytest
from greeter.info import battery_text, weather_text


def bat(root, name, capacity, status):
    d = root / name
    d.mkdir()
    (d / "capacity").write_text(f"{capacity}\n")
    (d / "status").write_text(f"{status}\n")


def test_no_battery_is_blank(tmp_path):
    bat(tmp_path, "ps-controller-battery-aa", 50, "Discharging")
    assert battery_text(tmp_path) == ""


@pytest.mark.parametrize("pct", [0, 9, 74, 100])
def test_battery_level(tmp_path, pct):
    bat(tmp_path, "BAT1", pct, "Discharging")
    assert battery_text(tmp_path).endswith(f" {pct}%")


def test_charging_changes_the_icon(tmp_path):
    bat(tmp_path, "BAT1", 74, "Charging")
    charging = battery_text(tmp_path)
    (tmp_path / "BAT1/status").write_text("Discharging\n")
    assert charging != battery_text(tmp_path)


def forecast(tmp_path):
    f = tmp_path / "f.json"
    f.write_text(json.dumps({"ts": 1000, "payload": {"list": [
        {"dt": 1000 + i * 10800, "main": {"temp": 40.6 + i}, "weather": [{"description": f"sky {i}"}]}
        for i in range(12)]}}))
    return f


def test_weather_follows_the_clock(tmp_path):
    f = forecast(tmp_path)
    assert weather_text(f, now=1100) == "41° sky 0"
    assert weather_text(f, now=1000 + 2 * 10800) == "43° sky 2"


def test_old_or_missing_weather_is_blank(tmp_path):
    assert weather_text(forecast(tmp_path), now=1000 + 25 * 3600) == ""
    assert weather_text(tmp_path / "none", now=0) == ""
    (tmp_path / "bad").write_text("{")
    assert weather_text(tmp_path / "bad", now=0) == ""
