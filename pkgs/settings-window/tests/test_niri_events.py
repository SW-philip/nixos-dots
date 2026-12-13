import json
import threading
from pathlib import Path

from settings_window.niri_events import State, Stream, Tracker

FIXTURE = Path(__file__).parent / "fixtures" / "niri-events.jsonl"


def events():
    return [json.loads(line) for line in FIXTURE.read_text().splitlines() if line.strip()]


def fold(evs):
    t = Tracker()
    for e in evs:
        t.apply(e)
    return t.state


def test_starts_empty_and_unseeded():
    assert Tracker().state == State()
    assert not State().seeded


def test_opening_burst_seeds_state():
    s = fold(events()[:5])
    assert s.seeded
    assert s.windows == {13: False}
    assert s.focused == 13
    assert s.workspace == 1
    assert s.overview is False


def test_workspaces_changed_alone_does_not_seed():
    s = fold(events()[:1])
    assert not s.seeded
    assert s.workspace == 1


def test_apply_returns_before_and_after():
    t = Tracker()
    for e in events()[:5]:
        t.apply(e)
    before, after = t.apply(events()[5])
    assert 20 not in before.windows
    assert after.windows[20] is False
    assert after.focused == 20


def test_float_flag_follows_window_changes():
    s = fold(events()[:11])
    assert s.windows[20] is True
    assert s.windows[21] is False


def test_workspace_and_overview():
    evs = events()
    s = fold(evs[:13])
    assert s.workspace == 2
    assert s.overview is True
    s = fold(evs[:15])
    assert s.workspace == 1
    assert s.overview is False


def test_closed_window_leaves_and_unfocuses():
    t = Tracker()
    for e in events()[:9]:
        t.apply(e)
    assert t.state.focused == 21
    _, after = t.apply({"WindowClosed": {"id": 21}})
    assert 21 not in after.windows
    assert after.focused is None


def test_unfocused_workspace_activation_is_ignored():
    t = Tracker()
    for e in events()[:5]:
        t.apply(e)
    _, after = t.apply({"WorkspaceActivated": {"id": 2, "focused": False}})
    assert after.workspace == 1


def test_unknown_events_change_nothing():
    t = Tracker()
    for e in events()[:5]:
        t.apply(e)
    before, after = t.apply({"WindowLayoutsChanged": {"changes": []}})
    assert before == after


def run_stream(argv):
    seen, ended = [], threading.Event()
    s = Stream(on_event=lambda e, b, a: seen.append((e, b, a)), on_end=ended.set,
               post=lambda f: f(), argv=argv)
    s.start()
    assert ended.wait(5)
    return seen


def test_stream_delivers_every_line_then_ends():
    seen = run_stream(["cat", str(FIXTURE)])
    assert [e for e, _, _ in seen] == events()
    assert seen[-1][2].windows == {13: False, 20: True}


def test_stream_skips_lines_that_are_not_json(tmp_path):
    f = tmp_path / "bad.jsonl"
    f.write_text('not json\n{"WindowClosed": {"id": 1}}\n')
    assert [e for e, _, _ in run_stream(["cat", str(f)])] == [{"WindowClosed": {"id": 1}}]


def test_stream_ends_when_niri_is_missing():
    assert run_stream(["no-such-niri-binary"]) == []


def test_stream_skips_schema_mismatched_events_and_still_ends(tmp_path):
    f = tmp_path / "mismatch.jsonl"
    f.write_text('{"WindowClosed": null}\n'
                 '{"WorkspaceActivated": {"id": 2}}\n'
                 '{"WindowClosed": {"id": 1}}\n')
    assert [e for e, _, _ in run_stream(["cat", str(f)])] == [{"WindowClosed": {"id": 1}}]
