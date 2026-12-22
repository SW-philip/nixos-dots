#!/usr/bin/env python3
"""retro-remote: input and launch daemon for the TV (hosts/retro/remote.nix).

One JSON object per line over TCP, one JSON reply per line:
  {"cmd": "key", "name": "KEY_ENTER"}        {"cmd": "move", "dx": 5, "dy": -3}
  {"cmd": "click", "button": "l"|"r"|"m"}    {"cmd": "scroll", "dy": -1, "dx": 0}
  {"cmd": "type", "text": "hello"}           {"cmd": "launch", "app": "play"|"watch"|"desktop"}
  {"cmd": "quit"}                            {"cmd": "status"}
Keys, pointer and text go through virtual uinput devices, so the menu, Jellyfin
and a Moonlight stream all see them as a plain keyboard and mouse. launch, quit
and status belong to the menu (it owns the app process) and go over its socket.
"""
import asyncio
import json
import os
import socket
import sys
import time

MENU_SOCK = os.environ.get("RETRO_MENU_SOCK", "/run/retro-remote/menu.sock")
APPS = ("play", "watch", "desktop")
BUTTONS = {"l": "BTN_LEFT", "r": "BTN_RIGHT", "m": "BTN_MIDDLE"}
MAX_STEP = 2000
MAX_TEXT = 500
MAX_LINE = 1 << 16

# US layout: char -> (KEY_*, needs shift)
CHARS = {" ": ("KEY_SPACE", False), "\n": ("KEY_ENTER", False), "\t": ("KEY_TAB", False)}
for _c in "abcdefghijklmnopqrstuvwxyz":
    CHARS[_c] = (f"KEY_{_c.upper()}", False)
    CHARS[_c.upper()] = (f"KEY_{_c.upper()}", True)
for _c, _s in zip("1234567890", "!@#$%^&*()"):
    _k = "KEY_" + _c
    CHARS[_c] = (_k, False)
    CHARS[_s] = (_k, True)
for _c, _s, _k in [("-", "_", "MINUS"), ("=", "+", "EQUAL"), ("[", "{", "LEFTBRACE"),
                   ("]", "}", "RIGHTBRACE"), (";", ":", "SEMICOLON"), ("'", '"', "APOSTROPHE"),
                   ("`", "~", "GRAVE"), ("\\", "|", "BACKSLASH"), (",", "<", "COMMA"),
                   (".", ">", "DOT"), ("/", "?", "SLASH")]:
    CHARS[_c] = ("KEY_" + _k, False)
    CHARS[_s] = ("KEY_" + _k, True)


class CommandError(Exception):
    pass


def _int(req, key, default=None, limit=MAX_STEP):
    v = req.get(key, default)
    if isinstance(v, bool) or not isinstance(v, int):
        raise CommandError(f"{key} must be an integer")
    return max(-limit, min(limit, v))


class Dispatcher:
    """Turns one request into backend calls. keyboard/mouse/menu are injected so
    scripts/tests/test_retro_remote.py runs without /dev/uinput or a menu."""

    def __init__(self, keyboard, mouse, menu):
        self.keyboard, self.mouse, self.menu = keyboard, mouse, menu

    def handle(self, req):
        if not isinstance(req, dict):
            raise CommandError("request must be an object")
        cmd = req.get("cmd")
        fn = getattr(self, f"cmd_{cmd}", None) if isinstance(cmd, str) else None
        if fn is None:
            raise CommandError(f"unknown cmd {cmd!r}")
        return fn(req) or {}

    def cmd_key(self, req):
        name = req.get("name")
        if not isinstance(name, str) or not name.startswith("KEY_"):
            raise CommandError("name must be a KEY_* string")
        self.keyboard.tap(name)

    def cmd_type(self, req):
        text = req.get("text")
        if not isinstance(text, str) or len(text) > MAX_TEXT:
            raise CommandError(f"text must be a string of at most {MAX_TEXT} characters")
        for ch in text:
            if ch not in CHARS:
                raise CommandError(f"can't type {ch!r}")
        for ch in text:
            key, shift = CHARS[ch]
            self.keyboard.tap(key, shift=shift)

    def cmd_move(self, req):
        self.mouse.move(_int(req, "dx"), _int(req, "dy"))

    def cmd_click(self, req):
        b = BUTTONS.get(req.get("button", "l"))
        if b is None:
            raise CommandError("button must be l, r or m")
        self.mouse.click(b)

    def cmd_scroll(self, req):
        self.mouse.scroll(_int(req, "dy", 0, 50), _int(req, "dx", 0, 50))

    def cmd_launch(self, req):
        app = req.get("app")
        if app not in APPS:
            raise CommandError(f"app must be one of {', '.join(APPS)}")
        return self.menu.ask(f"launch {APPS.index(app)}")

    def cmd_quit(self, _req):
        return self.menu.ask("quit")

    def cmd_status(self, _req):
        return self.menu.ask("status")


class UinputKeyboard:
    def __init__(self):
        from evdev import UInput, ecodes
        self.ec = ecodes
        keys = [v for k, v in ecodes.ecodes.items()
                if k.startswith("KEY_") and isinstance(v, int) and v < 256]
        self.dev = UInput({ecodes.EV_KEY: keys}, name="retro-remote keyboard")

    def tap(self, name, shift=False):
        code = self.ec.ecodes.get(name)
        if not isinstance(code, int) or code >= 256:
            raise CommandError(f"unknown key {name}")
        shift_code = self.ec.KEY_LEFTSHIFT
        if shift:
            self.dev.write(self.ec.EV_KEY, shift_code, 1)
        self.dev.write(self.ec.EV_KEY, code, 1)
        self.dev.syn()
        self.dev.write(self.ec.EV_KEY, code, 0)
        if shift:
            self.dev.write(self.ec.EV_KEY, shift_code, 0)
        self.dev.syn()
        time.sleep(0.004)


class UinputMouse:
    def __init__(self):
        from evdev import UInput, ecodes
        self.ec = ecodes
        self.dev = UInput({
            ecodes.EV_KEY: [ecodes.BTN_LEFT, ecodes.BTN_RIGHT, ecodes.BTN_MIDDLE],
            ecodes.EV_REL: [ecodes.REL_X, ecodes.REL_Y, ecodes.REL_WHEEL, ecodes.REL_HWHEEL],
        }, name="retro-remote mouse")

    def move(self, dx, dy):
        self.dev.write(self.ec.EV_REL, self.ec.REL_X, dx)
        self.dev.write(self.ec.EV_REL, self.ec.REL_Y, dy)
        self.dev.syn()

    def click(self, button):
        code = getattr(self.ec, button)
        self.dev.write(self.ec.EV_KEY, code, 1)
        self.dev.syn()
        time.sleep(0.02)
        self.dev.write(self.ec.EV_KEY, code, 0)
        self.dev.syn()

    def scroll(self, dy, dx):
        if dy:
            self.dev.write(self.ec.EV_REL, self.ec.REL_WHEEL, dy)
        if dx:
            self.dev.write(self.ec.EV_REL, self.ec.REL_HWHEEL, dx)
        self.dev.syn()


class MenuClient:
    """One request per connection to the menu's unix socket."""

    def __init__(self, path=MENU_SOCK):
        self.path = path

    def ask(self, line):
        s = socket.socket(socket.AF_UNIX)
        s.settimeout(3)
        try:
            s.connect(self.path)
            s.sendall(line.encode() + b"\n")
            data = s.makefile("rb").readline()
        except OSError as err:
            raise CommandError(f"menu not reachable: {err}") from err
        finally:
            s.close()
        try:
            reply = json.loads(data) if data.strip() else {}
        except ValueError as err:
            raise CommandError("menu sent a bad reply") from err
        if "error" in reply:
            raise CommandError(reply["error"])
        return reply


async def serve_client(dispatcher, reader, writer):
    loop = asyncio.get_running_loop()
    try:
        while True:
            try:
                line = await reader.readline()
            except (ValueError, asyncio.LimitOverrunError):
                break
            if not line:
                break
            try:
                # off-loop: menu round trips and key delays must not stall other clients
                reply = await loop.run_in_executor(None, dispatcher.handle, json.loads(line))
                reply = {"ok": True, **reply}
            except CommandError as err:
                reply = {"ok": False, "error": str(err)}
            except ValueError:
                reply = {"ok": False, "error": "bad json"}
            writer.write(json.dumps(reply).encode() + b"\n")
            await writer.drain()
    except ConnectionError:
        pass
    finally:
        writer.close()


async def main(port):
    dispatcher = Dispatcher(UinputKeyboard(), UinputMouse(), MenuClient())
    server = await asyncio.start_server(
        lambda r, w: serve_client(dispatcher, r, w), "0.0.0.0", port, limit=MAX_LINE)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main(int(sys.argv[1])))
