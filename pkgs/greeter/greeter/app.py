"""GTK4 greeter window — flat, matches the hyprlock lock screen."""
from __future__ import annotations

import os
import subprocess
import sys
from importlib import resources
from pathlib import Path

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, GLib, Gtk  # noqa: E402

try:
    gi.require_version("Gtk4LayerShell", "1.0")
    from gi.repository import Gtk4LayerShell as LayerShell  # noqa: E402
    _HAVE_LAYER_SHELL = True
except (ValueError, ImportError):
    _HAVE_LAYER_SHELL = False

from .clock import clock_text, date_text
from .colors import css_rgba, hex_to_rgb
from .mark import tint_svg
from .palette import Palette
from .sessions import pinned_index
from .snark import pick_snark_line

WALLPAPER = "/run/greeter/wallpaper-img"
NIX_MARK_PX = 48.0
_SCRIM_PAD = 20       # px (× field_scale) of band around the mark/clock/date
_AUTH_BLOCK_PX = 180  # rough height of the user+password+session+status stack;
                      # only used to bias the band onto the screen centre — tune
                      # if the band reads high or low
_CLOCK_TICK_S = 10
_WIDGET_SHRINK = 0.8  # fields/chips/power buttons vs the clock band, both × field_scale


def _css_rgb(hex_color: str) -> str:
    r, g, b = hex_to_rgb(hex_color)
    return f"rgb({r},{g},{b})"


class GreeterWindow(Gtk.ApplicationWindow):
    def __init__(self, app, palette: Palette, users, sessions, ipc, on_success,
                 scale=1.0, field_scale=None, default_user=None, pins=None, windowed=False):
        super().__init__(application=app)
        self.pins = pins or {}
        self.windowed = windowed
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
        .clock {{ color: {_css_rgb(p.ink)}; font-size: {px(96)}px; font-weight: 600;
                  text-shadow: 0 0 {px(24)}px {css_rgba(p.ground, 0.9)}, 0 {px(2)}px {px(8)}px {css_rgba(p.ground, 0.95)}; }}
        .date  {{ color: {_css_rgb(p.date)}; font-size: {px(32)}px;
                  text-shadow: 0 0 {px(12)}px {css_rgba(p.ground, 0.95)}; }}
        .scrim {{ padding: {px(_SCRIM_PAD)}px 0; }}
        .scrim image {{ -gtk-icon-shadow: 0 0 {px(10)}px {css_rgba(p.ground, 0.95)}; }}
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

    def _nix_mark_path(self) -> str:
        """The shared nix-flake SVG recoloured to the palette's muted ink
        (HAZE role, self.palette.date), written to the runtime dir. Falls
        back to the untinted asset on any read/write error."""
        src = resources.files("greeter") / "assets" / "nix-flake.svg"
        try:
            svg = tint_svg(src.read_text(), self.palette.date)
            out = Path(GLib.get_user_runtime_dir()) / "greeter-nix-mark.svg"
            out.write_text(svg)
            return str(out)
        except OSError as e:
            print(f"greeter: nix-mark tint failed ({e}); using untinted asset",
                  file=sys.stderr)
            return str(src)

    def _build(self):
        s = self.field_scale

        # ── band layer: mark + clock + date, full-bleed scrim, screen-centred ──
        band = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=round(14 * s))
        band.add_css_class("scrim")
        band.set_halign(Gtk.Align.FILL)      # full-bleed width
        band.set_valign(Gtk.Align.CENTER)    # centred on the screen

        mark = Gtk.Image.new_from_file(self._nix_mark_path())
        mark.set_pixel_size(round(NIX_MARK_PX * self.scale))
        mark.set_halign(Gtk.Align.CENTER)
        band.append(mark)

        self.clock_lbl = Gtk.Label(label=clock_text())
        self.clock_lbl.add_css_class("clock")
        self.clock_lbl.set_halign(Gtk.Align.CENTER)
        band.append(self.clock_lbl)

        self.date_lbl = Gtk.Label(label=date_text())
        self.date_lbl.add_css_class("date")
        self.date_lbl.set_halign(Gtk.Align.CENTER)
        band.append(self.date_lbl)

        # ── auth layer: chips + password + status, just below the band ──
        # valign=center only shifts a widget down by margin_top/2, so clearing
        # the band (half of it below centre) plus the auth block's own height
        # needs the full sum, not half.
        band_h = round(NIX_MARK_PX * self.scale
                       + (14 + 96 + 14 + 32) * s
                       + 2 * _SCRIM_PAD * s)
        auth = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=round(14 * s))
        auth.set_halign(Gtk.Align.CENTER)
        auth.set_valign(Gtk.Align.CENTER)
        # +24*s == 2× the ~12px band→auth gap (valign=CENTER applies half of margin_top)
        auth.set_margin_top(band_h + round(_AUTH_BLOCK_PX * s * _WIDGET_SHRINK) + round(24 * s))

        self.user_btn = Gtk.Button(label=f"{self.users[self.user_idx]}  ▾")
        self.user_btn.add_css_class("chip")
        self.user_btn.set_halign(Gtk.Align.CENTER)
        self.user_btn.connect("clicked", self._cycle_user)
        auth.append(self.user_btn)

        self.pw = Gtk.PasswordEntry()
        self.pw.set_show_peek_icon(False)
        self.pw.set_alignment(0.5)
        self.pw.add_css_class("field")
        self.pw.set_halign(Gtk.Align.CENTER)
        self.pw.connect("activate", self._submit)
        self.pw.connect("changed", lambda _e: self.status.set_visible(False))

        # failure line sits inside the field, over the (now empty) entry
        self.status = Gtk.Label(label="")
        self.status.add_css_class("msg")
        self.status.set_halign(Gtk.Align.CENTER)
        self.status.set_valign(Gtk.Align.CENTER)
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
        auth.append(self.session_btn)
        self._sync_pin()

        # ── overlay: wallpaper (or .root ground) · band · auth · power ──
        overlay = Gtk.Overlay()
        overlay.add_css_class("root")
        if os.path.exists(WALLPAPER):
            paper = Gtk.Picture.new_for_filename(WALLPAPER)
            paper.set_can_shrink(True)
            paper.set_content_fit(Gtk.ContentFit.COVER)
            overlay.set_child(paper)
        else:
            overlay.set_child(Gtk.Box(hexpand=True, vexpand=True))
        if self.windowed:
            # The window can lose half its height to a keyboard, so one centred
            # column: the offsets above assume the whole screen.
            band.remove_css_class("scrim")
            auth.set_margin_top(round(14 * s))
            column = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
            column.set_valign(Gtk.Align.CENTER)
            column.append(band)
            column.append(auth)
            overlay.add_overlay(column)
        else:
            overlay.add_overlay(band)
            overlay.add_overlay(auth)

        power = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=round(10 * s))
        power.set_halign(Gtk.Align.END)
        power.set_valign(Gtk.Align.END)
        power.set_margin_end(round(18 * s))
        power.set_margin_bottom(round(16 * s))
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

    def _submit(self, _entry):
        self.pw.remove_css_class("fail")
        username = self.users[self.user_idx]
        password = self.pw.get_text()
        try:
            resp = self.ipc.create_session(username)
            while resp.get("type") == "auth_message":
                amt = resp.get("auth_message_type")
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
                 default_user=None, pins=None, windowed=False):
        super().__init__(application_id="dev.prepko.greeter")
        self._pins = pins
        self._windowed = windowed
        self._args = (palette, users, sessions, ipc)
        self._scale = scale
        self._field_scale = field_scale
        self._default_user = default_user

    def do_activate(self):
        win = GreeterWindow(self, *self._args, on_success=self.quit,
                            scale=self._scale, field_scale=self._field_scale,
                            default_user=self._default_user, pins=self._pins,
                            windowed=self._windowed)
        win.present()
        GLib.timeout_add_seconds(_CLOCK_TICK_S, win.tick_clock)

        def _focus_once():
            win.pw.grab_focus()
            # run once; returning True would re-select the entry every idle tick,
            # clobbering all but the last typed char.
            return GLib.SOURCE_REMOVE

        GLib.idle_add(_focus_once)
