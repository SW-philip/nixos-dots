from settings_window import catalog as c
from settings_window.session import Session

BAR = c.Row("Sarcastic comments", "", "toggle", redraw="bar")
PLAIN = c.Row("Do not disturb", "", "toggle")


def test_instant_change_is_undoable_but_not_pending():
    s = Session()
    s.note(PLAIN, False, True)
    assert [x.row for x in s.changed()] == [PLAIN] and not s.pending()


def test_redraw_change_waits_until_drawn():
    s = Session()
    s.note(BAR, True, False)
    assert [x.row for x in s.pending()] == [BAR]
    s.drawn()
    assert not s.pending() and s.changed()


def test_flipping_back_before_a_redraw_cancels_out():
    s = Session()
    s.note(BAR, True, False)
    s.note(BAR, False, True)
    assert not s.changed() and not s.pending()


def test_undo_after_a_redraw_needs_another():
    s = Session()
    s.note(BAR, True, False)
    s.drawn()
    s.note(BAR, False, True)
    assert not s.changed() and s.pending()
    s.drawn()
    assert not s.changes


def test_first_value_is_kept_across_changes():
    s = Session()
    s.note(PLAIN, 30, 50)
    s.note(PLAIN, 50, 70)
    assert s.changed()[0].before == 30
