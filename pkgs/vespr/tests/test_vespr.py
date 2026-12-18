import random
from datetime import date

import pytest
from vespr import draft as d
from vespr import odt
from vespr import quiet as q
from vespr.clock import StarClock
from vespr.focus import stanza
from vespr.notes import Notes
from vespr.sparks import RULES, Sparks
from vespr.stars import SKY, Stars


def test_clock_waits_for_the_first_key():
    c = StarClock(10, 5)
    assert c.tick(100) == [] and c.elapsed == 0


def test_half_then_star():
    c = StarClock(10, 100)
    c.key(0)
    assert [c.tick(t) for t in (4, 5, 9, 10, 15)] == [[], ["half"], [], ["star"], ["half"]]
    assert c.progress == 0.5


def test_clock_pauses_when_away_and_resumes():
    c = StarClock(100, 5)
    c.key(0)
    for t in range(1, 60):
        c.tick(t)
    assert c.elapsed == 5
    c.key(60)
    c.tick(61)
    assert c.elapsed <= 7


def test_stars_do_not_repeat_until_all_have_been_out():
    stars = Stars(random.Random(1))
    assert len({stars.rise()[0] for _ in SKY}) == len(SKY)
    assert stars.rise()


def test_stanza():
    text = ["a", "b", "", "c", " ", "d"]
    get = lambda n: text[n] if n < len(text) else None
    assert stanza(get, 1) == (0, 1)
    assert stanza(get, 2) == (2, 2)
    assert stanza(get, 5) == (5, 5)


@pytest.fixture
def draft(tmp_path):
    p = tmp_path / "w" / "a.txt"
    p.parent.mkdir()
    p.write_text("one\n")
    return d.Draft(p, tmp_path / "snap")


def test_save_keeps_bytes_and_leaves_no_temp(draft):
    assert draft.save("one\n  twö \n\n") is None
    assert draft.path.read_bytes() == "one\n  twö \n\n".encode()
    assert [p.name for p in draft.path.parent.iterdir()] == ["a.txt"]


def test_other_machines_version_is_kept(draft):
    draft.path.write_text("theirs")
    kept = draft.save("ours")
    assert kept.read_text() == "theirs" and draft.path.read_text() == "ours"
    assert d.latest(draft.path.parent) == draft.path


def test_reload(draft):
    assert draft.changed_elsewhere() is None
    draft.path.write_text("theirs")
    assert draft.changed_elsewhere() == "theirs" and draft.reload() == "theirs"
    assert draft.save("theirs, then ours") is None


def test_empty_new_draft_leaves_no_file(tmp_path):
    x = d.Draft(tmp_path / "new.txt", tmp_path / "snap")
    x.save("")
    assert not x.path.exists()
    x.save("hi")
    assert x.path.read_text() == "hi"


def test_fresh_never_reuses(tmp_path):
    day = date(2026, 12, 17)
    d.fresh(tmp_path, day).write_text("x")
    assert d.fresh(tmp_path, day).name == "2026-12-17-2.txt"


def test_save_through_symlink(draft, tmp_path):
    link = tmp_path / "link.txt"
    link.symlink_to(draft.path)
    d.Draft(link, tmp_path / "snap").save("via link")
    assert link.is_symlink() and draft.path.read_text() == "via link"


def test_snapshots_are_capped_and_skip_repeats(draft, monkeypatch):
    monkeypatch.setattr(d, "KEEP_SNAPSHOTS", 3)
    for t in "aabcde":
        draft.snapshot(t)
    assert [p.read_text() for p in sorted(draft.snapshots.iterdir())] == ["c", "d", "e"]


def test_notes_round_trip_and_blank_clears(tmp_path):
    n = Notes(tmp_path, "a")
    assert (n.next, n.sky) == ("", "")
    n.leave(" the fish ", "The Kettle", [("Vega", "METEOR", 0.5)], date(2026, 12, 17))
    again = Notes(tmp_path, "a")
    assert (again.next, again.sky) == ("the fish", "The Kettle")
    again.leave("")
    assert (Notes(tmp_path, "a").next, Notes(tmp_path, "a").sky) == ("", "The Kettle")


def test_sparks_offer_his_lines_but_not_this_drafts(tmp_path):
    (tmp_path / "old.txt").write_text("the river came up the stair\nshort\n")
    (tmp_path / "now.txt").write_text("this one is being written now\n")
    s = Sparks(tmp_path, tmp_path / "now.txt", random.Random(2))
    given = [s.strike() for _ in range(len(RULES) + 1)]
    assert len(set(given)) == len(given)
    assert sum("the river came up" in g for g in given) == 1
    assert not any("being written" in g for g in given)
    assert s.strike() in RULES


def test_odt_round_trip(tmp_path):
    text = "Title\n\n  two  spaces\tand a tab\n*slant* and **heavy** & <b>\n* * *\n***\nlast\n"
    odt.write(tmp_path / "x.odt", text)
    assert odt.read(tmp_path / "x.odt") == text


def test_export_never_overwrites(tmp_path):
    assert [odt.export(tmp_path, "a", "x").name for _ in range(3)] == ["a.odt", "a-2.odt", "a-3.odt"]


@pytest.mark.parametrize("before", [False, True])
def test_quiet_puts_dnd_back(monkeypatch, before):
    state = {"dnd": before}
    broken = (lambda: {}["no daemon"], None)
    monkeypatch.setattr(q, "BACKENDS", (broken, (lambda: state["dnd"], lambda on: state.update(dnd=on))))
    with q.quiet():
        assert state["dnd"] is True
    assert state["dnd"] is before


def test_bold_section_break_gets_no_marks():
    assert odt._marked([("***", (False, True))]) == "***"
    assert odt._marked([("a ", (True, False)), ("b", (True, True))]) == "*a* ***b***"


def test_stanza_is_bounded():
    assert stanza(lambda n: "x", 5000) == (4960, 5040)
