import pytest

from settings_window import apps
from settings_window import backend as b


@pytest.fixture
def shelf(tmp_path, monkeypatch):
    one, two = tmp_path / "one/applications", tmp_path / "two/applications"
    one.mkdir(parents=True)
    two.mkdir(parents=True)
    monkeypatch.setenv("XDG_DATA_HOME", str(tmp_path / "one"))
    monkeypatch.setenv("XDG_DATA_DIRS", str(tmp_path / "two"))

    def add(d, name, mime="", extra=""):
        (d / f"{name}.desktop").write_text(
            f"[Desktop Entry]\nName={name.title()}\nMimeType={mime}\n{extra}\n[Desktop Action x]\nName=Wrong\n")
    add(two, "mpv", "video/mp4;video/webm;")
    add(two, "vlc", "video/mp4;")
    add(one, "vlc", "video/mp4;", "Hidden=true")
    add(two, "own", "", "NoDisplay=true")
    add(two, "umpv", "video/mp4;", "NoDisplay=true")
    add(two, "draw", "application/pdf;")
    state = {"now": "mpv.desktop", "calls": []}

    def run(*argv, **_kw):
        if argv[1] == "default":
            state["calls"].append(argv)
            state["now"] = argv[2]
            return ""
        return state["now"]
    monkeypatch.setattr(b, "run", run)
    return state


def test_offers_only_apps_that_open_it(shelf):
    # vlc is deleted by the user's own copy; umpv is only kept out of menus
    assert apps.options("video") == [("mpv.desktop", "Mpv"), ("umpv.desktop", "Umpv")]


def test_current_app_is_listed_even_when_hidden(shelf):
    shelf["now"] = "own.desktop"
    assert ("own.desktop", "Own") in apps.options("video")


def test_choose_sets_only_claimed_types(shelf):
    apps.choose("video", "mpv.desktop")
    assert shelf["calls"] == [("xdg-mime", "default", "mpv.desktop", "video/mp4", "video/webm")]


def test_choose_missing_app(shelf):
    with pytest.raises(b.CommandError):
        apps.choose("video", "gone.desktop")
    assert not shelf["calls"]
