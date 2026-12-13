"""hrzn-welcome: a tour that teaches the desktop by having you do each thing.

A layer-shell surface on the overlay layer, not a window, so the lessons' own
window moves, closes and workspace switches can't touch it.
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, GLib, Gtk
from gi.repository import Gtk4LayerShell as LS

from . import backend, catalog, marker
from .app import CSS_PATH, RowView, label
from .lessons import LESSONS, Lesson
from .niri_events import State, Stream

TICK_MS = 900


class Card(Gtk.ApplicationWindow):
    def __init__(self, app: Gtk.Application):
        super().__init__(application=app, title="Welcome to hrzn")
        LS.init_for_window(self)
        LS.set_namespace(self, "hrzn-welcome")
        LS.set_layer(self, LS.Layer.OVERLAY)
        LS.set_anchor(self, LS.Edge.BOTTOM, True)
        LS.set_margin(self, LS.Edge.BOTTOM, 48)
        LS.set_keyboard_mode(self, LS.KeyboardMode.ON_DEMAND)
        self.add_css_class("welcome")
        self.set_default_size(560, -1)

        self.provider = Gtk.CssProvider()
        self._load_css()
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), self.provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        self.index = -1
        self.live = True  # the event stream is up; False shows Next on every card
        self.ticking = False
        self.next_button: Gtk.Button | None = None
        self.lesson_buttons: Gtk.Box | None = None
        self.tick: Gtk.Label | None = None
        self.views: list[RowView] = []

        self.stack = Gtk.Stack(transition_type=Gtk.StackTransitionType.SLIDE_LEFT, transition_duration=250)
        self.set_child(self.stack)
        self._show(self._welcome_page())
        self.connect("close-request", self._closing)

        self.stream = Stream(on_event=self._event, on_end=self._ended,
                             post=lambda f: GLib.idle_add(lambda: f() and False))
        self.stream.start()

    # RowView host
    def noted(self, row, _before, _value) -> None:
        if row.title == "Theme":
            self._load_css()  # drmis has rewritten the stylesheet

    def refresh(self) -> None:
        for v in self.views:
            v.refresh()

    def _load_css(self) -> None:
        try:
            self.provider.load_from_path(str(CSS_PATH))
        except GLib.Error:
            pass

    def _show(self, page: Gtk.Widget) -> None:
        self.stack.add_child(page)
        self.stack.set_visible_child(page)

    def _buttons(self, *buttons: Gtk.Button) -> Gtk.Box:
        box = Gtk.Box(spacing=10, halign=Gtk.Align.END)
        for b in buttons:
            box.append(b)
        return box

    def _button(self, text: str, on_click, suggested: bool = False) -> Gtk.Button:
        b = Gtk.Button(label=text)
        if suggested:
            b.add_css_class("suggested")
        b.connect("clicked", lambda _b: on_click())
        return b

    def _welcome_page(self) -> Gtk.Widget:
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
        variant = "HRZN_LOGO_LIGHT" if backend.theme_is_light() else "HRZN_LOGO_DARK"
        logo = Path(os.environ.get(variant, ""))
        if logo.is_file():
            pic = Gtk.Picture.new_for_filename(str(logo))
            pic.set_size_request(120, 120)
            pic.set_halign(Gtk.Align.CENTER)
            page.append(pic)
        page.append(label("Welcome to hrzn", "welcome-title"))
        page.append(label("A few minutes of trying things, then a few choices. Each step waits until "
                          "you've done it.", "row-help"))
        page.append(self._buttons(self._button("Not now", self.close),
                                  self._button("Start", self._next, suggested=True)))
        return page

    def _lesson_page(self, n: int, lesson: Lesson) -> Gtk.Widget:
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        head = Gtk.Box(spacing=12)
        head.append(label(f"{n} of {len(LESSONS)}", "welcome-step"))
        self.tick = label("✓", "welcome-tick", wrap=False)
        self.tick.set_visible(False)
        self.tick.set_hexpand(True)
        self.tick.set_halign(Gtk.Align.END)
        head.append(self.tick)
        page.append(head)
        page.append(label(lesson.title, "welcome-title"))
        page.append(label(lesson.help, "row-help"))
        keys = label(lesson.combo, "keycap", wrap=False)
        keys.set_halign(Gtk.Align.START)
        page.append(keys)

        self.next_button = self._button("Next", self._next, suggested=True)
        if lesson.action:
            buttons = [self._button("Show me", lambda: backend.start(*lesson.action)), self.next_button]
        else:
            self.next_button.set_visible(not self.live)
            buttons = [self._button("Skip", self._next), self.next_button]
        self.lesson_buttons = self._buttons(*buttons)
        page.append(self.lesson_buttons)
        return page

    def _setup_page(self) -> Gtk.Widget:
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        page.append(label("A few choices", "welcome-title"))
        for row in catalog.setup_rows(catalog.capabilities()):
            view = RowView(self, row)
            self.views.append(view)
            page.append(view.widget)
            view.refresh()
        page.append(label("You can take this tour again from Settings → Start here.", "row-lasts"))
        page.append(self._buttons(self._button("Finish", self.close, suggested=True)))
        return page

    def _next(self) -> None:
        self.ticking = False
        self.index += 1
        if self.index < len(LESSONS):
            LS.set_keyboard_mode(self, LS.KeyboardMode.NONE)  # focus stays on what you're practising
            self._show(self._lesson_page(self.index + 1, LESSONS[self.index]))
            return
        self.next_button = self.tick = self.lesson_buttons = None
        LS.set_anchor(self, LS.Edge.BOTTOM, False)  # unanchored layer surfaces sit centred
        LS.set_keyboard_mode(self, LS.KeyboardMode.ON_DEMAND)
        self.add_css_class("setup")
        self.set_default_size(720, -1)
        self._show(self._setup_page())

    def _event(self, event: dict, before: State, after: State) -> None:
        if self.ticking or not 0 <= self.index < len(LESSONS):
            return
        lesson = LESSONS[self.index]
        if lesson.done and lesson.done(event, before, after):
            self.ticking = True
            self.tick.set_visible(True)
            self.lesson_buttons.set_sensitive(False)  # a click during the tick would advance twice
            i = self.index
            GLib.timeout_add(TICK_MS, lambda: (self.index == i and self._next()) or GLib.SOURCE_REMOVE)

    def _ended(self) -> None:
        self.live = False
        if self.next_button is not None:
            self.next_button.set_visible(True)

    def _closing(self, _win) -> bool:
        marker.mark()
        self.stream.stop()
        return False


class WelcomeApp(Gtk.Application):
    """One card: a second hrzn-welcome brings the running one forward."""

    def __init__(self):
        super().__init__(application_id="dev.prepko.hrzn-welcome")

    def do_activate(self) -> None:
        (self.get_active_window() or Card(self)).present()


def main() -> int:
    return WelcomeApp().run(sys.argv)


if __name__ == "__main__":
    sys.exit(main())
