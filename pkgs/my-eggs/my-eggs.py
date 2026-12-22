#!/usr/bin/env python3
"""My Eggs: Kid's editor for the eggclock. Tap an animal to swap it, type to
change what it says, or add a new egg. Everything saves by itself; the lines they wrote
stay in eggclock.py, and ↺ brings an egg's own animal and line back."""
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
import eggclock
from gi.repository import Gdk, Gio, GLib, Gtk
from waybar_palette import Palette

APP_ID = "org.eggclock.MyEggs"
SAVE_MS = 500
LINE_MAX = 120
# No 🥚: the rail reads it as the countdown.
ANIMALS = list(eggclock.NAMES)

CSS = """
window {{ background: {PIT}; color: {LIGHT}; }}
headerbar {{ background: {PIT}; color: {LIGHT}; box-shadow: none; }}
.egg {{ background: {PIT_SURFACE}; border-radius: 18px; padding: 10px; }}
.egg entry {{ background: {PIT_OVERLAY}; color: {LIGHT}; caret-color: {SUN}; font-size: 17px;
              border-radius: 12px; min-height: 48px; padding: 0 14px; }}
button.animal {{ background: {PIT_OVERLAY}; border-radius: 14px; font-size: 34px;
                 min-width: 64px; min-height: 64px; padding: 0; }}
button.animal:hover {{ background: {SUN}; }}
button.back {{ background: {PIT_OVERLAY}; color: {LIGHT}; border-radius: 12px; font-size: 20px;
               min-width: 48px; min-height: 48px; padding: 0; }}
button.add {{ background: {SUN}; color: {PIT}; border-radius: 14px; font-size: 17px;
              font-weight: bold; min-height: 48px; padding: 0 22px; }}
button.back:disabled {{ opacity: 0.3; }}
popover contents {{ background: {PIT_SURFACE}; }}
popover button.animal {{ font-size: 28px; min-width: 54px; min-height: 54px; }}
popover button.animal:disabled {{ opacity: 0.25; }}
"""


class Window(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="My Eggs", default_width=760, default_height=800)
        self.eggs, self.extra = eggclock.load_eggs()
        self.pending = 0

        bar = Gtk.HeaderBar()
        add = Gtk.MenuButton(child=Gtk.Label(label="New egg"))
        add.get_first_child().add_css_class("add")
        add.set_popover(self.picker(None, self.add_egg))
        bar.pack_start(add)
        self.set_titlebar(bar)

        self.list = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin_top=12,
                            margin_bottom=24, margin_start=16, margin_end=16)
        for animal in reversed(self.extra):
            self.list.append(self.extra_row(animal))
        for egg in self.eggs:
            self.list.append(self.egg_row(egg))
        self.scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, child=self.list)
        self.set_child(self.scroll)
        self.connect("close-request", self.on_close)

    # -- saving

    def changed(self):
        if self.pending:
            GLib.source_remove(self.pending)
        self.pending = GLib.timeout_add(SAVE_MS, self.save)

    def save(self):
        self.pending = 0
        eggclock.save_eggs(self.eggs, self.extra)
        return GLib.SOURCE_REMOVE

    def on_close(self, _):
        if self.pending:
            GLib.source_remove(self.pending)
            self.save()
        return False

    # -- picking

    def free(self, animal, egg):
        """Can this animal go on egg (None: an egg of their own)? One egg each, and an
        egg's first animal stays reserved for it so ↺ always works."""
        if animal == egg:
            return True
        return (animal not in self.eggs and animal not in self.extra
                and all(animal != a for a, _ in self.eggs.values()))

    def picker(self, egg, picked):
        pop = Gtk.Popover()
        flow = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, min_children_per_line=7,
                           max_children_per_line=7, homogeneous=True)

        def choose(_, animal):
            pop.popdown()
            picked(animal)

        def fill(_):
            flow.remove_all()
            # what they can have first, what is already in an egg after it
            for animal in sorted(ANIMALS, key=lambda a: not self.free(a, egg)):
                b = Gtk.Button(label=animal, sensitive=self.free(animal, egg))
                b.add_css_class("animal")
                b.connect("clicked", choose, animal)
                flow.append(b)

        pop.connect("show", fill)
        pop.set_child(Gtk.ScrolledWindow(child=flow, hscrollbar_policy=Gtk.PolicyType.NEVER,
                                         min_content_height=380, min_content_width=460))
        return pop

    # -- rows

    def row(self, egg, animal, line, hint, on_animal, on_line, back, on_back):
        box = Gtk.Box(spacing=12)
        box.add_css_class("egg")
        face = Gtk.MenuButton(child=Gtk.Label(label=animal), tooltip_text="Change the animal",
                              valign=Gtk.Align.CENTER)
        face.get_first_child().add_css_class("animal")
        face.set_popover(self.picker(egg, on_animal))
        entry = Gtk.Entry(text=line, hexpand=True, max_length=LINE_MAX, valign=Gtk.Align.CENTER,
                          placeholder_text=hint)
        entry.connect("changed", lambda e: on_line(e.get_text().strip()))
        button = Gtk.Button(label=back[0], tooltip_text=back[1], valign=Gtk.Align.CENTER)
        button.add_css_class("back")
        button.connect("clicked", lambda _: on_back())
        for w in (face, entry, button):
            box.append(w)
        box.face, box.entry, box.back = face, entry, button
        return box

    def egg_row(self, egg):
        def refresh():
            box.back.set_sensitive(self.eggs[egg] != (egg, eggclock.LORE[egg]))
            self.changed()

        def on_animal(animal):
            self.eggs[egg] = (animal, self.eggs[egg][1])
            box.face.get_child().set_label(animal)
            refresh()

        def on_line(line):
            self.eggs[egg] = (self.eggs[egg][0], line or eggclock.LORE[egg])
            refresh()

        def on_back():
            on_animal(egg)
            box.entry.set_text(eggclock.LORE[egg])

        animal, line = self.eggs[egg]
        box = self.row(egg, animal, line, eggclock.LORE[egg], on_animal, on_line,
                       ("↺", "Put this egg back how it was"), on_back)
        box.back.set_sensitive((animal, line) != (egg, eggclock.LORE[egg]))
        return box

    def extra_row(self, animal):
        now = [animal]

        def on_animal(new):
            self.extra = {new if a == now[0] else a: line for a, line in self.extra.items()}
            now[0] = new
            box.face.get_child().set_label(new)
            self.changed()

        def on_line(line):
            self.extra[now[0]] = line
            self.changed()

        def on_back():
            sure = Gtk.Popover()
            sure.set_parent(box.back)
            sure.connect("closed", lambda p: GLib.idle_add(p.unparent))
            button = Gtk.Button(label=f"Take {now[0]} out")
            button.add_css_class("add")
            button.connect("clicked", lambda _: (sure.popdown(), take_out()))
            sure.set_child(button)
            sure.popup()

        def take_out():
            del self.extra[now[0]]
            self.list.remove(box)
            self.changed()

        box = self.row(None, animal, self.extra[animal], "What does it say?", on_animal, on_line,
                       ("✕", "Take this egg out"), on_back)
        return box

    def add_egg(self, animal):
        self.extra[animal] = ""
        box = self.extra_row(animal)
        self.list.prepend(box)
        self.scroll.get_vadjustment().set_value(0)
        box.entry.grab_focus()
        self.changed()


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
