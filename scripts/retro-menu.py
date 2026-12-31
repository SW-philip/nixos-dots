#!/usr/bin/env python3
"""retro-menu: a gamepad start screen, on retro (hosts/retro/kiosk.nix) and desktop's tty3 (modules/couch.nix).

Driven by the keyboard (GTK's own focus) or any gamepad read straight from evdev.
Holding the pad's home button (PS) ends whatever app is running and comes back here.
"""
import json
import os
import signal
import subprocess
import time

import evdev
import gi
from evdev import ecodes as e

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk

# (label, blurb, command, streamed from desktop)
with open(os.environ["RETRO_MENU_APPS"]) as f:
    APPS = [(a["name"], a["blurb"], a["command"], a.get("streamed", False)) for a in json.load(f)]
# Run after a stream ends, whatever ended it: a killed Moonlight never tells Sunshine
# to quit, and Sunshine's prep-cmd undo is what puts desktop's monitors back.
STREAM_QUIT = os.environ.get("RETRO_STREAM_QUIT")
# Set when another session shares the seat: pads are read straight from evdev, so
# without this the menu would react to them while a different VT is on screen.
MENU_TTY = os.environ.get("RETRO_MENU_TTY")
ACTIVE_TTY = "/sys/class/tty/tty0/active"
# retro-remote (hosts/retro/remote.nix) forwards the tablet's launch/quit/status here.
CONTROL_SOCK = os.environ.get("RETRO_MENU_SOCK", "/run/retro-remote/menu.sock")
HOLD_SECS = 1.0
STICK_THRESHOLD = 0.6
# A failed launch (desktop asleep, Sunshine down) exits this fast with an error.
QUICK_EXIT_SECS = 8
# Swallow the press that ended an app (and its release) so it doesn't land here.
SETTLE_SECS = 0.6
# Jellyfin and Moonlight catch SIGTERM to quit cleanly; one that hangs keeps playing.
KILL_SECS = 5


def on_screen():
    if not MENU_TTY:
        return True
    with open(ACTIVE_TTY) as f:
        return f.read().strip() == MENU_TTY


class Menu(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="retro.menu")
        self.tiles = []
        self.child = None
        self.child_app = None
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
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        if os.environ.get("RETRO_MENU_FESTIVE"):
            page.append(Gtk.Box(css_classes=["bar"]))
            page.append(Gtk.Box(css_classes=["lights"]))
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER,
                       vexpand=True, spacing=32, css_classes=["menu"])
        page.append(root)
        row = Gtk.Box(spacing=48, halign=Gtk.Align.CENTER)
        for i, (name, blurb, _, _) in enumerate(APPS):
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
        self.win.set_child(page)
        self.win.present()
        self.tiles[0].grab_focus()

        self.scan_pads()
        GLib.timeout_add_seconds(2, self.scan_pads)
        self.service = None
        if self.listen():
            GLib.timeout_add_seconds(5, self.listen)

    # ── remote control ──────────────────────────────────────────────────
    def listen(self):
        # The socket's directory belongs to retro-remote.service, which may start
        # after the menu: keep retrying until it exists.
        if not os.path.isdir(os.path.dirname(CONTROL_SOCK)):
            return GLib.SOURCE_CONTINUE
        try:
            os.unlink(CONTROL_SOCK)
        except FileNotFoundError:
            pass
        self.service = Gio.SocketService()
        self.service.add_address(Gio.UnixSocketAddress.new(CONTROL_SOCK),
                                 Gio.SocketType.STREAM, Gio.SocketProtocol.DEFAULT, None)
        self.service.connect("incoming", self.on_control)
        self.service.start()
        return GLib.SOURCE_REMOVE

    def on_control(self, _svc, conn, _src):
        conn.get_socket().set_timeout(2)
        try:
            line, _ = Gio.DataInputStream.new(conn.get_input_stream()).read_line_utf8(None)
            reply = self.control(line or "")
            conn.get_output_stream().write_all((json.dumps(reply) + "\n").encode(), None)
        except GLib.Error:
            pass
        conn.close(None)
        return True

    def control(self, line):
        verb, _, arg = line.partition(" ")
        if verb == "launch" and arg.isdigit() and int(arg) < len(APPS):
            self.launch(int(arg))
        elif verb == "quit":
            if self.child:
                self.go_home()
        elif verb != "status":
            return {"error": f"unknown request {line!r}"}
        return {"app": self.child_app[0] if self.child_app else None}

    # ── apps ────────────────────────────────────────────────────────────
    def launch(self, i):
        if self.child or time.monotonic() < self.settle_until:
            return
        self.status.set_text("Starting…")
        self.child = subprocess.Popen([APPS[i][2]], start_new_session=True)
        self.child_app = APPS[i]
        self.child_started = time.monotonic()
        GLib.child_watch_add(GLib.PRIORITY_DEFAULT, self.child.pid, self.on_child_exit)

    def on_child_exit(self, pid, status):
        # A helper that outlives the app would keep its sound going under the menu.
        self.signal_group(pid, signal.SIGKILL)
        quick = time.monotonic() - self.child_started < QUICK_EXIT_SECS
        failed = not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0
        name, _, _, streamed = self.child_app
        self.child = self.child_app = None
        self.settle_until = time.monotonic() + SETTLE_SECS
        if streamed:
            quit_cmd = subprocess.Popen([STREAM_QUIT], start_new_session=True,
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            # Reaps it; unwatched, it stays a zombie until the next launch.
            GLib.child_watch_add(GLib.PRIORITY_DEFAULT, quit_cmd.pid, lambda *_: None)
        self.status.set_text(f"Couldn't start {name}" if quick and failed else "")
        self.win.present()

    def go_home(self):
        self.home_timer = None
        if self.child and on_screen():
            self.signal_group(self.child.pid, signal.SIGTERM)
            GLib.timeout_add_seconds(KILL_SECS, self.force_home, self.child)
        return GLib.SOURCE_REMOVE

    def force_home(self, child):
        if self.child is child:
            self.signal_group(child.pid, signal.SIGKILL)
        return GLib.SOURCE_REMOVE

    @staticmethod
    def signal_group(pgid, sig):
        try:
            os.killpg(pgid, sig)
        except ProcessLookupError:
            pass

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
            if ev.value == 1 and on_screen() and self.home_timer is None:
                self.home_timer = GLib.timeout_add(int(HOLD_SECS * 1000), self.go_home)
            elif ev.value == 0 and self.home_timer is not None:
                GLib.source_remove(self.home_timer)
                self.home_timer = None
            return
        # Everything else belongs to the running app (Moonlight and Jellyfin read the
        # pad themselves), or is the tail of the press that just ended one.
        if self.child or time.monotonic() < self.settle_until or not on_screen():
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
