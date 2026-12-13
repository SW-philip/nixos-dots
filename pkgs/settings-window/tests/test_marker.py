from settings_window import marker


def test_path_follows_xdg_state_home(monkeypatch, tmp_path):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path))
    assert marker.path() == tmp_path / "hrzn" / "welcomed"


def test_path_defaults_to_local_state(monkeypatch, tmp_path):
    monkeypatch.delenv("XDG_STATE_HOME", raising=False)
    monkeypatch.setenv("HOME", str(tmp_path))
    assert marker.path() == tmp_path / ".local" / "state" / "hrzn" / "welcomed"


def test_mark_then_seen(monkeypatch, tmp_path):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path))
    assert not marker.seen()
    marker.mark()
    assert marker.seen()
    marker.mark()  # again is fine
    assert marker.seen()
