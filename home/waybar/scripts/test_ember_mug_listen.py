#!/usr/bin/env python3
"""Tests for ember-mug-listen.py. Run: python3 test_ember_mug_listen.py"""
import asyncio
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace as NS
from unittest import mock

_spec = importlib.util.spec_from_file_location(
    "ember_mug_listen", Path(__file__).with_name("ember-mug-listen.py"))
listen = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(listen)


class FakeMug:
    """A mug that announces `events` one tick at a time, then drops the connection."""

    def __init__(self, events=(), meta_fails=False):
        self.values = {"battery": NS(percent=80.0, on_charging_base=False), "current_temp": 135.0,
                       "target_temp": 140.0, "led_colour": "#672419", "liquid_state": "Heating",
                       "meta": NS(serial_number="SN1"), "firmware": NS(version=355)}
        self.data = NS(meta=None, firmware=None)
        self.data.update_info = lambda **kw: self.data.__dict__.update(kw)
        self.events, self.meta_fails, self.closed = list(events), meta_fails, False
        self._client = NS(is_connected=True)

    def __getattr__(self, name):
        if not name.startswith("get_"):
            raise AttributeError(name)

        async def get():
            if name == "get_meta" and self.meta_fails:
                raise OSError("no meta")
            return self.values[name[4:]]
        return get

    async def update_queued_attributes(self):
        change = self.events.pop(0)
        self._client.is_connected = bool(self.events)
        self.data.update_info(**change)
        return list(change)

    async def _ensure_connection(self):
        pass

    async def disconnect(self):
        self.closed = True


class Base(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.path = Path(self.dir.name) / "sub" / "status.json"
        for name, value in (("CACHE_PATH", self.path), ("TICK", 0)):
            p = mock.patch.object(listen, name, value)
            p.start()
            self.addCleanup(p.stop)

    def cache(self):
        return json.loads(self.path.read_text())

    def session(self, mug):
        with mock.patch.object(listen, "find_mug", mock.AsyncMock(return_value=mug)):
            return asyncio.run(listen.session("mac"))


class TestSession(Base):
    def test_first_read_has_every_field_the_bar_uses(self):
        self.assertTrue(self.session(FakeMug([{}])))
        got = self.cache()
        self.assertTrue(got.pop("ok"))
        self.assertGreater(got.pop("fetched_at"), 0)
        self.assertEqual(got, {
            "battery_pct": 80.0, "charging": False, "current_temp": 135.0, "target_temp": 140.0,
            "led_colour": "#672419", "name": "Work Mug", "liquid_state": "Heating",
            "serial_number": "SN1", "firmware_version": "355"})

    def test_an_announced_change_is_written(self):
        self.session(FakeMug([{"current_temp": 140.0, "liquid_state": "Perfect"}]))
        self.assertEqual((self.cache()["current_temp"], self.cache()["liquid_state"]), (140.0, "Perfect"))

    def test_nothing_new_writes_nothing_until_the_heartbeat(self):
        for beat, writes in ((60, 1), (0, 3)):
            with mock.patch.object(listen, "HEARTBEAT", beat), \
                    mock.patch.object(listen, "write_cache") as write:
                self.session(FakeMug([{}, {}]))
            self.assertEqual(write.call_count, writes)

    def test_a_missing_serial_does_not_cost_the_rest(self):
        self.session(FakeMug([{}], meta_fails=True))
        self.assertEqual((self.cache()["ok"], self.cache()["serial_number"]), (True, ""))

    def test_the_connection_is_always_closed(self):
        mug = FakeMug([])   # the first tick raises IndexError
        self.assertTrue(self.session(mug))
        self.assertTrue(mug.closed)

    def test_no_mug(self):
        self.assertFalse(self.session(None))


class TestRun(Base):
    def run_for(self, radio, sessions):
        """The sleeps run() took, stopping when the script of sessions is used up."""
        sleeps = []

        async def sleep(secs):
            sleeps.append(secs)
            if len(sleeps) == len(sessions):
                raise asyncio.CancelledError

        with mock.patch.object(listen, "radio_on", return_value=radio), \
                mock.patch.object(listen, "session", mock.AsyncMock(side_effect=sessions)) as s, \
                mock.patch.object(listen.asyncio, "sleep", sleep), \
                self.assertRaises(asyncio.CancelledError):
            asyncio.run(listen.run("mac"))
        return sleeps, s.call_count

    def test_radio_off_never_reaches_for_the_mug(self):
        self.assertEqual(self.run_for(False, [None]), ([listen.RETRY], 0))
        self.assertFalse(self.cache()["ok"])

    def test_a_drop_retries_at_once_and_keeps_the_last_reading(self):
        listen.write_cache({"battery_pct": 1})
        self.assertEqual(self.run_for(True, [True]), ([listen.TICK], 1))
        self.assertTrue(self.cache()["ok"])

    def test_still_gone_after_the_retry(self):
        self.assertEqual(self.run_for(True, [True, False]), ([listen.TICK, listen.RETRY], 2))
        self.assertFalse(self.cache()["ok"])


class TestRadioOn(unittest.TestCase):
    def test_only_a_clear_no_counts_as_off(self):
        for stdout, want in (("b false\n", False), ("b true\n", True), ("", True)):
            with mock.patch.object(listen.subprocess, "run", return_value=mock.Mock(stdout=stdout)):
                self.assertIs(listen.radio_on(), want)


if __name__ == "__main__":
    unittest.main()
