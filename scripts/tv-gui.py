#!/usr/bin/env python3
"""tv-gui — set up the ErsatzTV channels' time blocks and what plays between shows.

Edits the same schedule as `tv schedule` (modules/ersatztv-lineup.json).
Needs GTK 4 and PyGObject: run it as `tv gui`, which finds the tv-gui wrapper.
"""
import copy
import importlib.util
import re
import subprocess
import sys
import threading
from pathlib import Path

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Pango

HERE = Path(__file__).resolve().parent


def sibling(name, file):
    spec = importlib.util.spec_from_file_location(name, HERE / file)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


tv = sibling("tv", "tv.py")
model = sibling("tv_model", "tv_model.py")

PALETTE = Path.home() / ".config/waybar/palette.sh"
CSS = """
* { background-image: none; text-shadow: none; font-family: "Josefin Sans", "JetBrainsMono Nerd Font", sans-serif; }
window, popover > contents { background-color: @FADE; color: @LIGHT; }
.side { padding: 14px 10px; border-right: 1px solid alpha(@LIGHT, .15); }
list { background-color: transparent; }
list row { padding: 9px 12px; border-radius: 14px 4px 14px 4px; color: @LIGHT; }
list row:hover { background-color: alpha(@LIGHT, .08); }
list row:selected { background-color: @MURK; box-shadow: inset 3px 0 0 0 @SUN; }
.page { padding: 22px 28px 30px 28px; }
.title { font-size: 26px; font-weight: 600; }
.head { font-size: 15px; font-weight: 700; color: @SUN; margin-top: 16px; }
.dim { font-size: 13px; color: alpha(@LIGHT, .75); }
.time { font-family: "JetBrainsMono Nerd Font"; font-size: 13px; color: alpha(@LIGHT, .75); }
button, entry, dropdown > button { background-color: @MURK; color: @LIGHT; border: 1px solid alpha(@LIGHT, .35);
  border-radius: 10px; box-shadow: none; padding: 6px 12px; min-height: 22px; }
button:hover { border-color: @SUN; }
button:focus-visible, entry:focus-within { outline: 2px solid @SUN; outline-offset: 1px; }
button:checked, button.go { background-color: @SUN; color: @NIGHT; border-color: @SUN; }
button:disabled { opacity: .45; }
button.small { padding: 2px 8px; min-height: 18px; }
.card { background-color: @MURK; border: 1px solid alpha(@LIGHT, .3); border-radius: 14px 4px 14px 4px; padding: 10px 12px; }
.card.episode { border: 2px solid @SUN; }
.card-name { font-size: 15px; font-weight: 700; }
.preview { background-color: @MURK; border-radius: 12px; padding: 12px 16px; }
.episode-line { font-weight: 700; }
.foot { padding: 10px 24px; border-top: 1px solid alpha(@LIGHT, .15); }
.bad { color: @FLARE; font-weight: 600; }
popover listview { background-color: transparent; }
popover row:hover, popover row:selected { background-color: @MURK; }
"""


def palette():
    text = PALETTE.read_text() if PALETTE.is_file() else ""
    return dict(re.findall(r'^export (\w+)="(#[0-9a-fA-F]{6})"', text, re.MULTILINE))


def in_thread(work, done):
    def go():
        try:
            result, error = work(), None
        except (Exception, SystemExit) as e:  # noqa: BLE001 show it in the window instead of dying in a thread
            result, error = None, str(e) or type(e).__name__
        GLib.idle_add(lambda: done(result, error) and False)
    threading.Thread(target=go, daemon=True).start()


def label(text, *classes, wrap=True):
    w = Gtk.Label(label=text, xalign=0, wrap=wrap, wrap_mode=Pango.WrapMode.WORD_CHAR)
    for c in classes:
        w.add_css_class(c)
    return w


def button(text, clicked, *classes, tip=None):
    w = Gtk.Button(label=text, valign=Gtk.Align.CENTER)
    for c in classes:
        w.add_css_class(c)
    if tip:
        w.set_tooltip_text(tip)
        w.update_property([Gtk.AccessibleProperty.LABEL], [tip])
    w.connect("clicked", lambda _b: clicked())
    return w


def row(*children, spacing=8):
    w = Gtk.Box(spacing=spacing)
    for c in children:
        w.append(c)
    return w


def flow(children):
    w = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, max_children_per_line=30, column_spacing=6, row_spacing=6,
                    homogeneous=False, halign=Gtk.Align.START)
    for c in children:
        c.set_halign(Gtk.Align.START)
        w.append(c)
        c.get_parent().set_focusable(False)
    return w


def dropdown(options, value, chosen):
    """options: [(value, text)]"""
    keys = [k for k, _ in options]
    w = Gtk.DropDown.new_from_strings([t for _, t in options])
    w.set_selected(keys.index(value) if value in keys else Gtk.INVALID_LIST_POSITION)
    w.connect("notify::selected", lambda d, _p: chosen(keys[d.get_selected()]))
    return w


def clear(box):
    while child := box.get_first_child():
        box.remove(child)


def minute_clock(minute):
    h = int(minute // 60) % 24
    return f"{h % 12 or 12}:{int(minute % 60):02} {'AM' if h < 12 else 'PM'}"


class DayStrip(Gtk.DrawingArea):
    """6 AM to 6 AM. Click a block to edit it; drag an edge to move it."""
    HEIGHT, GRAB = 84, 9

    def __init__(self, win):
        super().__init__(content_height=self.HEIGHT, hexpand=True)
        self.win, self.edge, self.start = win, None, 0
        self.set_draw_func(self.draw)
        drag = Gtk.GestureDrag()
        drag.connect("drag-begin", self.begin)
        drag.connect("drag-update", lambda _g, dx, _dy: self.drag(dx))
        drag.connect("drag-end", lambda _g, _dx, _dy: self.end())
        self.add_controller(drag)
        motion = Gtk.EventControllerMotion()
        motion.connect("motion", lambda _c, x, _y: self.set_cursor_from_name("ew-resize" if self.edge_at(x) is not None else "pointer"))
        self.add_controller(motion)

    def x(self, hour):
        return (hour - model.DAY_START) / 24 * self.get_width()

    def edge_at(self, x):
        for i, b in enumerate(self.win.blocks()[:-1]):
            if abs(x - self.x(b["until"])) <= self.GRAB:
                return i
        return None

    def begin(self, _g, x, _y):
        self.start, self.edge = x, self.edge_at(x)
        if self.edge is None:
            for i, b in enumerate(self.win.blocks()):
                if self.x(b["from"]) <= x < self.x(b["until"]):
                    self.win.pick_block(i)

    def drag(self, dx):
        if self.edge is not None:
            hour = round((self.start + dx) / max(self.get_width(), 1) * 24 + model.DAY_START)
            if model.move_edge(self.win.blocks(), self.edge, hour):
                self.queue_draw()

    def end(self):
        if self.edge is not None:
            self.edge = None
            self.win.changed()

    def draw(self, _area, cr, _w, h):
        color = self.win.rgb
        for i, b in enumerate(self.win.blocks()):
            x, w = self.x(b["from"]), self.x(b["until"]) - self.x(b["from"])
            on = i == self.win.block
            cr.set_source_rgb(*color("SUN" if on else "MURK"))
            cr.rectangle(x + 2, 2, w - 4, h - 24)
            cr.fill()
            cr.save()
            cr.rectangle(x + 2, 2, w - 8, h)
            cr.clip()
            cr.set_source_rgb(*color("NIGHT" if on else "LIGHT"))
            self.text(cr, b["name"].replace("-", " ").capitalize(), x + 10, 12, 14, True)
            self.text(cr, f"{len(b['shows'])} show{'s' * (len(b['shows']) != 1)}", x + 10, 34, 12)
            cr.set_source_rgb(*color("LIGHT"))
            self.text(cr, tv.clock(b["from"]), x + 4, h - 18, 12)
            cr.restore()

    def text(self, cr, text, x, y, size, bold=False):
        gi.require_version("PangoCairo", "1.0")
        from gi.repository import PangoCairo
        layout = self.create_pango_layout(text)
        font = Pango.FontDescription(f"Josefin Sans {'Bold' if bold else ''}")
        font.set_absolute_size(size * Pango.SCALE)
        layout.set_font_description(font)
        cr.move_to(x, y)
        PangoCairo.show_layout(cr, layout)


class Window(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="TV blocks", default_width=1180, default_height=820)
        self.colors = palette()
        self.saved = tv.load()
        self.lineup = copy.deepcopy(self.saved)
        self.number, self.block = next(iter(self.lineup["channels"])), 0
        self.shows, self.folders, self.closing, self.busy = {}, {}, False, False
        self.pending, self.strip, self.preview, self.scan_result = 0, None, None, None

        self.nav = Gtk.ListBox(selection_mode=Gtk.SelectionMode.BROWSE)
        self.nav.connect("row-selected", self.pick_channel)
        side = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, width_request=230)
        side.add_css_class("side")
        side.append(Gtk.ScrolledWindow(child=self.nav, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER))
        side.append(button("New channel…", self.new_channel))
        side.append(button("Get videos…", lambda: self.terminal("add"), tip="Download shows, clips or commercials in a terminal"))

        self.page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        self.page.add_css_class("page")
        self.scroll = Gtk.ScrolledWindow(child=self.page, hexpand=True, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        self.status = label("Looking at what's on disk…", "dim")
        self.status.set_hexpand(True)
        self.undo_button = button("Undo all", self.revert)
        self.save_button = button("Save", self.save)
        self.air_button = button("Save and put on air", lambda: self.save(live=True), "go")
        foot = row(self.status, self.undo_button, self.save_button, self.air_button)
        foot.add_css_class("foot")
        right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        right.append(self.scroll)
        right.append(foot)
        self.set_child(row(side, right, spacing=0))
        self.connect("close-request", self.close_request)

        self.fill_nav()
        self.changed()
        in_thread(self.scan, self.scanned)
        # coming back from Get videos… finds what it fetched
        self.connect("notify::is-active", lambda *_: self.is_active() and in_thread(self.scan, self.scanned))

    # -- data

    def scan(self):
        shows = {}
        for root, grown in ((tv.TV_ROOT, False), (tv.GROWN_ROOT, True)):
            for d in tv.show_dirs(root):
                if '"' not in (title := tv.title_of(d)) and tv.videos(d):
                    shows[title] = (d, grown)
        return shows, {n: len(tv.videos(tv.DEST_ROOT / p)) for n, p in tv.clip_folders().items() if n != "music-videos"}

    def scanned(self, result, error):
        if error:
            self.say(f"Couldn't read the video folders: {error}", bad=True)
            return
        if result == self.scan_result:
            return
        self.scan_result = result
        self.shows, self.folders = dict(result[0]), result[1]
        # spell shows the way the schedule already does
        for t in {s for r in tv.show_places(self.lineup).values() for s in r["shows"]} - set(self.shows):
            if match := next((x for x in self.shows if tv.norm(x) == tv.norm(t)), None):
                self.shows[t] = self.shows.pop(match)
        self.changed()

    def rgb(self, name):
        c = Gdk.RGBA()
        c.parse(self.colors.get(name, "gray"))
        return c.red, c.green, c.blue

    def channel(self):
        return self.lineup["channels"][self.number]

    def blocks(self):
        return self.channel().get("blocks", [])

    def record(self):
        return self.blocks()[self.block] if self.blocks() else self.channel()

    def count(self, pool):
        return sum(self.folders.get(f, 0) for f in self.lineup["clips"][pool]["folders"])

    def pools(self, timed):
        """Clip groups with something to play; a block also needs their length."""
        return [k for k, p in self.lineup["clips"].items()
                if (not self.folders or self.count(k)) and ("mins" in p or not timed)]

    # -- moving around

    def fill_nav(self):
        clear(self.nav)
        for n, c in self.lineup["channels"].items():
            r = Gtk.ListBoxRow(child=label(f"{n}  {c['name']}", wrap=False))
            r.number = n
            self.nav.append(r)
            if n == self.number:
                self.nav.select_row(r)

    def pick_channel(self, _nav, r):
        if r and r.number != self.number:
            self.number, self.block = r.number, 0
            self.rebuild()
            self.scroll.get_vadjustment().set_value(0)

    def pick_block(self, i):
        self.block = i
        self.rebuild()

    def changed(self, rebuild=True):
        dirty = self.lineup != self.saved
        for b in (self.undo_button, self.save_button):
            b.set_sensitive(dirty and not self.busy)
        self.air_button.set_sensitive(not self.busy)
        bad = model.problems(self.lineup)
        if bad:
            self.say(bad[0], bad=True)
        else:
            self.say("You have changes that aren't saved yet." if dirty else "Everything is saved.")
        if rebuild:
            self.rebuild()
        elif self.preview:
            self.fill_preview()

    def rebuild(self):
        """Later, not now: the button or dropdown that asked is still handling its click."""
        if not self.pending:
            self.pending = GLib.idle_add(self.build)

    def say(self, text, bad=False):
        self.status.set_text(text)
        (self.status.add_css_class if bad else self.status.remove_css_class)("bad")

    def edit(self, change):
        change()
        self.changed()

    # -- the page

    def build(self):
        self.pending = 0
        at = self.scroll.get_vadjustment().get_value()
        self.strip = self.preview = None
        clear(self.page)
        channel, add = self.channel(), self.page.append
        head = row(label(channel["name"], "title", wrap=False))
        head.get_first_child().set_hexpand(True)
        head.append(button("Remove channel…", self.remove_channel))
        add(head)
        if self.blocks():
            add(label("Click a block to change it. Drag the line between two blocks to change the time.", "dim"))
            self.strip = DayStrip(self)
            add(self.strip)
            self.build_times()
        elif "shows" in channel:
            add(row(label("Plays the same way all day.", "dim"), button("Split the day into blocks", self.use_blocks)))
        else:
            add(label("Plays a whole library, not single shows. You can still choose what goes between.", "dim"))
        record = self.record()
        if "shows" in record:
            self.build_shows(record)
        self.build_loop(record)
        if "pad" in record:
            add(label("Fill leftover time at the end with", "head"))
            options = [(k, self.pool_text(k)) for k in self.pools(True)]
            add(row(dropdown(options, record["pad"], lambda k: self.edit(lambda: record.update(pad=k)))))
        add(label("How it will look", "head"))
        self.preview = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        self.preview.add_css_class("preview")
        add(self.preview)
        add(label("Times are estimates, from how long each show and clip group runs on average.", "dim"))
        self.fill_preview()
        GLib.idle_add(lambda: self.scroll.get_vadjustment().set_value(at) and False)
        return GLib.SOURCE_REMOVE

    def build_times(self):
        blocks, i = self.blocks(), self.block
        b = blocks[i]
        name = Gtk.Entry(text=b["name"], width_chars=16, valign=Gtk.Align.CENTER)
        name.update_property([Gtk.AccessibleProperty.LABEL], ["Block name"])

        def rename(*_):
            new = tv.slug(name.get_text())
            if b in blocks and new and new != b["name"]:
                b["name"] = model.free_name([x for x in blocks if x is not b], self.lineup["clips"], new)
                self.changed(rebuild=False)
        name.connect("activate", rename)
        focus = Gtk.EventControllerFocus()
        focus.connect("leave", rename)
        name.add_controller(focus)
        line = row(name, label(f"{tv.clock(b['from'])} to", wrap=False))
        if i < len(blocks) - 1:
            hours = range(b["from"] + 1, blocks[i + 1]["until"])
            line.append(dropdown([(h, tv.clock(h)) for h in hours], b["until"],
                                 lambda h: self.edit(lambda: model.move_edge(blocks, i, h))))
        else:
            line.append(label(tv.clock(b["until"]), wrap=False))
        split = button("Split in two", lambda: self.edit(lambda: model.split(blocks, self.lineup["clips"], i)))
        split.set_sensitive(b["until"] - b["from"] > 1)
        gone = button("Remove block", self.remove_block)
        gone.set_sensitive(len(blocks) > 1)
        line.append(split)
        line.append(gone)
        self.page.append(line)

    def build_shows(self, record):
        self.page.append(label("Shows", "head"))
        grown = self.channel().get("grownups", False)
        titles = {t for t, (_, g) in self.shows.items() if g == grown or (grown and not g and t in record["shows"])} | set(record["shows"])
        chips = []
        for t in sorted(titles, key=str.casefold):
            chip = Gtk.ToggleButton(label=t if not self.shows or t in self.shows else f"{t} (deleted)", active=t in record["shows"])

            def toggled(w, t=t):
                if w.get_active() and t not in record["shows"]:
                    record["shows"].append(t)
                elif not w.get_active() and t in record["shows"]:
                    record["shows"].remove(t)
                self.changed(rebuild=False)
            chip.connect("toggled", toggled)
            chips.append(chip)
        self.page.append(flow(chips))
        order = [("shuffle", "Shuffled"), ("chronological", "In order")]
        self.page.append(row(label("Play episodes", wrap=False), dropdown(
            order, record.get("order", "shuffle"),
            lambda o: self.edit(lambda: record.pop("order", None) if o == "shuffle" else record.update(order=o)))))

    def pool_text(self, key):
        mins = self.lineup["clips"][key].get("mins")
        detail = ", ".join(x for x in (f"{self.count(key)} clips" if self.folders else "", f"about {mins:g} min" if mins else "") if x)
        return f"{model.pool_label(key)} ({detail})" if detail else model.pool_label(key)

    def build_loop(self, record):
        self.page.append(label("What plays, in this order, over and over", "head"))
        cards = model.runs(record.get("pattern", ["main"]))

        def put():
            record["pattern"] = model.flat(cards) or ["main"]
            self.changed()

        def swap(i, j):
            cards[i], cards[j] = cards[j], cards[i]
            put()

        def more(i, by):
            cards[i][1] += by
            if not cards[i][1]:
                cards.pop(i)
            put()

        widgets = []
        for i, (key, n) in enumerate(cards):
            name = "Episode" if key == "main" else model.pool_label(key)
            card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            card.add_css_class("card")
            if key == "main":
                card.add_css_class("episode")
            card.append(label(name if n == 1 else f"{n} × {name}", "card-name", wrap=False))
            left = button("‹", lambda i=i: swap(i, i - 1), "small", tip=f"Move {name} earlier")
            right = button("›", lambda i=i: swap(i, i + 1), "small", tip=f"Move {name} later")
            fewer = button("−", lambda i=i: more(i, -1), "small", tip=f"One less {name}")
            left.set_sensitive(i > 0)
            right.set_sensitive(i < len(cards) - 1)
            fewer.set_sensitive(len(cards) > 1 or n > 1)
            card.append(row(left, fewer, button("+", lambda i=i: more(i, 1), "small", tip=f"One more {name}"), right, spacing=4))
            widgets.append(card)
        self.page.append(flow(widgets))

        def add(key):
            cards.append([key, 1])
            put()
        timed = "until" in record
        self.page.append(label("Add to the end", "dim"))
        self.page.append(flow([button("+ Episode", lambda: add("main")),
                               *(button(f"+ {model.pool_label(k)}", lambda k=k: add(k), tip=self.pool_text(k)) for k in self.pools(timed)),
                               button("New clip group…", self.new_pool, tip="Make a group from clip folders, e.g. commercials")]))

    def fill_preview(self):
        if self.strip:
            self.strip.queue_draw()
        record, box = self.record(), self.preview
        clear(box)
        items = model.day(self.lineup, record)
        if "shows" in record or "blocks" in self.channel():
            box.append(label(model.summary(items), "dim"))
        shown = items[:14]
        if items[-1][1] == "pad" and items[-1] not in shown:
            shown = [*items[:13], None, items[-1]]
        for item in shown:
            if item is None:
                box.append(label("…and so on until", "dim"))
                continue
            at, key, mins = item
            name = {"main": "Episode", "pad": f"{model.pool_label(record.get('pad', ''))} until the next block"}.get(key) or model.pool_label(key)
            when = label(minute_clock(at), "time", wrap=False)
            when.set_size_request(84, -1)
            line = row(when, label(name, *(["episode-line"] if key == "main" else []), wrap=False))
            line.append(label(f"{mins:.0f} min" if mins >= 1 else "under a minute", "dim", wrap=False))
            box.append(line)

    # -- bigger changes

    def use_blocks(self):
        pads = self.pools(True)
        if not pads:
            self.say("Blocks need a clip group to fill leftover time. Make one first.", bad=True)
            return
        channel = self.channel()
        channel["pattern"] = [s for s in channel.get("pattern", ["main"]) if s == "main" or s in pads] or ["main"]
        self.block = 0
        self.edit(lambda: model.use_blocks(channel, self.lineup["clips"], "previews" if "previews" in pads else pads[0]))

    def remove_block(self):
        model.remove(self.blocks(), self.block)
        self.block = max(0, self.block - 1)
        self.changed()

    def ask(self, title, body, buttons, done, extra=None):
        """buttons: [(text, answer)], the last is the main one."""
        d = Gtk.Window(transient_for=self, modal=True, title=title, default_width=440)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        box.add_css_class("page")
        box.append(label(title, "title"))
        if body:
            box.append(label(body))
        if extra:
            box.append(extra)
        line = Gtk.Box(spacing=8, halign=Gtk.Align.END)

        def answer(a):
            if done(a) is not False:
                d.destroy()
        for i, (text, a) in enumerate(buttons):
            line.append(button(text, lambda a=a: answer(a), *(["go"] if i == len(buttons) - 1 else [])))
        box.append(line)
        d.set_child(box)
        d.present()

    def remove_channel(self):
        c = self.channel()

        def done(yes):
            if yes:
                del self.lineup["channels"][self.number]
                self.number, self.block = next(iter(self.lineup["channels"])), 0
                self.fill_nav()
                self.changed()
        if len(self.lineup["channels"]) > 1:
            self.ask(f"Remove {c['name']}?", f"The videos stay on disk. Once it's on air, also delete channel {self.number} "
                     "and its playout at http://localhost:8409.", [("Keep it", False), ("Remove it", True)], done)

    def new_channel(self):
        name, number = Gtk.Entry(placeholder_text="Name"), Gtk.Entry(placeholder_text="Number")
        grown = Gtk.CheckButton(label="For grown-ups")
        error = label("", "bad")
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        for w in (name, number, grown, error):
            box.append(w)
        channels = self.lineup["channels"]

        def suggest(*_):
            number.set_text(str(next(n for n in range(21 if grown.get_active() else 1, 1000) if str(n) not in channels)))
        grown.connect("toggled", suggest)
        suggest()

        def done(yes):
            if not yes:
                return None
            title, n = name.get_text().strip(), number.get_text().strip()
            if not tv.slug(title) or tv.slug(title) in {tv.slug(c["name"]) for c in channels.values()}:
                error.set_text("Give it a name no other channel has.")
                return False
            if not re.fullmatch(r"[1-9]\d{0,2}", n) or n in channels:
                error.set_text("That number is taken or isn't a number.")
                return False
            channels[n] = {"name": title, **({"grownups": True} if grown.get_active() else {}), "shows": [], "pattern": ["main"]}
            self.lineup["channels"] = dict(sorted(channels.items(), key=lambda kv: int(kv[0])))
            self.number, self.block = n, 0
            self.fill_nav()
            self.changed()
            return None
        self.ask("New channel", "Once it's on air, also add it at http://localhost:8409: Channels → Add, then "
                 "Playouts → Add → Sequential → /schedules/<number>.yaml.", [("Cancel", False), ("Add it", True)], done, box)

    def new_pool(self):
        name, error = Gtk.Entry(placeholder_text="Name, e.g. Commercials"), label("", "bad")
        checks = {f: Gtk.CheckButton(label=f"{f} ({n} clips)") for f, n in self.folders.items() if n}
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        for w in (name, *checks.values(), error):
            box.append(w)

        def done(yes):
            if not yes:
                return None
            key, folders = model.pool_key(name.get_text()), [f for f, c in checks.items() if c.get_active()]
            names = {b["name"] for c in self.lineup["channels"].values() for b in c.get("blocks", [])}
            if not key or key in {*self.lineup["clips"], *names, "main", "pad"}:
                error.set_text("Give it a name that isn't taken.")
                return False
            if not folders:
                error.set_text("Tick at least one folder.")
                return False
            self.measure_pool(key, folders)
            return None
        self.ask("New clip group", "Tick the folders it plays from. To get commercials, use Get videos… first.",
                 [("Cancel", False), ("Make it", True)], done, box)

    def measure_pool(self, key, folders):
        self.say("Measuring the clips…")
        paths = tv.clip_folders()

        def work():
            mins = [m for f in folders for p in tv.videos(tv.DEST_ROOT / paths[f]) if (m := tv.tv_show.minutes(p))]
            if not mins:
                raise tv.Oops("none of those clips would play")
            return round(sum(mins) / len(mins), 1)

        def done(mins, error):
            if error:
                self.say(f"Couldn't make the group: {error}", bad=True)
                return
            self.lineup["clips"][key] = {"folders": folders, "mins": mins}
            self.changed()
        in_thread(work, done)

    # -- saving

    def revert(self):
        self.lineup = copy.deepcopy(self.saved)
        self.number = self.number if self.number in self.lineup["channels"] else next(iter(self.lineup["channels"]))
        self.block = 0
        self.fill_nav()
        self.changed()

    def save(self, live=False, then=None):
        if self.busy or model.problems(self.lineup):
            self.changed(rebuild=False)
            return
        if self.lineup == self.saved:
            if live:
                self.terminal("live")
            return
        self.busy = True
        self.changed(rebuild=False)
        self.say("Saving…")
        new, before = copy.deepcopy(self.lineup), self.saved

        def work():
            # only a block needs to know how long its shows run
            for b in (b for c in new["channels"].values() for b in c.get("blocks", [])):
                for t in b["shows"]:
                    if t not in new["runtime"] and t in self.shows:
                        new["runtime"][t] = tv.measure(self.shows[t][0])
            if tv.load() != before:
                raise tv.Oops("the schedule was changed somewhere else while this was open. Reopen this window to see it")
            tv.save(new)
            return new

        def done(result, error):
            self.busy = False
            if error:
                self.changed(rebuild=False)
                self.say(f"Not saved: {error}", bad=True)
                return
            # edits made while it was saving stay unsaved
            self.lineup["runtime"] = copy.deepcopy(result["runtime"])
            self.saved = result
            self.changed(rebuild=False)
            if live:
                self.terminal("live")
            elif then:
                then()
            else:
                self.say("Saved. It goes on air when you press Save and put on air.")
        in_thread(work, done)

    def terminal(self, command):
        hold = f'python3 -I "{HERE / "tv.py"}" {command}; echo; read -rp "Press Enter to close"'
        try:
            subprocess.Popen(["ghostty", "-e", "bash", "-c", hold], start_new_session=True)
        except FileNotFoundError:
            self.say(f"Couldn't open a terminal; run `tv {command}` in one.", bad=True)

    def close_request(self, _w):
        if self.closing or self.lineup == self.saved:
            return False

        def leave():
            self.closing = True
            self.close()

        def done(a):
            if a == "save":
                self.save(then=leave)
            elif a == "drop":
                leave()
        self.ask("Save your changes?", "", [("Keep editing", None), ("Throw them away", "drop"), ("Save", "save")], done)
        return True


def activate(app):
    if win := app.get_active_window():
        win.present()
        return
    provider = Gtk.CssProvider()
    colors = palette()
    provider.load_from_string(re.sub(r"@([A-Z]+)\b", lambda m: colors.get(m[1], "gray"), CSS) if colors else "")
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_USER)
    Window(app).present()


if __name__ == "__main__":
    application = Gtk.Application(application_id="dev.prepko.tv-gui", flags=Gio.ApplicationFlags.DEFAULT_FLAGS)
    application.connect("activate", activate)
    sys.exit(application.run([]))
