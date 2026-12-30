"""GTK4 settings window: sidebar of pages, rows with an explanation and a control.

A plain floating window placed by a niri window-rule, like lix-logout.
"""
from __future__ import annotations

import threading
from pathlib import Path

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Pango

from . import backend, catalog, session

CSS_PATH = Path.home() / ".config" / "settings-window" / "style.css"
CONFIRM_SECONDS = 4
SLIDER_SETTLE_MS = 120


def in_thread(work, done):
    """Run work() off the main loop, then done(result, error) on it."""
    def go():
        try:
            result, error = work(), None
        except Exception as e:  # noqa: BLE001 a broken control must show its error, not kill the page
            result, error = None, str(e) or type(e).__name__
        GLib.idle_add(lambda: done(result, error) and False)
    threading.Thread(target=go, daemon=True).start()


def label(text: str, *classes: str, wrap: bool = True) -> Gtk.Label:
    w = Gtk.Label(label=text, xalign=0, wrap=wrap, wrap_mode=Pango.WrapMode.WORD_CHAR)
    for c in classes:
        w.add_css_class(c)
    return w


class RowView:
    def __init__(self, host, row: catalog.Row):
        """host: anything with noted(row, before, value) and refresh(), e.g. the settings window."""
        self.host, self.row = host, row
        self.loading = True
        self.choices: list[str] = []
        self.pending = 0
        self.value = None

        self.widget = Gtk.Box(spacing=20)
        self.widget.add_css_class("row")
        text = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3, hexpand=True, valign=Gtk.Align.CENTER)
        text.append(label(row.title, "row-title"))
        if row.help:
            text.append(label(row.help, "row-help"))
        if row.lasts:
            text.append(label(row.lasts, "row-lasts"))
        self.error = label("", "row-error")
        self.error.set_visible(False)
        text.append(self.error)
        self.widget.append(text)
        self.control = self._build()
        self.control.set_valign(Gtk.Align.CENTER)
        self.widget.append(self.control)
        if row.when:
            self.widget.set_visible(False)

    def _build(self) -> Gtk.Widget:
        kind = self.row.kind
        if kind == "toggle":
            w = Gtk.Switch()
            w.connect("notify::active", lambda s, _p: self.apply(s.get_active()))
        elif kind == "slider":
            w = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
            w.set_size_request(200, -1)
            w.set_draw_value(True)
            w.set_value_pos(Gtk.PositionType.RIGHT)
            w.connect("value-changed", self._slid)
        elif kind == "choice":
            w = Gtk.DropDown.new_from_strings([])
            w.set_size_request(220, -1)
            w.connect("notify::selected", self._chose)
        elif kind == "action":
            w = Gtk.Button(label=self.row.button)
            w.connect("clicked", self._clicked)
        elif kind == "keys":
            w = label(self.row.button, "keycap", wrap=False)
        else:
            w = label("", "row-value", wrap=False)
            w.set_ellipsize(Pango.EllipsizeMode.END)
        if kind in ("toggle", "slider", "choice", "action"):
            w.update_property([Gtk.AccessibleProperty.LABEL], [self.row.title])
        if kind in ("toggle", "slider", "choice"):
            w.set_sensitive(False)
        return w

    def refresh(self) -> None:
        row = self.row
        if row.get is None and row.when is None:
            return

        def work():
            if row.when and not row.when():
                return None
            options = row.options() if row.options else []
            return options, row.get() if row.get else None
        in_thread(work, self._loaded)

    def _loaded(self, result, error) -> None:
        if error:
            self.widget.set_visible(True)
            self.fail(f"Couldn't read this: {error}")
            return
        if result is None:
            self.widget.set_visible(False)
            return
        self.widget.set_visible(True)
        options, value = result
        self.fail("")
        self.loading = True
        self.value = value
        kind = self.row.kind
        if kind == "toggle":
            self.control.set_active(bool(value))
        elif kind == "slider":
            if not self.pending:
                self.control.set_value(value)
        elif kind == "choice":
            self._fill(options, value)
        elif kind == "info":
            self.control.set_text(str(value))
        self.loading = False
        if kind != "info":
            self.control.set_sensitive(True)

    def _fill(self, options, value) -> None:
        # A current value outside the list must not be shown as the first option.
        if value not in [k for k, _ in options]:
            options = [(value, "Custom" if value else "Choose…"), *options]
        self.choices = [k for k, _ in options]
        self.control.set_model(Gtk.StringList.new([t for _, t in options]))
        self.control.set_selected(self.choices.index(value))

    def _chose(self, dropdown, _param) -> None:
        i = dropdown.get_selected()
        if not self.loading and i < len(self.choices) and self.choices[i]:
            self.apply(self.choices[i])

    def _slid(self, scale) -> None:
        if self.loading:
            return
        if self.pending:
            GLib.source_remove(self.pending)
        self.pending = GLib.timeout_add(SLIDER_SETTLE_MS, self._settled)

    def _settled(self) -> bool:
        self.pending = 0
        self.apply(self.control.get_value(), reload=False)
        return GLib.SOURCE_REMOVE

    def _clicked(self, button) -> None:
        if self.row.confirm and button.get_label() != self.row.confirm:
            button.set_label(self.row.confirm)
            button.add_css_class("armed")
            GLib.timeout_add_seconds(CONFIRM_SECONDS, self._disarm)
            return
        self._disarm()
        button.set_sensitive(False)
        in_thread(self.row.set, self._applied)

    def _disarm(self) -> bool:
        self.control.set_label(self.row.button)
        self.control.remove_css_class("armed")
        return GLib.SOURCE_REMOVE

    def apply(self, value, reload: bool = True) -> None:
        if self.loading:
            return
        if reload:
            self.control.set_sensitive(False)
        before = self.value

        def done(result, error):
            if not error:
                self.value = value
                self.host.noted(self.row, before, value)
            (self._applied if reload else self._slider_applied)(result, error)
        in_thread(lambda: self.row.set(value), done)

    def _slider_applied(self, _result, error) -> None:
        self.fail(error or "")

    def _applied(self, _result, error) -> None:
        self.control.set_sensitive(True)
        self.fail(f"That didn't work: {error}" if error else "")
        if not error:
            self.host.refresh()
        elif self.row.get:
            # put the control back on the real value but keep the message
            def restore(result, err):
                if not err:
                    self._loaded(result, None)
                self.fail(f"That didn't work: {error}")
            row = self.row
            in_thread(lambda: ((row.options() if row.options else []), row.get()), restore)

    def fail(self, text: str) -> None:
        self.error.set_text(text)
        self.error.set_visible(bool(text))


class SettingsWindow(Gtk.ApplicationWindow):
    def __init__(self, app: Gtk.Application, page: str | None):
        super().__init__(application=app, title="Settings")
        # labwc has title bars; niri places this window by rule.
        framed = "labwc" in catalog.capabilities()
        self.set_decorated(framed)
        self.set_default_size(*self._fitted(960, 680))
        if framed:
            self.add_css_class("framed")
            for m in Gdk.Display.get_default().get_monitors():
                m.connect("notify::geometry", lambda *_: self._keep_on_screen())
        provider = Gtk.CssProvider()
        try:
            provider.load_from_path(str(CSS_PATH))
        except GLib.Error:
            pass
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)

        self.pages = catalog.visible_pages(catalog.capabilities())
        self.views: list[RowView] = []
        self.session = session.Session()
        self.busy = False
        self.closing = False
        self.set_child(self._build())
        self._footer_update()
        ids = [p.id for p in self.pages]
        self.nav.select_row(self.nav.get_row_at_index(ids.index(page) if page in ids else 0))
        self.search.grab_focus()

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self._on_key)
        self.add_controller(keys)
        self.connect("notify::is-active", lambda *_: self.is_active() and self.refresh())
        self.connect("close-request", self._close_request)

    @staticmethod
    def _fitted(width: int, height: int) -> tuple[int, int]:
        """No bigger than the smallest screen, less room for a bar and a title bar."""
        for m in Gdk.Display.get_default().get_monitors():
            g = m.get_geometry()
            width, height = min(width, g.width - 80), min(height, g.height - 70)
        return width, height

    def _keep_on_screen(self) -> None:
        """A bigger scale leaves less screen, and a Wayland window can't move itself back onto it."""
        if self._fitted(960, 680) == (960, 680):
            self.unmaximize()
        else:
            self.maximize()

    def _build(self) -> Gtk.Widget:
        self.search = Gtk.SearchEntry(placeholder_text="Search settings")
        self.search.connect("search-changed", self._searched)
        self.search.connect("stop-search", lambda _s: self._escape())

        self.nav = Gtk.ListBox(selection_mode=Gtk.SelectionMode.BROWSE)
        self.nav.add_css_class("nav")
        for p in self.pages:
            box = Gtk.Box(spacing=12)
            box.append(label(p.glyph, "nav-icon", wrap=False))
            box.append(label(p.title, wrap=False))
            self.nav.append(box)
        self.nav.connect("row-selected", self._navigated)
        self.nav.connect("row-activated", self._navigated)

        side = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        side.add_css_class("side")
        side.set_size_request(230, -1)
        side.append(self.search)
        navscroll = Gtk.ScrolledWindow(child=self.nav, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        side.append(navscroll)
        side.append(label("Esc closes this window", "row-lasts"))

        self.scroll = Gtk.ScrolledWindow(hexpand=True, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        main = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, hexpand=True)
        main.append(self.scroll)
        main.append(self._footer())
        root = Gtk.Box()
        root.append(side)
        root.append(main)
        return root

    def _footer(self) -> Gtk.Widget:
        bar = Gtk.Box(spacing=10)
        bar.add_css_class("footer")
        self.status = label("", "footer-status")
        self.status.set_hexpand(True)
        self.status.set_valign(Gtk.Align.CENTER)
        bar.append(self.status)

        def button(text, tip, act, *classes):
            b = Gtk.Button(label=text, tooltip_text=tip)
            for c in classes:
                b.add_css_class(c)
            b.connect("clicked", lambda _b: act())
            bar.append(b)
            return b
        self.undo_btn = button("Undo changes", "Put back everything changed since this window opened.", self._undo)
        self.apply_btn = button("Apply", "Redraw what needs it now, and keep this window open.", self._apply)
        self.apply_btn.set_visible(any(r.redraw for p in self.pages for g in p.groups for r in g.rows))
        self.done_btn = button("Done", "Apply anything still waiting, then close.", self.close, "suggested")
        return bar

    def noted(self, row, before, now) -> None:
        self.session.note(row, before, now)
        self._footer_update()

    def _footer_update(self) -> None:
        changed, pending = self.session.changed(), self.session.pending()
        if self.busy:
            text = "Applying…"
        elif pending:
            names = ", ".join(f"“{c.row.title}”" for c in pending)
            text = f"{names} shows once the bar redraws. Apply does that now; Done does it and closes."
        elif changed:
            n = len(changed)
            text = f"{n} setting{'s' if n > 1 else ''} changed and already working. Undo puts {'them' if n > 1 else 'it'} back."
        else:
            text = "Changes work the moment you make them."
        self.status.set_text(text)
        self.undo_btn.set_sensitive(bool(changed) and not self.busy)
        self.apply_btn.set_sensitive(bool(pending) and not self.busy)
        self.done_btn.set_sensitive(not self.busy)

    def _run(self, work, after=None, failed=None) -> None:
        self.busy = True
        self._footer_update()

        def done(_result, error):
            self.busy = False
            if not error and after:
                after()
            self._footer_update()
            if error:
                self.status.set_text(f"That didn't work: {error}")
                if failed:
                    failed()
            self.refresh()
        in_thread(work, done)

    def _redraw(self, after=None, failed=None) -> None:
        """Redraw every part a pending change waits on."""
        parts = {c.row.redraw for c in self.session.pending()}

        def work():
            if "bar" in parts:
                backend.redraw_bar()

        def drawn():
            self.session.drawn()
            if after:
                after()
        self._run(work, drawn, failed)

    def _apply(self) -> None:
        if self.session.pending():
            self._redraw()

    def _undo(self) -> None:
        changes = self.session.changed()

        def work():
            failed = []
            for c in changes:
                try:
                    c.row.set(c.before)
                    GLib.idle_add(lambda c=c: self.session.note(c.row, c.before, c.before) and False)
                except Exception as e:  # noqa: BLE001 put back the rest even if one fails
                    failed.append(f"{c.row.title} ({e})")
            if failed:
                raise backend.CommandError("couldn't put back " + ", ".join(failed))
        self._run(work, self._apply)

    def _close_request(self, _win) -> bool:
        if self.closing or not self.session.pending():
            return False
        if not self.busy:
            def reopen():
                self.closing = False
                self.set_visible(True)
            self.closing = True
            self.set_visible(False)
            self._redraw(self.close, reopen)
        return True

    def _navigated(self, _list, row) -> None:
        if row is None:
            return
        self.search.set_text("")
        p = self.pages[row.get_index()]
        self._show(p.title, p.intro, [(g.title, g.rows) for g in p.groups], about=p.id == "about")

    def _searched(self, entry) -> None:
        q = entry.get_text().strip()
        if not q:
            if self.nav.get_selected_row() is None:
                self.nav.select_row(self.nav.get_row_at_index(0))
            return
        self.nav.unselect_all()
        found = [(p.title, rows) for p in self.pages
                 if (rows := [r for g in p.groups for r in g.rows if catalog.matches(p, r, q)])]
        intro = "" if found else "Nothing matches. Try another word, or browse the pages on the left."
        self._show(f"Results for “{q}”", intro, found)

    def _show(self, title: str, intro: str, groups, about: bool = False) -> None:
        self.views = []
        page = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        page.add_css_class("page")
        page.append(label(title, "page-title"))
        if intro:
            page.append(label(intro, "page-intro"))
        if about:
            groups = [("This computer", [catalog.Row(k, "", "info", get=lambda v=v: v)
                                         for k, v in backend.about()]), *groups]
        for name, rows in groups:
            page.append(label(name, "group-title"))
            for r in rows:
                view = RowView(self, r)
                self.views.append(view)
                page.append(view.widget)
        self.scroll.set_child(page)
        self.scroll.get_vadjustment().set_value(0)
        self.refresh()

    def refresh(self) -> None:
        for v in self.views:
            v.refresh()

    def _escape(self) -> None:
        if self.search.get_text():
            self.search.set_text("")
        else:
            self.close()

    def _on_key(self, _ctrl, keyval, _code, state) -> bool:
        if keyval == Gdk.KEY_Escape:
            self._escape()
            return True
        if keyval == Gdk.KEY_f and state & Gdk.ModifierType.CONTROL_MASK:
            self.search.grab_focus()
            return True
        return False


class SettingsApp(Gtk.Application):
    """One instance: a second plain `settings` closes the window, `settings <page>` switches to it."""

    def __init__(self):
        super().__init__(application_id="dev.prepko.settings",
                         flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)

    def do_command_line(self, cmd) -> int:
        args = cmd.get_arguments()[1:]
        page = args[0] if args else None
        win = self.get_active_window()
        if win is None:
            SettingsWindow(self, page).present()
        elif page is None:
            win.close()
        else:
            ids = [p.id for p in win.pages]
            if page in ids:
                win.nav.select_row(win.nav.get_row_at_index(ids.index(page)))
            win.present()
        return 0
