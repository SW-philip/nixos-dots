import json
import time

import pytest

from settings_window import backend as b
from settings_window import health as h


def test_ago():
    assert h.ago(5) == "Just now"
    assert h.ago(60) == "1 minute ago"
    assert h.ago(7300) == "2 hours ago"
    assert h.ago(86400 * 3) == "3 days ago"


def report(tmp_path, monkeypatch, age=3600, **phases):
    f = tmp_path / "report.json"
    f.write_text(json.dumps({"generated_at": time.time() - age, "phases": phases}))
    monkeypatch.setattr(h, "REPORT", f)


def test_overnight(tmp_path, monkeypatch):
    report(tmp_path, monkeypatch, a={"status": "ok"})
    assert h.overnight() == "1 hour ago, all good"
    report(tmp_path, monkeypatch, age=86400 * 2, a={"status": "ok"}, w={"status": "warn"})
    assert h.overnight() == "2 days ago, 1 thing to look at (late)"


def test_backups(tmp_path, monkeypatch):
    report(tmp_path, monkeypatch, backups={"status": "ok", "details": ["ok: a", "ok: b"]})
    assert h.backups() == "All 2 checks passed"
    report(tmp_path, monkeypatch, backups={"status": "fail", "details": ["ok: a", "stale: b"]})
    assert h.backups() == "1 of 2 need attention"
    report(tmp_path, monkeypatch, age=86400 * 5, backups={"status": "ok", "details": ["ok: a"]})
    assert "old result" in h.backups()
    report(tmp_path, monkeypatch)
    assert h.backups() == "Not checked"


def test_damaged_report_is_an_error_not_good_news(tmp_path, monkeypatch):
    f = tmp_path / "r.json"
    f.write_text("{}")
    monkeypatch.setattr(h, "REPORT", f)
    for read in (h.overnight, h.backups):
        with pytest.raises(b.CommandError):
            read()


def test_battery_ignores_controllers(tmp_path, monkeypatch):
    monkeypatch.setattr(h, "BATTERIES", tmp_path)
    (tmp_path / "ps-controller-battery-1").mkdir()
    assert h.battery_dir() is None
    bat = tmp_path / "BAT1"
    bat.mkdir()
    (bat / "energy_full").write_text("40\n")
    (bat / "energy_full_design").write_text("50\n")
    assert h.battery_health() == "80% of its original capacity"


def test_restart_needed(tmp_path):
    assert not h.restart_needed(tmp_path)
    for name in ("booted-system", "current-system"):
        (tmp_path / name).mkdir()
        (tmp_path / name / "kernel").write_text("")
    assert h.restart_needed(tmp_path)
