"""Fingerprint window: enrol, try or remove the user's own fingers through fprintd.

No root: fprintd asks polkit for the user's own password before it changes anything.
"""
from __future__ import annotations

import sys

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk

from . import catalog
from .app import CONFIRM_SECONDS, CSS_PATH, label

BUS = "net.reactivated.Fprint"
DEVICE = BUS + ".Device"
NEXT_SWIPE_MS = 900  # the reader needs a moment before it sees the next swipe

FINGERS = {f"{side}-{name}": f"{side.capitalize()} {name.replace('-', ' ')}"
           for side in ("right", "left")
           for name in ("index-finger", "thumb", "middle-finger", "ring-finger", "little-finger")}

RETRY = {
    "swipe-too-short": "That swipe was too short. Use the whole fingertip.",
    "finger-not-centered": "Put your finger in the middle of the reader.",
    "remove-and-retry": "Lift your finger, then swipe again.",
    "too-fast": "That was a bit fast. Swipe slowly.",
    "retry-scan": "That one didn't read well. Swipe again, slowly.",
}
FAILED = {
    "enroll-duplicate": "This finger is already set up. Try it, or choose a different finger.",
    "enroll-failed": "The swipes didn't look alike. Start again, with the same finger every time.",
    "verify-no-match": "That finger isn't one of the saved ones.",
}
ERRORS = {
    "PermissionDenied": "The password wasn't given, so nothing was changed.",
    "AlreadyInUse": "Something else is using the reader. Wait a moment and try again.",
}
NO_READER = "The reader isn't answering. Wait ten seconds, then try again."


def step(result: str, done: bool) -> tuple[str, str]:
    """What a status from fprintd means: (passed | retry | finished | failed, words to show)."""
    if result in ("enroll-completed", "verify-match"):
        return "finished", ""
    if done:
        return "failed", FAILED.get(result, NO_READER)
    if result == "enroll-stage-passed":
        return "passed", ""
    return "retry", RETRY.get(result.split("-", 1)[-1], RETRY["retry-scan"])


def explain(remote_name: str | None) -> str:
    return ERRORS.get((remote_name or "").rsplit(".", 1)[-1], NO_READER)


def saved_text(fingers: list[str]) -> str:
    names = [FINGERS.get(f, f).lower() for f in fingers]
    if not names:
        return "No finger is set up yet."
    return "Set up now: " + ", ".join(names) + "."


class Reader:
    """fprintd's default device. Each call ends in ok(values) or failed(words)."""

    def __init__(self, on_status, on_gone):
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)
        self.path = ""
        self.claimed = False
        self.on_gone = on_gone
        for signal in ("EnrollStatus", "VerifyStatus"):
            self.bus.signal_subscribe(BUS, DEVICE, signal, None, None, Gio.DBusSignalFlags.NONE,
                                      lambda *a: on_status(*a[5].unpack()))
        Gio.bus_watch_name_on_connection(self.bus, BUS, Gio.BusNameWatcherFlags.NONE, None, self._vanished)

    def _vanished(self, *_args) -> None:
        if self.claimed:
            self.claimed = False
            self.on_gone()

    def _call(self, path, interface, method, args, ok, failed) -> None:
        def done(bus, res):
            try:
                values = bus.call_finish(res).unpack()
            except GLib.Error as e:
                failed(Gio.DBusError.get_remote_error(e))
                return
            ok(values)
        # No time limit: a call can be waiting on the password prompt.
        self.bus.call(BUS, path, interface, method, args, None, Gio.DBusCallFlags.NONE, GLib.MAXINT, None, done)

    def call(self, method: str, arg: str | None, ok, failed=lambda _name: None) -> None:
        args = None if arg is None else GLib.Variant("(s)", (arg,))
        self._call(self.path, DEVICE, method, args, ok, failed)

    def find(self, ok, failed) -> None:
        def found(values):
            self.path = values[0]
            ok()
        self._call("/net/reactivated/Fprint/Manager", BUS + ".Manager", "GetDefaultDevice", None, found, failed)

    def fingers(self, ok, failed) -> None:
        def none(name):
            if (name or "").endswith(".NoEnrolledPrints"):
                ok([])
            else:
                failed(name)
        self.call("ListEnrolledFingers", "", lambda v: ok(v[0]), none)

    def claim(self, ok, failed) -> None:
        def got(_values):
            self.claimed = True
            ok()
        self.call("Claim", "", got, failed)

    def release(self, then) -> None:
        if not self.claimed:
            then()
            return
        self.claimed = False
        self.call("Release", None, lambda _v: then(), lambda _n: then())

    def stages(self, ok) -> None:
        self._call(self.path, "org.freedesktop.DBus.Properties", "Get",
                   GLib.Variant("(ss)", (DEVICE, "num-enroll-stages")), lambda v: ok(v[0]), lambda _n: ok(0))


class FingerprintWindow(Gtk.ApplicationWindow):
    def __init__(self, app: Gtk.Application):
        super().__init__(application=app, title="Fingerprint", resizable=False)
        framed = "labwc" in catalog.capabilities()
        self.set_decorated(framed)
        if framed:
            self.add_css_class("framed")
        self.set_default_size(520, -1)
        provider = Gtk.CssProvider()
        try:
            provider.load_from_path(str(CSS_PATH))
        except GLib.Error:
            pass
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self._on_key)
        self.add_controller(keys)

        self.job = ""  # "enroll" or "verify" while the reader waits for a finger
        self.count = self.total = 0
        self.saved: list[str] = []
        self.reader = Reader(self._status, lambda: self._ended(NO_READER))
        self._home()

    # screens

    def _screen(self, title: str, text: str, *middle: Gtk.Widget, buttons=()) -> None:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14)
        box.add_css_class("page")
        box.append(label(title, "page-title"))
        self.text = label(text, "page-intro")
        box.append(self.text)
        for w in middle:
            box.append(w)
        bar = Gtk.Box(spacing=10, halign=Gtk.Align.END, margin_top=10)
        for b in buttons:
            bar.append(b)
        box.append(bar)
        self.set_child(box)
        if buttons:
            buttons[-1].grab_focus()

    @staticmethod
    def _button(text: str, act, *classes: str) -> Gtk.Button:
        b = Gtk.Button(label=text)
        for c in classes:
            b.add_css_class(c)
        b.connect("clicked", lambda _b: act())
        return b

    def _home(self, note: str = "") -> None:
        self._screen("Fingerprint", "Looking for the reader…")

        def failed(name):
            self._screen("Fingerprint", explain(name), buttons=[
                self._button("Close", self.close), self._button("Try again", self._home, "suggested")])
        self.reader.find(lambda: self.reader.fingers(lambda f: self._choose(f, note), failed), failed)

    def _choose(self, saved: list[str], note: str) -> None:
        self.saved = saved
        names = list(FINGERS)
        pick = Gtk.DropDown.new_from_strings(
            [FINGERS[f] + (" (replace)" if f in saved else "") for f in names])
        pick.set_selected(next((i for i, f in enumerate(names) if f not in saved), 0))
        pick.update_property([Gtk.AccessibleProperty.LABEL], ["Finger to set up"])
        problem = label(note, "row-error")
        problem.set_visible(bool(note))
        buttons = [self._button("Set up this finger", lambda: self._enroll(names[pick.get_selected()]), "suggested")]
        if saved:
            buttons = [self._remove_button(), self._button("Try it", self._verify), *buttons]
        self._screen("Fingerprint", "Sign in and unlock the screen with a finger. Your password keeps working too.",
                     problem, label(saved_text(saved), "row-title"), pick, buttons=buttons)

    def _remove_button(self) -> Gtk.Button:
        def press():
            if b.has_css_class("armed"):
                self._remove()
                return
            b.add_css_class("armed")
            b.set_label("Really remove?")
            GLib.timeout_add_seconds(CONFIRM_SECONDS, calm)

        def calm():
            b.remove_css_class("armed")
            b.set_label("Remove all")
            return False
        b = self._button("Remove all", press)
        return b

    def _waiting(self, title: str) -> None:
        self.dots = label("", "finger-dots", wrap=False)
        self.dots.set_halign(Gtk.Align.CENTER)
        self._screen(title, "Type your password if you're asked for it.", self.dots,
                     buttons=[self._button("Cancel", lambda: self._ended(""))])

    def _progress(self) -> None:
        left = max(self.total - self.count, 0)
        self.dots.set_text("●" * self.count + "○" * left)
        self.dots.update_property([Gtk.AccessibleProperty.LABEL], [f"{self.count} of {self.total} swipes done"])

    # work

    def _with_reader(self, act) -> None:
        self.reader.claim(act, self._refused)

    def _refused(self, name) -> None:
        self._ended(explain(name))

    def _enroll(self, finger: str) -> None:
        self.name = FINGERS[finger].lower()
        self._waiting("Set up your " + self.name)

        def started(_values):
            self.job = "enroll"
            self._progress()
            self.text.set_text(f"Swipe your {self.name} slowly down across the reader.")

        def staged(total):
            self.count, self.total = 0, total
            self.reader.call("EnrollStart", finger, started, self._refused)
        self._with_reader(lambda: self.reader.stages(staged))

    def _verify(self) -> None:
        self._waiting("Try it")

        def started(_values):
            self.job = "verify"
            self.text.set_text("Swipe a finger you've set up.")
        self._with_reader(lambda: self.reader.call("VerifyStart", "any", started, self._refused))

    def _remove(self) -> None:
        self._waiting("Remove all fingers")
        self._with_reader(lambda: self.reader.call(
            "DeleteEnrolledFingers2", None, lambda _v: self._ended(""), self._refused))

    def _status(self, result: str, done: bool) -> None:
        if not self.job:
            return
        kind, words = step(result, done)
        if kind == "passed":
            self.count += 1
            self._progress()
            self.text.set_text("Good. Lift your finger…")
            at = self.count

            def again():
                if self.job and self.count == at:
                    self.text.set_text(f"Swipe your {self.name} again.")
                return False
            GLib.timeout_add(NEXT_SWIPE_MS, again)
        elif kind == "retry":
            self.text.set_text(words)
        elif kind == "failed":
            self._ended(words)
        else:
            enrolled = self.job == "enroll"
            self._ended("", lambda: self._finished(enrolled))

    def _finished(self, enrolled: bool) -> None:
        text = ("Next time you sign in or unlock, leave the password box empty, press Enter, and swipe."
                if enrolled else "The reader knows this finger.")
        self._screen("All set" if enrolled else "It works", text, buttons=[
            self._button("Back", self._home), *([self._button("Try it", self._verify)] if enrolled else []),
            self._button("Done", self.close, "suggested")])

    def _ended(self, note: str, then=None) -> None:
        """Let go of the reader, then show the first screen or whatever `then` shows."""
        then = then or (lambda: self._home(note))
        job, self.job = self.job, ""

        def release(*_args):
            self.reader.release(then)
        if job and self.reader.claimed:
            self.reader.call(job.capitalize() + "Stop", None, release, release)
        else:
            release()

    def _on_key(self, _ctrl, keyval, _code, _state) -> bool:
        if keyval == Gdk.KEY_Escape:
            self.close()  # fprintd lets go of the reader when we leave the bus
            return True
        return False


class FingerprintApp(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="dev.prepko.fingerprint")

    def do_activate(self) -> None:
        (self.get_active_window() or FingerprintWindow(self)).present()


if __name__ == "__main__":
    sys.exit(FingerprintApp().run(sys.argv))
