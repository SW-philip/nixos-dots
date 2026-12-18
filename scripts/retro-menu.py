#!/usr/bin/env python3
"""retro-menu: retro's start screen, Pegasus or Jellyfin (hosts/retro/kiosk.nix).

Driven by the keyboard (GTK's own focus) or any gamepad read straight from evdev.
Holding the pad's home button (PS) ends whatever app is running and comes back here.
"""
import os
import signal
import subprocess
import time

import evdev
import gi
from evdev import ecodes as e

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, GLib, Gtk

APPS = [
    ("Pegasus", "Games, streamed from desktop", os.environ["RETRO_PEGASUS"]),
    ("Jellyfin", "Movies, shows and live TV", os.environ["RETRO_JELLYFIN"]),
]
# Run after Pegasus ends, whatever ended it: a killed Moonlight never tells Sunshine
# to quit, and Sunshine's prep-cmd undo is what puts desktop's monitors back.
STREAM_QUIT = os.environ["RETRO_STREAM_QUIT"]
HOLD_SECS = 1.0
STICK_THRESHOLD = 0.6
# A failed launch (desktop asleep, Sunshine down) exits this fast with an error.
QUICK_EXIT_SECS = 8
# Swallow the press that ended an app (and its release) so it doesn't land here.
SETTLE_SECS = 0.6


class Menu(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="retro.menu")
        self.tiles = []
        self.child = None
        self.child_name = None
        self.child_started = 0.0
        self.settle_until = 0.0
        self.pads = {}  # path -> (InputDevice, watch id)
        self.stick_side = {}  # path -> -1/0/1, so a held stick moves once
        self.home_timer = None

    def do_activate(self):
        css = Gtk.CssProvider()
        css.load_from_path(os.environ["RETRO_MENU_CSS"])
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        self.win = Gtk.ApplicationWindow(application=self)
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER, spacing=48)
        row = Gtk.Box(spacing=64, halign=Gtk.Align.CENTER)
        for i, (name, blurb, _) in enumerate(APPS):
            box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER, spacing=12)
            box.append(Gtk.Label(label=name, css_classes=["name"]))
            box.append(Gtk.Label(label=blurb, css_classes=["blurb"]))
            tile = Gtk.Button(child=box, css_classes=["tile"])
            tile.connect("clicked", lambda _b, i=i: self.launch(i))
            row.append(tile)
            self.tiles.append(tile)
        self.status = Gtk.Label(css_classes=["status"])
        root.append(row)
        root.append(self.status)
        root.append(Gtk.Label(label="Hold the PS button to come back here", css_classes=["hint"]))
        self.win.set_child(root)
        self.win.present()
        self.tiles[0].grab_focus()

        self.scan_pads()
        GLib.timeout_add_seconds(2, self.scan_pads)

    # ── apps ────────────────────────────────────────────────────────────
    def launch(self, i):
        if self.child or time.monotonic() < self.settle_until:
            return
        name, _, cmd = APPS[i]
        self.status.set_text(f"Starting {name}…")
        self.child = subprocess.Popen([cmd], start_new_session=True)
        self.child_name = name
        self.child_started = time.monotonic()
        GLib.child_watch_add(GLib.PRIORITY_DEFAULT, self.child.pid, self.on_child_exit)

    def on_child_exit(self, _pid, status):
        quick = time.monotonic() - self.child_started < QUICK_EXIT_SECS
        failed = not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0
        name = self.child_name
        self.child = self.child_name = None
        self.settle_until = time.monotonic() + SETTLE_SECS
        if name == "Pegasus":
            subprocess.Popen([STREAM_QUIT], start_new_session=True,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.status.set_text(f"{name} didn't start" if quick and failed else "")
        self.win.present()

    def go_home(self):
        self.home_timer = None
        if self.child:
            try:
                os.killpg(self.child.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        return GLib.SOURCE_REMOVE

    # ── gamepads ────────────────────────────────────────────────────────
    def scan_pads(self):
        for path in evdev.list_devices():
            if path in self.pads:
                continue
            try:
                dev = evdev.InputDevice(path)
            except OSError:
                continue
            if e.BTN_SOUTH not in dev.capabilities().get(e.EV_KEY, []):
                dev.close()
                continue
            watch = GLib.io_add_watch(dev.fd, GLib.PRIORITY_DEFAULT,
                                      GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR,
                                      self.on_pad, path)
            self.pads[path] = (dev, watch)
        return GLib.SOURCE_CONTINUE

    def drop_pad(self, path):
        dev, _ = self.pads.pop(path)
        self.stick_side.pop(path, None)
        try:
            dev.close()
        except OSError:
            pass

    def on_pad(self, _fd, cond, path):
        dev, _ = self.pads[path]
        if cond & (GLib.IOCondition.HUP | GLib.IOCondition.ERR):
            self.drop_pad(path)
            return GLib.SOURCE_REMOVE
        try:
            events = list(dev.read())
        except (BlockingIOError, InterruptedError):
            return GLib.SOURCE_CONTINUE
        except OSError:
            self.drop_pad(path)
            return GLib.SOURCE_REMOVE
        for ev in events:
            self.on_event(dev, path, ev)
        return GLib.SOURCE_CONTINUE

    def on_event(self, dev, path, ev):
        if ev.type == e.EV_KEY and ev.code == e.BTN_MODE:
            if ev.value == 1 and self.home_timer is None:
                self.home_timer = GLib.timeout_add(int(HOLD_SECS * 1000), self.go_home)
            elif ev.value == 0 and self.home_timer is not None:
                GLib.source_remove(self.home_timer)
                self.home_timer = None
            return
        # Everything else belongs to the running app (Moonlight and Jellyfin read the
        # pad themselves), or is the tail of the press that just ended one.
        if self.child or time.monotonic() < self.settle_until:
            return
        if ev.type == e.EV_KEY and ev.value == 1 and ev.code == e.BTN_SOUTH:
            focused = self.win.get_focus()
            if focused in self.tiles:
                focused.emit("clicked")
        elif ev.type == e.EV_ABS and ev.code == e.ABS_HAT0X and ev.value:
            self.move(ev.value)
        elif ev.type == e.EV_ABS and ev.code == e.ABS_X:
            info = dev.absinfo(e.ABS_X)
            mid = (info.max + info.min) / 2
            norm = (ev.value - mid) / ((info.max - info.min) / 2 or 1)
            side = -1 if norm < -STICK_THRESHOLD else 1 if norm > STICK_THRESHOLD else 0
            if side and side != self.stick_side.get(path, 0):
                self.move(side)
            self.stick_side[path] = side

    def move(self, step):
        focused = self.win.get_focus()
        i = self.tiles.index(focused) if focused in self.tiles else 0
        self.tiles[max(0, min(len(self.tiles) - 1, i + step))].grab_focus()


if __name__ == "__main__":
    Menu().run([])
