from __future__ import annotations
import os
import sys
import threading
from pathlib import Path
import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Gtk, Gio, GLib, Adw, Gdk

import requests
from uniremote import __version__
from uniremote.api import RetroAPI, RokuAPI, SamsungAPI
from uniremote.config import Config
from uniremote.header import Header
from uniremote.icons import IconCache
from uniremote.niri_window import resize_own_window
from uniremote.pinnacle_window import place_own_window
from uniremote.recenter import center_own_window
from uniremote.status import NOT_SET_UP, DeviceStatus, retro_status, roku_status, samsung_status
from uniremote.tablet import cover_detached, cover_path
from uniremote.views.retro import RetroView
from uniremote.views.samsung import SamsungView
from uniremote.views.roku import RokuView
from uniremote.views.channels_pane import PANE_WIDTH, ChannelsPane
from uniremote.preferences import Preferences

APP_ID = "com.prepko.uniremote"
POLL_SECONDS = 5
# The Samsung view stays in the tree but is off: the TV is driven through retro.
SHOW_SAMSUNG = False
config = Config()
_samsung: SamsungAPI | None = None
_retro: RetroAPI | None = None


def retro_api() -> RetroAPI | None:
    """One client per address, so touchpad moves reuse the open socket."""
    global _retro
    if not (config.retro_ip and config.retro_port):
        return None
    if _retro is None or (_retro.ip, _retro.port) != (config.retro_ip, config.retro_port):
        _retro = RetroAPI(config.retro_ip, config.retro_port)
    return _retro


def samsung_api() -> SamsungAPI | None:
    """One client per IP, so key presses reuse the open socket."""
    global _samsung
    if not config.samsung_ip:
        return None
    if _samsung is None or _samsung.ip != config.samsung_ip:
        _samsung = SamsungAPI(config.samsung_ip, config.samsung_token_file)
    return _samsung


# A niri session nested under Pinnacle still has NIRI_SOCKET; trust that first.
ON_PINNACLE = (not os.environ.get("NIRI_SOCKET")
               and os.environ.get("XDG_CURRENT_DESKTOP", "").lower() == "pinnacle")


def run_async(fn, *args, callback=None):
    """Run fn(*args) in a daemon thread; deliver its result (or the raised
    Exception) to callback on the GTK main thread."""
    def worker():
        try:
            result = fn(*args)
        except Exception as e:  # delivered to callback, surfaced as a toast
            result = e
        if callback:
            GLib.idle_add(callback, result)
    threading.Thread(target=worker, daemon=True).start()


class UniremoteApp(Adw.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID)
        self._win = None
        self._css = None
        self._css_watch = None
        for name, handler in (("preferences", self._on_preferences),
                              ("about", self._on_about)):
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", handler)
            self.add_action(action)

    def do_activate(self):
        self._load_theme()
        if self._win is None:
            self._win = MainWindow(application=self)
        self._win.present()

    def _load_theme(self):
        """Palette sheet deployed by drmis; absent (e.g. no drmis yet) means
        stock libadwaita. drmis replaces the file, so watch moves too and
        reload in place -- no restart after `drmis set`."""
        if self._css is not None:
            return
        path = Path(GLib.get_user_config_dir()) / "uniremote" / "style.css"
        self._css = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), self._css,
            Gtk.STYLE_PROVIDER_PRIORITY_USER)
        self._reload_css(path)
        self._css_watch = Gio.File.new_for_path(str(path)).monitor_file(
            Gio.FileMonitorFlags.WATCH_MOVES, None)
        self._css_watch.connect(
            "changed",
            lambda _m, _f, _o, event: event != Gio.FileMonitorEvent.DELETED
            and self._reload_css(path))

    def _reload_css(self, path: Path):
        if path.exists():
            self._css.load_from_path(str(path))

    def notify(self, message: str):
        if self._win is not None:
            self._win.toast(message)

    def _on_preferences(self, *_):
        Preferences(config, run_async, self.notify).present(self._win)

    def _on_about(self, *_):
        Adw.AboutDialog(
            application_name="Uniremote",
            application_icon="tv-symbolic",
            version=__version__,
            developer_name="prepko",
            website="https://github.com/SW-philip/nixos",
            comments="A GTK4 remote for the retro TV box and Roku devices, over the tailnet and LAN.",
        ).present(self._win)


class MainWindow(Adw.ApplicationWindow):
    def __init__(self, **kwargs):
        super().__init__(title="Uniremote",
                         default_width=320, default_height=680, **kwargs)
        notify = self.get_application().notify
        self._poll_seq = 0
        self._applied_seq = 0

        def run_and_poll(fn, *args, callback=None):
            def done(result):
                if callback:
                    callback(result)
                self._poll()
            run_async(fn, *args, callback=done)

        self._icons = IconCache()
        self._base_width = 0
        self._channels = ChannelsPane(
            config, on_launch=lambda app_id: self._roku.launch_app(app_id),
            icon_for=self._icons.get, request_icon=self._request_icon)
        self._roku = RokuView(config, run_and_poll, notify,
                              on_apps=self._channels.set_apps, on_recent=self._channels.refresh)

        self._stack = Adw.ViewStack()
        tabs = []
        self._stack.add_titled(RetroView(config, retro_api, run_async, notify), "retro", "Retro")
        tabs.append(("retro", "RETRO"))
        if SHOW_SAMSUNG:
            self._stack.add_titled(SamsungView(config, samsung_api, run_and_poll, notify),
                                   "samsung", "Samsung")
            tabs.append(("samsung", "SAMSUNG"))
        self._stack.add_titled(self._roku, "roku", "Roku")
        tabs.append(("roku", "ROKU"))

        menu = Gio.Menu()
        menu.append("Preferences", "app.preferences")
        menu.append("About Uniremote", "app.about")
        self._header = Header(self._stack,
                              tabs,
                              menu, self.close,
                              on_channels=self._on_channels_toggled)

        self._toast_overlay = Adw.ToastOverlay()
        self._toast_overlay.set_child(self._stack)
        self._toast_overlay.add_css_class("ur-body")

        remote = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, hexpand=True)
        remote.append(self._header)
        remote.append(self._toast_overlay)
        self._toast_overlay.set_vexpand(True)
        self._pane_revealer = Gtk.Revealer(
            transition_type=Gtk.RevealerTransitionType.SLIDE_LEFT, transition_duration=220,
            reveal_child=False)
        self._pane_revealer.set_child(self._channels)
        root = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        root.append(remote)
        root.append(self._pane_revealer)
        self.set_content(root)

        self._stack.connect("notify::visible-child-name", lambda *_: self._poll())
        self._stack.connect("notify::visible-child-name", self._sync_channels_button)
        self._sync_channels_button()
        self.connect("notify::is-active",
                     lambda *_: self.is_active() and self._poll())
        self._tick_id = GLib.timeout_add_seconds(POLL_SECONDS, self._tick)
        self.connect("close-request", self._on_close_request)
        self.connect("map", lambda *_: self._recenter_soon())
        self._watch_tablet()
        self._poll()

    def _on_close_request(self, *_):
        GLib.source_remove(self._tick_id)
        return False

    def _tick(self):
        if self.is_active():
            self._poll()
        return True

    def _poll(self):
        name = self._stack.get_visible_child_name()
        self._poll_seq += 1
        run_async(self._fetch, name,
                  callback=lambda result, n=name, seq=self._poll_seq: self._on_status(n, result, seq))

    def _fetch(self, name: str) -> DeviceStatus:
        if name == "retro":
            api = retro_api()
            if api is None:
                return DeviceStatus("Retro", NOT_SET_UP, False)
            return retro_status(api)
        if name == "samsung":
            api = samsung_api()
            if api is None:
                return DeviceStatus("Samsung TV", NOT_SET_UP, False)
            if not config.samsung_mac:
                try:
                    mac = api.device_info().get("wifiMac", "")
                except (requests.RequestException, ValueError):
                    mac = ""
                if mac:
                    GLib.idle_add(self._learn_mac, mac)
            return samsung_status(api)
        if not config.roku_ip:
            return DeviceStatus("Roku", NOT_SET_UP, False)
        return roku_status(RokuAPI(config.roku_ip))

    def _learn_mac(self, mac: str):
        config.samsung_mac = mac
        config.save()

    def _on_status(self, name: str, result, seq: int):
        if name != self._stack.get_visible_child_name():
            return  # stale poll from a tab we've left
        if seq < self._applied_seq:
            return  # an older poll finished after a newer one
        self._applied_seq = seq
        if isinstance(result, Exception):
            result = DeviceStatus(name.title(), "", False)
        self._header.set_device(result)
        self._stack.get_child_by_name(name).set_online(result.online)

    def _watch_tablet(self):
        path = cover_path()

        def apply(*_):
            was = self.has_css_class("tablet")
            if cover_detached(path):
                self.add_css_class("tablet")
            else:
                self.remove_css_class("tablet")
            if was != self.has_css_class("tablet"):
                self._recenter_soon()

        self._cover_watch = Gio.File.new_for_path(str(path)).monitor_file(
            Gio.FileMonitorFlags.NONE, None)
        self._cover_watch.connect("changed", apply)
        apply()

    def _recenter_soon(self, width: int | None = None):
        # Let GTK finish resizing for the new CSS before the compositor re-centres.
        if ON_PINNACLE:
            GLib.timeout_add(250, lambda: run_async(place_own_window, width) or False)
        else:
            GLib.timeout_add(250, lambda: run_async(center_own_window, os.getpid()) or False)

    def _sync_channels_button(self, *_):
        self._header.set_channels_available(self._stack.get_visible_child_name() == "roku")

    def _on_channels_toggled(self, active: bool):
        width = None
        if active:
            self._base_width = self.get_width()
            self._pane_revealer.set_reveal_child(True)
            width = self._base_width + PANE_WIDTH
        else:
            self._pane_revealer.set_reveal_child(False)
            width = self._base_width or None
        if ON_PINNACLE:
            self._recenter_soon(width)
            return
        if width:
            run_async(resize_own_window, os.getpid(), width)
        self._recenter_soon()

    def _request_icon(self, app_id: str):
        def fetch():
            if not config.roku_ip:
                return None
            return self._icons.store(app_id, RokuAPI(config.roku_ip).icon(app_id))

        run_async(fetch, callback=lambda result, i=app_id:
                  isinstance(result, Path) and self._channels.icon_ready(i))

    def toast(self, message: str):
        self._toast_overlay.add_toast(Adw.Toast(title=message, timeout=3))


def main():
    app = UniremoteApp()
    sys.exit(app.run(sys.argv))
