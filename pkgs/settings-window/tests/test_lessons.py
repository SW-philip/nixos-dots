import json
from pathlib import Path

from settings_window.lessons import LESSONS
from settings_window.niri_events import Tracker

FIXTURE = Path(__file__).parent / "fixtures" / "niri-events.jsonl"
EVENTS = [json.loads(line) for line in FIXTURE.read_text().splitlines() if line.strip()]
BURST = 5  # the fixture's opening state burst


def firing(lesson):
    """Indexes of fixture events that would complete this lesson."""
    t, hits = Tracker(), []
    for i, e in enumerate(EVENTS):
        before, after = t.apply(e)
        if lesson.done(e, before, after):
            hits.append(i)
    return hits


def test_order_and_titles():
    assert [l.title for l in LESSONS] == [
        "Open an app", "Open Files directly", "Move between windows", "Float a window",
        "Change workspace", "See everything", "Close a window", "Show every shortcut"]


def test_each_lesson_is_watched_or_acted():
    for l in LESSONS:
        assert (l.done is None) == bool(l.action), l.title
    assert LESSONS[-1].action == ("niri", "msg", "action", "show-hotkey-overlay")


def test_text_reads_as_sentences():
    for l in LESSONS:
        assert l.help.endswith("."), l.title
        assert l.combo.startswith("Mod"), l.title


def test_nothing_completes_during_the_opening_burst():
    for l in LESSONS:
        if l.done:
            assert all(i >= BURST for i in firing(l)), l.title


def test_each_check_fires_on_its_event():
    new, focus, floated, ws, overview, closed = (LESSONS[i] for i in (0, 2, 3, 4, 5, 6))
    assert firing(new) == [5, 7]
    assert firing(LESSONS[1]) == [5, 7]
    assert firing(focus) == [9]  # opening a window already focuses it
    assert firing(floated) == [10]
    assert firing(ws) == [11, 13]
    assert firing(overview) == [12]
    assert firing(closed) == [15]


def test_a_changed_window_is_not_a_new_one():
    t = Tracker()
    for e in EVENTS[:BURST]:
        t.apply(e)
    e = {"WindowOpenedOrChanged": {"window": {"id": 13, "is_focused": True, "is_floating": False}}}
    before, after = t.apply(e)
    assert not LESSONS[0].done(e, before, after)


def test_refocusing_the_same_window_does_not_count():
    t = Tracker()
    for e in EVENTS[:BURST]:
        t.apply(e)
    e = {"WindowFocusChanged": {"id": 13}}
    before, after = t.apply(e)
    assert not LESSONS[2].done(e, before, after)


def test_every_lesson_has_the_windows_it_needs():
    open_windows = 0  # assume the tour starts on an empty desktop
    for l in LESSONS:
        assert open_windows >= l.needs, l.title
        open_windows += l.adds
