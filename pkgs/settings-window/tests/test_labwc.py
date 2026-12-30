import xml.etree.ElementTree as ET

from settings_window import catalog as c
from settings_window import labwc

BASE = """<labwc_config><theme><font place="MenuItem"><size>12</size></font></theme>
<libinput><device category="touchpad"><tap>yes</tap><disableWhileTyping>yes</disableWhileTyping></device></libinput>
<keyboard><default/><keybind key="W-e"/></keyboard></labwc_config>"""
CAPS = {"labwc", "backlight", "idlelock", "idleoff"}


def rows():
    return [(p, r) for p in c.visible_pages(CAPS) for g in p.groups for r in g.rows]


def test_rc_lays_choices_over_the_base():
    root = ET.fromstring(labwc.rc_xml(BASE, {"text": "1.5", "left-handed": "1", "pad-tap": "0"}))
    assert root.findtext("theme/font/size") == "18"
    pad, mouse = (root.find(f"libinput/device[@category='{n}']") for n in ("touchpad", "non-touch"))
    assert pad.findtext("tap") == "no" and pad.findtext("disableWhileTyping") == "yes"
    assert pad.findtext("leftHanded") == mouse.findtext("leftHanded") == "yes"
    assert root.find("keyboard/default") is not None and root.find("keyboard/keybind") is not None
    assert root.find("mouse/default") is not None


def test_damaged_or_withdrawn_choices_fall_back(tmp_path, monkeypatch):
    monkeypatch.setattr(labwc, "PREFS", tmp_path / "p.json")
    assert labwc.get("cursor") == "24"
    labwc.PREFS.write_text('{"cursor": "48", "text": "1.3"}')
    assert labwc.load() == {"text": "1.3"}
    labwc.PREFS.write_text("[")
    assert labwc.load() == {}


def test_defaults_are_on_offer():
    assert all(default in allowed for default, allowed in labwc.KEYS.values())


def test_pages_are_few_and_explain_themselves():
    pages = c.visible_pages(CAPS)
    assert pages[0].id == "easy" and len(pages) <= 7
    for p, r in rows():
        assert r.help.endswith("."), (p.id, r.title)
        assert "Mod +" not in r.help and "sqlch" not in r.help, (p.id, r.title)


def test_every_choice_has_a_name():
    for g in (*c.EASY.groups, *c.EASY_INPUT.groups, c.EASY_BAR):
        for r in (r for r in g.rows if r.kind == "choice"):
            r.options()  # zip(strict=True) raises on a missing name
