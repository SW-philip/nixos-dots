import json

import pytest

from settings_window import backend as b


def test_parse_volume():
    assert b.parse_volume("Volume: 0.45") == (45, False)
    assert b.parse_volume("Volume: 0.45 [MUTED]") == (45, True)
    assert b.parse_volume("") == (0, False)


def test_parse_nodes():
    def node(i, cls, name, desc):
        return {"id": i, "type": "PipeWire:Interface:Node",
                "info": {"props": {"media.class": cls, "node.name": name, "node.description": desc}}}
    dump = json.dumps([
        node(5, "Audio/Sink", "a", "Speakers"), node(6, "Audio/Sink", "b", "HDMI"),
        node(7, "Audio/Source", "m", "Mic"),
        {"id": 1, "type": "PipeWire:Interface:Metadata", "props": {"metadata.name": "default"},
         "metadata": [{"key": "default.audio.sink", "value": {"name": "b"}}]},
    ])
    assert b.parse_nodes(dump, "sink") == ([("5", "Speakers"), ("6", "HDMI")], "6")
    assert b.parse_nodes(dump, "source") == ([("7", "Mic")], None)


def test_run_reports_failure():
    with pytest.raises(b.CommandError, match="nope"):
        b.run("sh", "-c", "echo nope >&2; exit 1")
    with pytest.raises(b.CommandError, match="isn't installed"):
        b.run("definitely-not-a-command")


def test_touchpad_connected(tmp_path):
    assert not b.touchpad_connected(tmp_path)
    (tmp_path / "c13:67").write_text("E:ID_INPUT=1\nE:ID_INPUT_MOUSE=1\n")
    assert not b.touchpad_connected(tmp_path)
    (tmp_path / "c13:84").write_text("E:ID_INPUT=1\nE:ID_INPUT_TOUCHPAD=1\n")
    assert b.touchpad_connected(tmp_path)


def test_clock_face_round_trip(tmp_path, monkeypatch):
    monkeypatch.setattr(b, "CLOCK_FACE", tmp_path / "quantum_clock" / "face")
    assert b.clock_face() == "glance"
    b.set_clock_face("glance")
    assert b.clock_face() == "glance" and b.CLOCK_FACE.read_text() == "glance\n"


def test_clock_24h_round_trip(tmp_path, monkeypatch):
    monkeypatch.setattr(b, "CLOCK_24H", tmp_path / "quantum_clock" / "24h")
    monkeypatch.setattr(b, "run", lambda *a, **k: "")
    assert not b.clock_24h()
    b.set_clock_24h(True)
    assert b.clock_24h() and b.CLOCK_24H.read_text() == "1\n"
    b.set_clock_24h(False)
    assert not b.clock_24h()


def test_eq(tmp_path, monkeypatch):
    calls, bypass = [], {"v": "2"}

    def fake_run(*argv, **_):
        calls.append(argv[2:])
        if argv[3:] == ("--bypass", "3"):
            return bypass["v"]
        return "Bass" if argv[3:] == ("--last-loaded-preset", "output") else ""
    monkeypatch.setattr(b, "EQ_PRESETS", tmp_path)
    monkeypatch.setattr(b, "run", fake_run)
    monkeypatch.setattr(b, "eq_running", lambda: True)
    (tmp_path / "Bass.json").write_text("{}")
    assert b.eq_presets() == [("off", "Off"), ("Bass", "Bass")]
    assert b.eq_preset() == "Bass"
    bypass["v"] = "1"
    assert b.eq_preset() == "off"
    calls.clear()
    b.set_eq_preset("Bass")
    assert calls == [("easyeffects", "--load-preset", "Bass"), ("easyeffects", "--bypass", "2")]
    monkeypatch.setattr(b, "eq_running", lambda: False)
    with pytest.raises(b.CommandError, match="isn't running"):
        b.eq_preset()


def test_vpn_available(tmp_path, monkeypatch):
    fake = tmp_path / "systemctl"
    monkeypatch.setenv("PATH", str(tmp_path), prepend=":")
    fake.write_text("#!/bin/sh\nexit 1\n")
    fake.chmod(0o755)
    assert not b.vpn_available()
    fake.write_text("#!/bin/sh\necho wg-quick-protonvpn-ny.service linked ignored\n")
    assert b.vpn_available()
