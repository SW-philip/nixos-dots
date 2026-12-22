from __future__ import annotations
import time

import gi
gi.require_version("Gtk", "4.0")
from gi.repository import GLib, Gtk

from uniremote.widgets import icon_button, dpad, button_row

TILES = (("play", "Play"), ("watch", "Watch"), ("desktop", "Desktop"))
POINTER_GAIN = 2.0
MOVE_INTERVAL_MS = 16
TAP_MAX_TRAVEL = 8  # px; a touch that moves less than this and ends quickly is a click
TAP_MAX_SECS = 0.3
SCROLL_STEP = 24  # px of strip drag per wheel notch


class RetroView(Gtk.Box):
    """The TV's retro box: pick an app, drive the menu with the d-pad, and use the
    touchpad and keyboard for the desktop stream."""

    def __init__(self, config, api_factory, run_async, notify):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=4,
                         margin_top=8, margin_bottom=8, margin_start=10, margin_end=10)
        self.add_css_class("ur-roku")
        self._api_factory = api_factory
        self._run_async = run_async
        self._notify = notify
        self._move = [0.0, 0.0]
        self._move_busy = False
        self._move_timer = 0
        self._drag_travel = 0.0
        self._drag_start = 0.0
        self._last = (0.0, 0.0)
        self._strip_acc = 0.0

        tiles = Gtk.Box(spacing=4, homogeneous=True)
        for app, label in TILES:
            b = Gtk.Button(label=label)
            b.add_css_class("ur-key")
            b.connect("clicked", lambda _b, a=app: self._call("launch", a))
            tiles.append(b)
        self.append(tiles)
        self.append(button_row(
            icon_button("process-stop-symbolic", lambda: self._call("quit"),
                        tooltip="Quit app", css=["circular", "destructive-action"]),
            icon_button("go-previous-symbolic", lambda: self._key("KEY_ESC"), tooltip="Back"),
            icon_button("media-playback-start-symbolic", lambda: self._key("KEY_PLAYPAUSE"),
                        tooltip="Play / Pause"),
        ))
        self.append(dpad(
            on_up=lambda: self._key("KEY_UP"), on_down=lambda: self._key("KEY_DOWN"),
            on_left=lambda: self._key("KEY_LEFT"), on_right=lambda: self._key("KEY_RIGHT"),
            on_ok=lambda: self._key("KEY_ENTER")))

        pad = Gtk.Box(spacing=4, vexpand=True, margin_top=6)
        self._pad = Gtk.Box(hexpand=True, vexpand=True)
        self._pad.add_css_class("ur-pad")
        drag = Gtk.GestureDrag()
        drag.connect("drag-begin", self._on_drag_begin)
        drag.connect("drag-update", self._on_drag_update)
        drag.connect("drag-end", self._on_drag_end)
        self._pad.add_controller(drag)
        wheel = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.VERTICAL)
        wheel.connect("scroll", lambda _c, _dx, dy: self._scroll(round(dy)) or True)
        self._pad.add_controller(wheel)
        strip = Gtk.Box(vexpand=True, width_request=44)
        strip.add_css_class("ur-pad")
        sdrag = Gtk.GestureDrag()
        sdrag.connect("drag-begin", lambda *_: setattr(self, "_strip_acc", 0.0))
        sdrag.connect("drag-update", self._on_strip_update)
        strip.add_controller(sdrag)
        pad.append(self._pad)
        pad.append(strip)
        self.append(pad)

        self.append(button_row(
            icon_button("input-mouse-symbolic", lambda: self._click("l"), tooltip="Left click"),
            icon_button("view-more-symbolic", lambda: self._click("r"), tooltip="Right click"),
            icon_button("edit-clear-symbolic", lambda: self._key("KEY_BACKSPACE"),
                        tooltip="Backspace"),
            icon_button("keyboard-enter-symbolic", lambda: self._key("KEY_ENTER"),
                        tooltip="Enter"),
        ))
        self._entry = Gtk.Entry(placeholder_text="Type on the TV…")
        self._entry.connect("activate", self._on_type)
        self.append(self._entry)

    def set_online(self, online: bool):
        self.set_sensitive(online)

    def _call(self, method: str, *args):
        def done(result):
            if isinstance(result, Exception):
                self._notify(f"Retro: {result}")
        self._run_async(getattr(self._api_factory(), method), *args, callback=done)

    def _key(self, name: str):
        self._call("key", name)

    def _click(self, button: str):
        self._call("click", button)

    def _scroll(self, dy: int):
        if dy:
            self._call("scroll", dy)

    def _on_type(self, entry):
        text = entry.get_text()
        if text:
            self._call("type_text", text)
            entry.set_text("")

    # ── touchpad ────────────────────────────────────────────────────────
    def _on_drag_begin(self, _g, _x, _y):
        self._drag_travel = 0.0
        self._drag_start = time.monotonic()
        self._last = (0.0, 0.0)

    def _on_drag_update(self, _g, ox, oy):
        dx, dy = ox - self._last[0], oy - self._last[1]
        self._last = (ox, oy)
        self._drag_travel += abs(dx) + abs(dy)
        self._move[0] += dx * POINTER_GAIN
        self._move[1] += dy * POINTER_GAIN
        if not self._move_timer:
            self._move_timer = GLib.timeout_add(MOVE_INTERVAL_MS, self._flush_move)

    def _on_drag_end(self, _g, _ox, _oy):
        if (self._drag_travel < TAP_MAX_TRAVEL
                and time.monotonic() - self._drag_start < TAP_MAX_SECS):
            self._click("l")

    def _on_strip_update(self, _g, _ox, oy):
        notches = int((oy - self._strip_acc) / SCROLL_STEP)
        if notches:
            self._strip_acc += notches * SCROLL_STEP
            self._scroll(notches)

    def _flush_move(self):
        dx, dy = round(self._move[0]), round(self._move[1])
        if not (dx or dy):
            self._move_timer = 0
            return GLib.SOURCE_REMOVE
        if self._move_busy:  # one request in flight; deltas keep accumulating
            return GLib.SOURCE_CONTINUE
        self._move[0] -= dx
        self._move[1] -= dy
        self._move_busy = True
        self._run_async(self._api_factory().move, dx, dy, callback=self._move_done)
        return GLib.SOURCE_CONTINUE

    def _move_done(self, _result):
        self._move_busy = False
