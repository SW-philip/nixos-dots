import math
import os
import signal
import time
from datetime import date

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, Gio, GLib, GObject, Gtk

from . import odt, palette
from .clock import STAR_SECONDS, StarClock
from .focus import stanza
from .notes import Notes
from .sound import Sound
from .sparks import Sparks
from .stars import Stars

COLUMN = 720
EYE_LINE = 0.45  # the line being written stays at this height
SAVE_AFTER = 1.5
SAVE_AT_LEAST = 5
LINE_SECONDS = 14
STRETCH_EVERY = 5  # stars
SKY_WIDTH, SKY_HEIGHT, SKY_STEP = 300, 56, 34
SPARK_SECONDS = 90
NAMED_FROM = 3  # stars it takes to make a constellation
HINT = "ctrl+g  spark      ctrl+e  revise      ctrl+o  odt      ctrl+t  sound      ctrl+q  leave"

BASE_CSS = """
window.vespr textview, window.vespr textview text { background: transparent; }
window.vespr textview { font-family: "EB Garamond", serif; font-size: 25px; }
window.vespr .foot { font-size: 15px; }
window.vespr .note { font-family: "EB Garamond", serif; font-size: 25px; font-style: italic; }
window.vespr .ask { font-family: "EB Garamond", serif; font-size: 25px; }
window.vespr entry { font-family: "EB Garamond", serif; font-size: 22px; padding: 8px 14px; }
window.vespr button { padding: 8px 22px; }
window.vespr entry, window.vespr button { border: none; box-shadow: none; text-shadow: none; background-image: none; }
window.vespr progressbar trough, window.vespr progressbar progress {
  min-height: 3px; min-width: 0; margin: 0; border: none; border-radius: 0; }
"""


class Window(Gtk.ApplicationWindow):
    def __init__(self, app, draft, folder, notice=""):
        super().__init__(application=app, title="Vespr", default_width=1100, default_height=760)
        self.add_css_class("vespr")
        self.draft, self.folder = draft, folder
        self.notes = Notes(folder, draft.path.stem)
        self.sparks = Sparks(folder, draft.path)
        self.clock = StarClock(float(os.environ.get("VESPR_STAR_SECONDS", STAR_SECONDS)))
        self.stars = Stars()
        self.palette = {}
        self.sound = Sound(os.environ["VESPR_SOUNDS"])
        self.locked = self.leaving = self.loading = False
        self.drafting = True
        self.dirty_since = self.changed_at = None
        self.save_failed = self.leave_anyway = False
        self.message_until = 0

        self.view = Gtk.TextView(wrap_mode=Gtk.WrapMode.WORD_CHAR, accepts_tab=False,
                                 pixels_inside_wrap=8, pixels_below_lines=8)
        self.buf = self.view.get_buffer()
        self.buf.set_enable_undo(False)
        self.buf.set_text(draft.text)
        self.near = self.buf.create_tag("stanza")
        self.lit = self.buf.create_tag("line")
        self.buf.place_cursor(self.buf.get_end_iter())
        self.start_words = len(draft.text.split())

        scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER,
                                    vscrollbar_policy=Gtk.PolicyType.EXTERNAL, vexpand=True)
        scroll.set_child(self.view)
        page = Adw.Clamp(maximum_size=COLUMN, tightening_threshold=COLUMN, child=scroll)
        over = Gtk.Overlay(child=page)
        over.add_overlay(self.build_arrive())
        self.stack = Gtk.Stack(transition_type=Gtk.StackTransitionType.CROSSFADE, transition_duration=350)
        self.stack.add_named(over, "page")
        self.stack.add_named(self.build_leave(), "leave")

        self.left = Gtk.Label(xalign=0, css_classes=["foot"])
        self.sky = Gtk.DrawingArea(content_width=SKY_WIDTH, content_height=SKY_HEIGHT)
        self.sky.set_draw_func(self.draw_foot_sky)
        self.right = Gtk.Label(xalign=1, css_classes=["foot"])
        self.foot = Gtk.CenterBox(start_widget=self.left, center_widget=self.sky, end_widget=self.right,
                                  margin_start=28, margin_end=28, margin_bottom=10)
        self.line = Gtk.Label(label=HINT, css_classes=["foot"], margin_bottom=8, margin_start=28,
                              margin_end=28, wrap=True, height_request=44, yalign=1, justify=Gtk.Justification.CENTER)
        self.bar = Gtk.ProgressBar()
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        for w in (self.stack, self.line, self.foot, self.bar):
            box.append(w)
        self.set_child(box)

        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self.on_key)
        self.view.add_controller(keys)
        self.buf.connect("delete-range", self.on_delete)
        self.buf.connect("insert-text", self.on_insert)
        self.buf.connect("changed", self.on_changed)
        self.buf.connect("notify::cursor-position", lambda *_: self.relight())
        self.connect("close-request", self.on_close)
        self.connect("realize", lambda *_: self.get_surface().connect("layout", self.on_layout))

        self.css = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), self.css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        self.theme()
        self.watch = Gio.File.new_for_path(str(palette.PATH)).monitor_file(Gio.FileMonitorFlags.WATCH_MOVES, None)
        self.watch.connect("changed", lambda *_: self.theme())

        self.set_drafting(True)
        self.snapshot()
        GLib.timeout_add(500, self.tick)
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, self.on_term)
        self.view.grab_focus()
        if notice:
            self.say(f"{notice}\n{HINT}", 60)

    def build_arrive(self):
        """Under the cursor until the first key: what he told himself last time, and a small ask."""
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        if self.notes.next:
            box.append(Gtk.Label(label="Last time you said", xalign=0, css_classes=["foot"]))
            box.append(Gtk.Label(label=self.notes.next, xalign=0, wrap=True, css_classes=["note"]))
        small = "Just ten minutes."
        if self.notes.sky:
            small += f"  You left off under {self.notes.sky}."
        box.append(Gtk.Label(label=small, xalign=0, wrap=True, css_classes=["foot"]))
        self.arrive = Gtk.Revealer(child=Adw.Clamp(maximum_size=COLUMN, tightening_threshold=COLUMN, child=box),
                                   reveal_child=True, transition_type=Gtk.RevealerTransitionType.CROSSFADE,
                                   transition_duration=500, can_target=False, valign=Gtk.Align.START)
        return self.arrive

    def build_leave(self):
        self.night = Gtk.DrawingArea(content_height=170)
        self.night.set_draw_func(self.draw_night)
        self.tally = Gtk.Label(css_classes=["foot"], margin_bottom=26)
        self.next = Gtk.Entry(placeholder_text="a line to find here tomorrow, or nothing")
        self.name_ask = Gtk.Label(label="Name tonight's constellation", xalign=0, css_classes=["ask"], margin_top=14)
        self.name = Gtk.Entry(placeholder_text="if it looks like something")
        self.next.connect("activate", lambda *_: self.name.grab_focus() if self.name.get_visible() else self.close())
        self.name.connect("activate", lambda *_: self.close())
        back, done = Gtk.Button(label="Keep writing"), Gtk.Button(label="Done")
        back.connect("clicked", lambda *_: self.stay())
        done.connect("clicked", lambda *_: self.close())
        row = Gtk.Box(spacing=12, halign=Gtk.Align.END, margin_top=22)
        row.append(back)
        row.append(done)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, valign=Gtk.Align.CENTER, vexpand=True)
        for w in (self.night, self.tally, Gtk.Label(label="What comes next?", xalign=0, css_classes=["ask"]),
                  self.next, self.name_ask, self.name, row):
            box.append(w)
        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self.on_leave_key)
        box.add_controller(keys)
        return Adw.Clamp(maximum_size=COLUMN, tightening_threshold=COLUMN, child=box)

    # ── look ─────────────────────────────────────────────────────────
    def theme(self):
        p = self.palette = palette.load()
        self.css.load_from_string(BASE_CSS + palette.css(p))
        light = Gdk.RGBA()
        if not light.parse(p.get("LIGHT", "")):
            light = self.view.get_color()
        self.lit.set_property("foreground-rgba", light)
        near = light.copy()
        near.alpha = 0.68
        self.near.set_property("foreground-rgba", near)
        self.sky.queue_draw()
        self.night.queue_draw()

    def colour(self, name):
        c = Gdk.RGBA()
        return c if c.parse(self.palette.get(name, "")) else self.view.get_color()

    def draw_foot_sky(self, _area, cr, width, height):
        """The latest stars, and the next one brightening."""
        out = self.stars.out[-(SKY_WIDTH // SKY_STEP - 1):]
        x0 = (width - SKY_STEP * len(out)) / 2
        self.draw_stars(cr, out, x0, height)
        c = self.colour("LIGHT")
        cr.set_source_rgba(c.red, c.green, c.blue, 0.15 + 0.6 * self.clock.progress)
        cr.arc(x0 + SKY_STEP * len(out), height / 2, 1 + 1.2 * self.clock.progress, 0, math.tau)
        cr.fill()

    def draw_night(self, _area, cr, width, height):
        """The whole sitting's sky, as large as fits."""
        out = self.stars.out
        if out:
            scale = min(2.4, width / (SKY_STEP * len(out)))
            cr.scale(scale, scale)
            self.draw_stars(cr, out, (width / scale - SKY_STEP * (len(out) - 1)) / 2, height / scale)

    def draw_stars(self, cr, out, x0, height):
        """Stars joined in the order they came out."""
        spots = [(x0 + i * SKY_STEP, 8 + y * (height - 16)) for i, (_, _, y) in enumerate(out)]
        link = self.colour("HAZE")
        cr.set_source_rgba(link.red, link.green, link.blue, 0.4)
        cr.set_line_width(1)
        for x, y in spots:
            cr.line_to(x, y)
        cr.stroke()
        for (x, y), (_, colour, _) in zip(spots, out, strict=True):
            c = self.colour(colour)
            for radius, alpha in ((6.5, 0.16), (2.8, 1)):
                cr.set_source_rgba(c.red, c.green, c.blue, alpha)
                cr.arc(x, y, radius, 0, math.tau)
                cr.fill()

    def on_layout(self, _surface, _width, height):
        GLib.idle_add(self.fit, height)

    def fit(self, height):
        self.view.set_top_margin(int(height * EYE_LINE))
        self.view.set_bottom_margin(int(height * (1 - EYE_LINE)))
        self.arrive.set_margin_top(int(height * EYE_LINE) + 64)
        self.follow()

    def follow(self):
        self.view.scroll_to_mark(self.buf.get_insert(), 0, True, 0, EYE_LINE)

    def line_text(self, n):
        ok, start = self.buf.get_iter_at_line(n)
        if not ok:
            return None
        end = start.copy()
        if not end.ends_line():
            end.forward_to_line_end()
        return self.buf.get_text(start, end, False)

    def relight(self):
        start, end = self.buf.get_bounds()
        self.buf.remove_tag(self.near, start, end)
        self.buf.remove_tag(self.lit, start, end)
        if self.drafting:
            at = self.buf.get_iter_at_mark(self.buf.get_insert()).get_line()
            first, last = stanza(self.line_text, at)
            for tag, a, b in ((self.near, first, last), (self.lit, at, at)):
                a, b = self.buf.get_iter_at_line(a)[1], self.buf.get_iter_at_line(b)[1]
                if not b.ends_line():
                    b.forward_to_line_end()
                self.buf.apply_tag(tag, a, b)
            GLib.idle_add(self.follow)

    def say(self, text, seconds=LINE_SECONDS):
        self.line.set_text(text)
        self.message_until = time.monotonic() + seconds

    def set_drafting(self, on):
        self.drafting = self.locked = on
        self.buf.set_enable_undo(not on)
        (self.view.add_css_class if on else self.view.remove_css_class)("draft")
        self.left.set_text("drafting" if on else "revising")
        self.relight()

    # ── typing ───────────────────────────────────────────────────────
    def on_key(self, _c, keyval, _code, mods):
        key = Gdk.keyval_to_lower(keyval)
        if mods & Gdk.ModifierType.CONTROL_MASK:
            if key == Gdk.KEY_e:
                self.set_drafting(not self.drafting)
            elif key == Gdk.KEY_t:
                self.sound.on = not self.sound.on
                self.say("sound on" if self.sound.on else "sound off", 3)
            elif key == Gdk.KEY_q:
                self.close()
            elif key == Gdk.KEY_g:
                self.say(self.sparks.strike(), SPARK_SECONDS)
            elif key == Gdk.KEY_o:
                self.export()
            elif key == Gdk.KEY_s:
                self.save()
            elif self.locked and key in (Gdk.KEY_x, Gdk.KEY_z, Gdk.KEY_BackSpace, Gdk.KEY_Delete):
                self.sound.play("blocked")
            else:
                return False
            return True
        if self.locked and key in (Gdk.KEY_BackSpace, Gdk.KEY_Delete, Gdk.KEY_KP_Delete):
            self.sound.play("blocked")
            return True
        return False

    def on_delete(self, buf, _start, end):
        # Also catches what never comes as a key: typing over a selection, touch keyboards.
        if self.locked:
            # A selection left standing would go at the first backspace after ctrl+e.
            buf.place_cursor(end)
            GObject.signal_stop_emission_by_name(buf, "delete-range")

    def on_insert(self, _buf, _at, text, _length):
        self.sound.typed(text)

    def on_changed(self, _buf):
        if self.loading:
            return
        now = time.monotonic()
        if self.clock.last_key is None:
            self.arrive.set_reveal_child(False)
            if not self.message_until:
                self.message_until = now  # the hint has done its job
        self.clock.key(now)
        self.changed_at = now
        self.dirty_since = self.dirty_since or now
        self.relight()

    # ── time ─────────────────────────────────────────────────────────
    def tick(self):
        now = time.monotonic()
        if self.leaving:
            self.clock.skip(now)
        for event in self.clock.tick(now):
            if event == "half":
                self.sound.half()
            else:
                self.rise()
        self.bar.set_fraction(self.clock.progress)
        self.sky.queue_draw()
        if self.message_until and now >= self.message_until:
            self.line.set_text("")
            self.message_until = 0
        if self.dirty_since:
            if now - self.changed_at >= SAVE_AFTER or now - self.dirty_since >= SAVE_AT_LEAST:
                self.save()
        else:
            self.pull()
        return True

    def rise(self):
        name, line = self.stars.rise()
        count = len(self.stars.out)
        self.sound.star(count)
        text = f"{name}. {line}"
        if count % STRETCH_EVERY == 0:
            text += f"\n{round(self.clock.elapsed / 60)} minutes. Stand up, drink some water."
        self.say(text)
        self.snapshot()

    # ── the file ─────────────────────────────────────────────────────
    def text(self):
        return self.buf.get_text(*self.buf.get_bounds(), False)

    def words(self):
        new = len(self.text().split()) - self.start_words
        self.right.set_text(f"{new:+,} words" if new else "")

    def save(self):
        try:
            kept = self.draft.save(self.text())
        except OSError as e:
            self.save_failed = True
            self.dirty_since = self.changed_at = time.monotonic()  # tick tries again
            self.say(f"Not saved: {e.strerror}. Your words are still here; trying again.", 60)
            self.snapshot()
            return False
        self.leave_anyway = False
        if self.save_failed:
            self.save_failed = False
            self.say("Saved.", 4)
        self.dirty_since = None
        self.words()
        if kept:
            self.say(f"The file had changed elsewhere. That version is kept as {kept.name}.", 60)
        return True

    def pull(self):
        """Nothing unsaved here: take up what the other machine wrote."""
        try:
            if self.draft.changed_elsewhere() is None:
                return
            text = self.draft.reload()
        except (OSError, UnicodeDecodeError):
            return
        locked, self.locked = self.locked, False
        audible, self.sound.on = self.sound.on, False
        self.loading = True
        self.buf.set_text(text)
        self.buf.place_cursor(self.buf.get_end_iter())
        self.loading = False
        self.locked, self.sound.on = locked, audible
        self.relight()
        self.start_words = len(text.split())
        self.words()
        self.say("Picked up changes from the other machine.", 6)

    def snapshot(self):
        try:
            self.draft.snapshot(self.text())
        except OSError:
            pass

    def export(self):
        try:
            path = odt.export(self.folder, self.draft.path.stem, self.text())
        except OSError as e:
            self.say(f"Couldn't export: {e.strerror}.")
        else:
            self.say(f"Exported to {path.parent.name}/{path.name}, ready for LibreOffice.")

    # ── leaving ──────────────────────────────────────────────────────
    def on_leave_key(self, _c, keyval, _code, mods):
        if keyval == Gdk.KEY_Escape:
            self.stay()
        elif mods & Gdk.ModifierType.CONTROL_MASK and Gdk.keyval_to_lower(keyval) == Gdk.KEY_q:
            self.close()
        else:
            return False
        return True

    def ask(self):
        self.leaving = True
        new = len(self.text().split()) - self.start_words
        minutes = round(self.clock.elapsed / 60)
        did = [f"{n:,} {what}{'' if n == 1 else 's'}" for n, what in (
            (max(new, 0), "new word"), (minutes, "minute"), (len(self.stars.out), "star")) if n]
        self.tally.set_text(",  ".join(did) or "You showed up.")
        self.night.set_visible(bool(self.stars.out))
        for w in (self.name_ask, self.name):
            w.set_visible(len(self.stars.out) >= NAMED_FROM)
        self.line.set_text("")
        self.foot.set_opacity(0)
        self.bar.set_opacity(0)
        self.stack.set_visible_child_name("leave")
        self.next.grab_focus()
        self.next.set_position(-1)  # focusing selects it all, and the next key would replace it

    def stay(self):
        self.leaving = self.leave_anyway = False
        self.foot.set_opacity(1)
        self.bar.set_opacity(1)
        self.stack.set_visible_child_name("page")
        self.view.grab_focus()

    def keep_notes(self):
        if not self.leaving:
            return True
        try:
            self.notes.leave(self.next.get_text(), self.name.get_text(), self.stars.out, date.today())
        except OSError:
            return False
        return True

    def on_close(self, _w):
        if self.clock.last_key is not None and not self.leaving:
            self.save()
            self.ask()
            return True
        leave = self.leave_anyway
        saved = self.save()
        if (self.keep_notes() and saved) or leave:
            self.snapshot()
            return False
        self.leave_anyway = True
        self.say("Couldn't save. Ctrl+Q again leaves anyway.", 60)
        return True

    def on_term(self):
        self.save()
        self.keep_notes()
        self.snapshot()
        self.get_application().quit()
        return False


def run(draft, folder, notice=""):
    app = Gtk.Application(application_id="io.github.sw_philip.vespr")

    ours = []

    def activate(app):
        ours.append(True)
        win = app.get_active_window()
        if not win:
            win = Window(app, draft, folder, notice)
            win.fullscreen()
        win.present()
    app.connect("activate", activate)
    code = app.run(None)
    if not (ours or code):
        print("vespr is already open; leave that page first to open another")
    return code
