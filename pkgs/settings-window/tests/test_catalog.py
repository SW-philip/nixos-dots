from settings_window import catalog as c

ALL = {"desktop", "touch", "backlight", "fullthemes", "idlelock", "noidlelock", "idleoff"}


def rows(caps):
    return [(p, r) for p in c.visible_pages(caps) for g in p.groups for r in g.rows]


def test_every_row_explains_itself():
    for p, r in rows(ALL):
        assert len(r.help.split()) >= 3, (p.id, r.title)
        assert r.help.endswith("."), (p.id, r.title)


def test_changes_say_how_long_they_last():
    for p, r in rows(ALL):
        if r.kind in ("toggle", "slider", "choice"):
            assert r.lasts and r.get and r.set, (p.id, r.title)
        if r.kind == "choice":
            assert r.options, (p.id, r.title)


def test_page_ids_unique():
    ids = [p.id for p in c.PAGES]
    assert len(ids) == len(set(ids))


def test_capabilities_hide_rows():
    titles = {r.title for _, r in rows({"desktop"})}
    assert "Which monitors" in titles and "Brightness" not in titles
    titles = {r.title for _, r in rows({"touch", "backlight"})}
    assert "Brightness" in titles and "Which monitors" not in titles
    assert all(g.rows for p in c.visible_pages(set()) for g in p.groups)


def test_search_uses_plain_words():
    def hits(q):
        return {r.title for p, r in rows(ALL) if c.matches(p, r, q)}
    assert "Open an app" in hits("program")
    assert "Forget copied items" in hits("clipboard clear")
    assert "Demo mode" in hits("hide history")
    assert not hits("zzzz")


def test_choice_values_are_strings():
    for p, r in rows(ALL):
        if r.title in ("Lock after", "Dim the screen after", "How long they stay"):
            assert all(v.isdigit() for v, _ in r.options()), r.title


def test_idle_rows_follow_the_account():
    guest = {r.title for _, r in rows({"desktop", "noidlelock"})}
    assert "Lock after" not in guest and "Stay awake" in guest
    assert [r.title for _, r in rows({"desktop", "idlelock"})].count("Stay awake") == 1


def test_start_page_offers_the_tour():
    start = next(p for p in c.visible_pages(ALL) if p.id == "start")
    tour = [r for g in start.groups for r in g.rows if r.title == "Take the tour"]
    assert len(tour) == 1 and tour[0].kind == "action" and tour[0].set


def test_setup_rows_resolve_in_order():
    assert [r.title for r in c.setup_rows(ALL)] == [t for _, t in c.SETUP]


def test_setup_rows_skip_what_caps_hide():
    assert len(c.setup_rows(set())) <= len(c.SETUP)
