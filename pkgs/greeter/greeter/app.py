"""GTK4 greeter window — flat, matches the hyprlock lock screen."""
from __future__ import annotations

import subprocess
import time
import sys
from importlib import resources
from pathlib import Path

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, Pango  # noqa: E402

try:
    gi.require_version("Gtk4LayerShell", "1.0")
    from gi.repository import Gtk4LayerShell as LayerShell  # noqa: E402
    _HAVE_LAYER_SHELL = True
except (ValueError, ImportError):
    _HAVE_LAYER_SHELL = False

from .clock import clock_text, date_text
from .colors import css_rgba, hex_to_rgb
from .info import battery_text, weather_text
from .mark import scene_svg
from .palette import Palette
from .sessions import pinned_index
from .snark import pick_snark_line

WEATHER = Path("/run/greeter/weather.json")  # modules/greetd.nix copies it in
_EDGE = 46         # px from the screen's edge to the clock, battery and power buttons
_AUTH_BOTTOM = 76  # px below the user/password/session stack
_SQUEEZED_PX = 700  # a window this short has a keyboard under it
_CLOCK_TICK_S = 10
_WIDGET_SHRINK = 0.8  # fields/chips/power buttons vs the clock, both × field_scale


def _css_rgb(hex_color: str) -> str:
    r, g, b = hex_to_rgb(hex_color)
    return f"rgb({r},{g},{b})"


class GreeterWindow(Gtk.ApplicationWindow):
    def __init__(self, app, palette: Palette, users, sessions, ipc, on_success,
                 scale=1.0, field_scale=None, default_user=None, pins=None, windowed=False,
                 password_hint=""):
        super().__init__(application=app)
        self.pins = pins or {}
        self.windowed = windowed
        self.password_hint = password_hint
        self.palette = palette
        self.users = users or ["user"]
        self.sessions = sessions or [{"id": "niri", "name": "Niri", "exec": "niri-session"}]
        self.ipc = ipc
        self.on_success = on_success
        self.scale = scale if scale and scale > 0 else 1.0
        self.field_scale = field_scale if field_scale and field_scale > 0 else self.scale
        self.user_idx = self.users.index(default_user) if default_user in self.users else 0
        self.session_idx = 0
        self._sync_pin()

        self._apply_css()
        # Layer-shell (all edges, overlay) when the compositor advertises it, which
        # is how sway runs the greeter; plain fullscreen otherwise. Windowed does
        # neither, so sway tiles it and an on-screen keyboard can take its share.
        if windowed:
            pass
        elif _HAVE_LAYER_SHELL and LayerShell.is_supported():
            LayerShell.init_for_window(self)
            LayerShell.set_layer(self, LayerShell.Layer.OVERLAY)
            for edge in ("LEFT", "RIGHT", "TOP", "BOTTOM"):
                LayerShell.set_anchor(self, getattr(LayerShell.Edge, edge), True)
            LayerShell.set_keyboard_mode(self, LayerShell.KeyboardMode.EXCLUSIVE)
        else:
            self.fullscreen()

        self.set_child(self._build())

    def _apply_css(self):
        p = self.palette
        # the greeter compositor has no wp_cursor_shape_v1 and GTK ignores XCURSOR_* env, so name + size
        # the cursor theme explicitly (resolved via the launcher's XCURSOR_PATH).
        settings = Gtk.Settings.get_default()
        if settings is not None:
            settings.set_property("gtk-cursor-aspect-ratio", 0.08)
            settings.set_property("gtk-cursor-theme-name", "posys_cursor_scalable")
            settings.set_property("gtk-cursor-theme-size", round(32 * self.scale))
        s = self.field_scale

        def px(n):
            return round(n * s)

        def wpx(n):
            return round(n * s * _WIDGET_SHRINK)

        shadow = f"0 {wpx(3)}px {wpx(10)}px {css_rgba(p.ground, 0.65)}"

        css = f"""
        .root  {{ background-color: {_css_rgb(p.ground)}; }}
        label  {{ color: {_css_rgb(p.ink)}; }}
        .clock {{ color: {_css_rgb(p.ink)}; font-size: {px(56)}px; font-weight: 600; }}
        .info  {{ color: {_css_rgb(p.ink)}; font-size: {px(24)}px; }}
        .clock, .info {{ text-shadow: 0 0 {px(12)}px {css_rgba(p.ground, 0.6)}; }}
        .field, .chip, .pbtn {{
            background-image: none;
            background-color: {_css_rgb(p.field)};
            color: {_css_rgb(p.field_ink)};
            border: 1px solid {_css_rgb(p.outline)};
            border-radius: {wpx(8)}px;
            box-shadow: {shadow};
        }}
        .field, .chip, .pbtn, .field label, .chip label, .pbtn label {{
            color: {_css_rgb(p.field_ink)};
        }}
        .field {{ min-width: {wpx(300)}px; caret-color: {_css_rgb(p.field_ink)};
                  padding: {wpx(10)}px {wpx(16)}px; font-size: {wpx(20)}px; }}
        .field text, .field text > placeholder {{ color: {_css_rgb(p.field_ink)}; }}
        .field:focus-within {{ outline: none; }}
        .field.fail {{ border-color: {_css_rgb(p.fail)}; }}
        .chip  {{ padding: {wpx(6)}px {wpx(14)}px; font-size: {wpx(16)}px; }}
        .pbtn  {{ min-width: {wpx(40)}px; min-height: {wpx(40)}px; font-size: {wpx(18)}px; }}
        .msg   {{ color: {_css_rgb(p.date)}; font-size: {wpx(15)}px; }}
        .field:disabled {{ opacity: 0.6; }}
        * {{ font-family: "Josefin Sans"; }}
        """
        provider = Gtk.CssProvider()
        provider.load_from_data(css.encode())
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

    def _scene_texture(self, h, *place):
        # Three times as wide as high: with the keyboard up the window is short and wide,
        # and a cover fit must still crop the sides, never the mark.
        src = resources.files("greeter") / "assets" / "horizn-mark.svg"
        out = Path(GLib.get_user_runtime_dir()) / "greeter-horizn-scene.svg"
        out.write_text(scene_svg(src.read_text(), self.palette, h * 3, h, *place))
        return Gdk.Texture.new_for_pixbuf(GdkPixbuf.Pixbuf.new_from_file(str(out)))

    def _scene(self) -> Gtk.Widget:
        """The horizn picture; a flat ground if it can't be drawn."""
        try:
            full = self._scene_texture(1824 if self.windowed or self.scale > 1 else 1080)
            squeezed = self._scene_texture(1080, 0.50, 0.32) if self.windowed else full
        except (OSError, GLib.Error) as e:
            print(f"greeter: no horizn scene ({e})", file=sys.stderr)
            return Gtk.Box(hexpand=True, vexpand=True)
        scene = Gtk.Picture.new_for_paintable(full)
        scene.set_can_shrink(True)
        scene.set_content_fit(Gtk.ContentFit.COVER)
        if self.windowed:
            def fit(_surface, _w, h):
                scene.set_paintable(squeezed if h < _SQUEEZED_PX else full)
            self.connect("realize", lambda _w: self.get_surface().connect("layout", fit))
        return scene

    def _build(self):
        s = self.field_scale
        edge = round(_EDGE * s)

        def label(css):
            lbl = Gtk.Label(xalign=0)
            lbl.add_css_class(css)
            return lbl

        info = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=round(4 * s))
        info.set_halign(Gtk.Align.START)
        info.set_valign(Gtk.Align.END)
        info.set_margin_start(edge)
        info.set_margin_bottom(edge)
        self.clock_lbl, self.date_lbl, self.weather_lbl = label("clock"), label("info"), label("info")
        for lbl in (self.clock_lbl, self.date_lbl, self.weather_lbl):
            info.append(lbl)

        self.battery_lbl = label("info")
        self.battery_lbl.set_halign(Gtk.Align.END)
        self.battery_lbl.set_valign(Gtk.Align.START)
        self.battery_lbl.set_margin_end(edge)
        self.battery_lbl.set_margin_top(edge)
        self.tick_clock()

        auth = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=round(14 * s))
        auth.set_halign(Gtk.Align.CENTER)
        auth.set_valign(Gtk.Align.END)
        auth.set_margin_bottom(round((_EDGE if self.windowed else _AUTH_BOTTOM) * s))

        self.user_btn = Gtk.Button(label=f"{self.users[self.user_idx]}  ▾")
        self.user_btn.add_css_class("chip")
        self.user_btn.set_halign(Gtk.Align.CENTER)
        self.user_btn.connect("clicked", self._cycle_user)
        self.user_btn.set_visible(len(self.users) > 1)
        auth.append(self.user_btn)

        self.pw = Gtk.PasswordEntry()
        self.pw.set_show_peek_icon(False)
        self.pw.set_alignment(0.5)
        if self.password_hint:
            self.pw.set_property("placeholder-text", self.password_hint)
        self.pw.add_css_class("field")
        self.pw.set_halign(Gtk.Align.CENTER)
        self.pw.connect("activate", self._submit)
        self.pw.connect("changed", lambda _e: self.status.set_visible(False))

        # failure line sits inside the field, over the (now empty) entry. It fills the
        # field so a long PAM message wraps at its edges instead of running past them.
        self.status = Gtk.Label(label="")
        self.status.add_css_class("msg")
        self.status.set_justify(Gtk.Justification.CENTER)
        self.status.set_wrap(True)
        self.status.set_lines(2)
        self.status.set_ellipsize(Pango.EllipsizeMode.END)
        self.status.set_margin_start(round(8 * s))
        self.status.set_margin_end(round(8 * s))
        self.status.set_can_target(False)
        self.status.set_visible(False)
        field_box = Gtk.Overlay()
        field_box.set_halign(Gtk.Align.CENTER)
        field_box.set_child(self.pw)
        field_box.add_overlay(self.status)
        auth.append(field_box)

        self.session_btn = Gtk.Button(label=f"{self.sessions[self.session_idx]['name']}  ▾")
        self.session_btn.add_css_class("chip")
        self.session_btn.set_halign(Gtk.Align.CENTER)
        self.session_btn.connect("clicked", self._cycle_session)
        self.session_btn.set_visible(len(self.sessions) > 1)
        auth.append(self.session_btn)
        self._sync_pin()

        overlay = Gtk.Overlay()
        overlay.add_css_class("root")
        overlay.set_child(self._scene())
        for layer in (info, self.battery_lbl, auth):
            overlay.add_overlay(layer)

        power = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=round(10 * s))
        power.set_halign(Gtk.Align.END)
        power.set_valign(Gtk.Align.END)
        power.set_margin_end(edge)
        power.set_margin_bottom(edge)
        for label, cmd in (("⏻", ["systemctl", "poweroff"]),
                           ("⟳", ["systemctl", "reboot"])):
            b = Gtk.Button(label=label)
            b.add_css_class("pbtn")
            b.connect("clicked", lambda _w, c=cmd: subprocess.Popen(c))
            power.append(b)
        overlay.add_overlay(power)
        return overlay

    def tick_clock(self):
        self.clock_lbl.set_label(clock_text())
        self.date_lbl.set_label(date_text())
        for lbl, text in ((self.weather_lbl, weather_text(WEATHER)), (self.battery_lbl, battery_text())):
            lbl.set_label(text)
            lbl.set_visible(bool(text))
        return GLib.SOURCE_CONTINUE

    def _sync_pin(self):
        """Lock the session to the selected user's pin; refuse, not just default."""
        idx = pinned_index(self.sessions, self.pins, self.users[self.user_idx])
        if idx is not None:
            self.session_idx = idx
        btn = getattr(self, "session_btn", None)
        if btn is not None:
            btn.set_label(f"{self.sessions[self.session_idx]['name']}  ▾")
            btn.set_sensitive(idx is None)

    def _cycle_user(self, _btn):
        self.user_idx = (self.user_idx + 1) % len(self.users)
        self.user_btn.set_label(f"{self.users[self.user_idx]}  ▾")
        self._sync_pin()
        self.pw.remove_css_class("fail")
        try:
            self.ipc.cancel_session()
        except Exception:  # noqa: BLE001
            pass

    def _cycle_session(self, _btn):
        self.session_idx = (self.session_idx + 1) % len(self.sessions)
        self.session_btn.set_label(f"{self.sessions[self.session_idx]['name']}  ▾")
        self.pw.remove_css_class("fail")

    def _fail(self, msg):
        self.pw.set_text("")
        self.status.set_label(msg)
        self.status.set_visible(True)
        self.pw.add_css_class("fail")
        self.pw.grab_focus()

    def _show_info(self, msg):
        """Show a PAM message now: _submit blocks the main loop until PAM moves on."""
        self.pw.set_property("placeholder-text", "")
        self.pw.set_text("")
        self.status.set_label(msg)
        self.status.set_visible(True)
        ctx = GLib.MainContext.default()
        until = time.monotonic() + 0.1
        while time.monotonic() < until:
            ctx.iteration(False)
            time.sleep(0.005)

    def _submit(self, _entry):
        self.pw.remove_css_class("fail")
        username = self.users[self.user_idx]
        password = self.pw.get_text()
        try:
            resp = self.ipc.create_session(username)
            while resp.get("type") == "auth_message":
                amt = resp.get("auth_message_type")
                if amt in ("info", "error") and resp.get("auth_message"):
                    self._show_info(resp["auth_message"])
                answer = password if amt == "secret" else (
                    None if amt in ("info", "error") else password)
                resp = self.ipc.post_response(answer)
            if resp.get("type") == "success":
                self._sync_pin()
                session = self.sessions[self.session_idx]
                cmd = session["exec"].split() or ["niri-session"]
                start = self.ipc.start_session(cmd)
                if start.get("type") == "error":
                    self._fail(start.get("description", "Session failed to start"))
                    return
                self.on_success()
                return
            self.ipc.cancel_session()
            self._fail(pick_snark_line())
        except Exception as e:  # noqa: BLE001
            self._fail(str(e))


class GreeterApp(Gtk.Application):
    def __init__(self, palette, users, sessions, ipc, scale=1.0, field_scale=None,
                 default_user=None, pins=None, windowed=False, password_hint=""):
        super().__init__(application_id="dev.prepko.greeter")
        self._pins = pins
        self._windowed = windowed
        self._password_hint = password_hint
        self._args = (palette, users, sessions, ipc)
        self._scale = scale
        self._field_scale = field_scale
        self._default_user = default_user

    def do_activate(self):
        win = GreeterWindow(self, *self._args, on_success=self.quit,
                            scale=self._scale, field_scale=self._field_scale,
                            default_user=self._default_user, pins=self._pins,
                            windowed=self._windowed, password_hint=self._password_hint)
        win.present()
        GLib.timeout_add_seconds(_CLOCK_TICK_S, win.tick_clock)

        def _focus_once():
            win.pw.grab_focus()
            # run once; returning True would re-select the entry every idle tick,
            # clobbering all but the last typed char.
            return GLib.SOURCE_REMOVE

        GLib.idle_add(_focus_once)
