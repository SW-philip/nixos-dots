#!/usr/bin/env python3
"""Run: python3 scripts/tests/test_retro_remote.py"""
import importlib.util
import os
import socket
import tempfile
import threading
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "retro_remote", Path(__file__).resolve().parents[1] / "retro-remote.py")
rr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rr)


class Kbd:
    def __init__(self): self.taps = []
    def tap(self, name, shift=False): self.taps.append((name, shift))


class Mouse:
    def __init__(self): self.calls = []
    def move(self, dx, dy): self.calls.append(("move", dx, dy))
    def click(self, b): self.calls.append(("click", b))
    def scroll(self, dy, dx): self.calls.append(("scroll", dy, dx))


class Menu:
    def __init__(self): self.lines = []
    def ask(self, line):
        self.lines.append(line)
        return {"app": None}


def make():
    k, m, n = Kbd(), Mouse(), Menu()
    return rr.Dispatcher(k, m, n), k, m, n


class DispatcherTest(unittest.TestCase):
    def test_key(self):
        d, k, _, _ = make()
        d.handle({"cmd": "key", "name": "KEY_ENTER"})
        self.assertEqual(k.taps, [("KEY_ENTER", False)])

    def test_key_must_be_key_name(self):
        d, *_ = make()
        for bad in ({"cmd": "key"}, {"cmd": "key", "name": "BTN_LEFT"}, {"cmd": "key", "name": 3}):
            with self.assertRaises(rr.CommandError):
                d.handle(bad)

    def test_type_shift_and_punctuation(self):
        d, k, _, _ = make()
        d.handle({"cmd": "type", "text": "Hi!\n"})
        self.assertEqual(k.taps, [("KEY_H", True), ("KEY_I", False), ("KEY_1", True),
                                  ("KEY_ENTER", False)])

    def test_type_rejects_whole_string_on_unknown_char(self):
        d, k, _, _ = make()
        with self.assertRaises(rr.CommandError):
            d.handle({"cmd": "type", "text": "ab\u00e9"})
        self.assertEqual(k.taps, [])

    def test_type_length_cap(self):
        d, *_ = make()
        with self.assertRaises(rr.CommandError):
            d.handle({"cmd": "type", "text": "a" * 501})

    def test_move_clamped_and_typed(self):
        d, _, m, _ = make()
        d.handle({"cmd": "move", "dx": 99999, "dy": -3})
        self.assertEqual(m.calls, [("move", 2000, -3)])
        for bad in ({"cmd": "move", "dx": "1", "dy": 0}, {"cmd": "move", "dx": 1},
                    {"cmd": "move", "dx": True, "dy": 0}):
            with self.assertRaises(rr.CommandError):
                d.handle(bad)

    def test_click_default_left_and_validation(self):
        d, _, m, _ = make()
        d.handle({"cmd": "click"})
        d.handle({"cmd": "click", "button": "r"})
        self.assertEqual(m.calls, [("click", "BTN_LEFT"), ("click", "BTN_RIGHT")])
        with self.assertRaises(rr.CommandError):
            d.handle({"cmd": "click", "button": "x"})

    def test_scroll(self):
        d, _, m, _ = make()
        d.handle({"cmd": "scroll", "dy": -1})
        self.assertEqual(m.calls, [("scroll", -1, 0)])

    def test_menu_commands(self):
        d, _, _, n = make()
        d.handle({"cmd": "launch", "app": "desktop"})
        d.handle({"cmd": "launch", "app": "play"})
        d.handle({"cmd": "quit"})
        self.assertEqual(d.handle({"cmd": "status"}), {"app": None})
        self.assertEqual(n.lines, ["launch 2", "launch 0", "quit", "status"])
        with self.assertRaises(rr.CommandError):
            d.handle({"cmd": "launch", "app": "pegasus"})

    def test_unknown_and_non_object(self):
        d, *_ = make()
        for bad in ({"cmd": "reboot"}, {}, [], "key", {"cmd": 5}):
            with self.assertRaises(rr.CommandError):
                d.handle(bad)


class MenuClientTest(unittest.TestCase):
    def test_round_trip_and_unreachable(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "menu.sock")
            srv = socket.socket(socket.AF_UNIX)
            srv.bind(path)
            srv.listen(1)
            got = []

            def serve():
                c, _ = srv.accept()
                got.append(c.makefile("rb").readline())
                c.sendall(b'{"app": "Play"}\n')
                c.close()

            t = threading.Thread(target=serve)
            t.start()
            self.assertEqual(rr.MenuClient(path).ask("status"), {"app": "Play"})
            t.join()
            srv.close()
            self.assertEqual(got, [b"status\n"])
            with self.assertRaises(rr.CommandError):
                rr.MenuClient(path).ask("status")


if __name__ == "__main__":
    unittest.main()
