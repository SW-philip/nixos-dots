#!/usr/bin/env python3
"""eggclock-replay: tap the egg, count down, see what hatched. Newest hour first,
back through yesterday, then round again. Nothing here counts as found."""
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
import eggclock
from gi.repository import Gdk, Gio, GLib, Gtk
from waybar_palette import Palette

APP_ID = "org.eggclock.Replay"
BEAT_MS = 900

CSS = """
window {{ background: {PIT}; color: {LIGHT}; }}
.when {{ font-size: 24px; }}
.face {{ font-size: 180px; }}
.name {{ font-size: 44px; font-weight: bold; color: {SUN}; }}
.line {{ font-size: 24px; }}
button.egg {{ background: {PIT_SURFACE}; border-radius: 999px; min-width: 320px; min-height: 320px; }}
button.again, button.done {{ border-radius: 18px; font-size: 24px; min-height: 64px; padding: 0 32px; }}
button.again {{ background: {SUN}; color: {PIT}; font-weight: bold; }}
button.done {{ background: {PIT_OVERLAY}; color: {LIGHT}; }}
@keyframes wobble {{
    0% {{ transform: rotate(0deg); }}
    25% {{ transform: rotate(-12deg); }}
    75% {{ transform: rotate(12deg); }}
    100% {{ transform: rotate(0deg); }}
}}
.wobble .face {{ animation: wobble 450ms linear infinite; }}
"""


class Window(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Replay")
        now = eggclock.current_time()
        state, _ = eggclock.tick(now)
        self.hatches = eggclock.replays(state, now)
        self.today = now.date()
        self.lore = eggclock.load_lore()
        self.index = 0
        self.timer = 0

        self.when = self.label("when")
        self.face = self.label("face")
        self.egg = Gtk.Button(child=self.face, halign=Gtk.Align.CENTER)
        self.egg.add_css_class("egg")
        self.egg.connect("clicked", lambda _: self.pull())
        self.name = self.label("name")
        self.line = self.label("line")

        self.again = Gtk.Button(label="Another one")
        self.again.add_css_class("again")
        self.again.connect("clicked", lambda _: self.another())
        done = Gtk.Button(label="All done")
        done.add_css_class("done")
        done.connect("clicked", lambda _: self.close())
        buttons = Gtk.Box(spacing=16, halign=Gtk.Align.CENTER)
        buttons.append(self.again)
        buttons.append(done)

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=20, valign=Gtk.Align.CENTER)
        for w in (self.when, self.egg, self.name, self.line, buttons):
            box.append(w)
        self.set_child(box)

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", lambda _c, key, *_: key == Gdk.KEY_Escape and (self.close() or True))
        self.add_controller(keys)
        self.connect("close-request", lambda _: self.stop() or False)
        self.fullscreen()
        self.ready()

    def label(self, css):
        label = Gtk.Label(wrap=True, justify=Gtk.Justification.CENTER)
        label.add_css_class(css)
        return label

    def stop(self):
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0

    def ready(self):
        t, _ = self.hatches[self.index]
        day = "Today" if t.date() == self.today else "Yesterday"
        self.when.set_label(f"{day}, {eggclock.when_text(t)}")
        self.face.set_label("🥚")
        self.name.set_label("")
        self.line.set_label("Tap the egg!")
        self.egg.set_sensitive(True)
        self.again.set_visible(False)

    def pull(self):
        if self.timer or self.again.get_visible():
            return
        beats = ["3", "2", "1", "💥"]
        self.egg.add_css_class("wobble")

        def beat():
            if beats:
                self.line.set_label(beats.pop(0))
                return GLib.SOURCE_CONTINUE
            self.timer = 0
            self.reveal()
            return GLib.SOURCE_REMOVE

        beat()
        self.timer = GLib.timeout_add(BEAT_MS, beat)

    def reveal(self):
        _, animal = self.hatches[self.index]
        self.egg.remove_css_class("wobble")
        self.face.set_label(animal)
        if animal == eggclock.GOLDEN:
            self.name.set_label("Golden Egg!")
            self.line.set_label(eggclock.GOLDEN_CRY)
        else:
            self.name.set_label(eggclock.NAMES.get(animal, ""))
            self.line.set_label(self.lore.get(animal) or eggclock.LORE.get(animal, ""))
        self.again.set_visible(True)

    def another(self):
        self.index = (self.index + 1) % len(self.hatches)
        self.ready()


class App(Gtk.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.DEFAULT_FLAGS)

    def do_activate(self):
        win = self.get_active_window()
        if not win:
            try:
                css = CSS.format_map(Palette().get())
            except (OSError, KeyError):
                css = None  # no theme installed: plain GTK
            if css:
                provider = Gtk.CssProvider()
                provider.load_from_string(css)
                Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), provider,
                                                          Gtk.STYLE_PROVIDER_PRIORITY_USER)
            win = Window(self)
        win.present()


if __name__ == "__main__":
    App().run()
