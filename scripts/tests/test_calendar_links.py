"""Run: nix shell --impure --expr 'with import <nixpkgs> {}; python3.withPackages (p: [ p.icalendar p.recurring-ical-events ])' -c python3 -m unittest scripts/tests/test_calendar_links.py"""
import datetime as dt
import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest import mock
from zoneinfo import ZoneInfo

spec = importlib.util.spec_from_file_location("calendar_links", Path(__file__).resolve().parents[1] / "calendar-links.py")
cl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cl)

NOW = dt.datetime(2026, 12, 30, 12)
ZONE = ZoneInfo("America/New_York")


def ics(*events):
    body = "".join(f"BEGIN:VEVENT\r\nUID:{i}\r\nDTSTAMP:20261201T000000Z\r\n{e}\r\nEND:VEVENT\r\n" for i, e in enumerate(events))
    return f"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:x\r\n{body}END:VCALENDAR\r\n".encode()


def read(*events):
    return cl.events(ics(*events), NOW, ZONE)


class Events(unittest.TestCase):
    def test_utc_lands_on_the_local_day(self):
        self.assertEqual(read("DTSTART:20270101T020000Z\r\nDTEND:20270101T030000Z\r\nSUMMARY:Call"),
                         [("2026-12-31", "21:00", "Call")])

    def test_all_day_end_is_exclusive(self):
        self.assertEqual([e[0] for e in read("DTSTART;VALUE=DATE:20270101\r\nDTEND;VALUE=DATE:20270103\r\nSUMMARY:Trip")],
                         ["2027-01-01", "2027-01-02"])

    def test_ending_at_midnight_is_one_day(self):
        self.assertEqual(len(read("DTSTART;TZID=America/New_York:20270101T220000\r\nDTEND;TZID=America/New_York:20270102T000000\r\nSUMMARY:Late")), 1)

    def test_repeats_keep_wall_time_and_exceptions(self):
        got = read("DTSTART;TZID=America/New_York:20270308T090000\r\nDURATION:PT1H\r\nRRULE:FREQ=WEEKLY;COUNT=3\r\n"
                   "EXDATE;TZID=America/New_York:20270322T090000\r\nSUMMARY:Class")
        self.assertEqual(got, [("2027-03-08", "09:00", "Class"), ("2027-03-15", "09:00", "Class")])

    def test_no_title_tabs_and_cancelled(self):
        self.assertEqual([e[2] for e in read("DTSTART:20270101T150000Z", "DTSTART:20270102T150000Z\r\nSUMMARY:a\tb\\nc",
                                             "DTSTART:20270103T150000Z\r\nSTATUS:CANCELLED\r\nSUMMARY:x")], ["(no title)", "a b c"])


class Sync(unittest.TestCase):
    def test_a_failed_fetch_keeps_old_events_and_hides_the_link(self):
        old = {"P": {"events": [["2027-01-01", "", "Nap"]], "good": 1}}
        with tempfile.TemporaryDirectory() as d, mock.patch.object(cl, "CACHE", Path(d) / "c"), \
                mock.patch.object(cl.urllib.request, "urlopen", side_effect=OSError("https://secret")):
            cl.sync({"P": "https://secret"}, old)
            out = (Path(d) / "c/calendar.tsv").read_text()
            self.assertEqual(out, "2027-01-01\t\tP\tNap\n!\tP\tcouldn't reach the server\n")
            self.assertNotIn("secret", (Path(d) / "c/calendar-state.json").read_text())
            self.assertEqual((Path(d) / "c/calendar.tsv").stat().st_mode & 0o777, 0o600)

    def test_a_short_outage_says_nothing(self):
        self.assertEqual(cl.merge({"P": ""}, {"P": {"events": [], "good": 1000, "error": "x"}}, 2000), "")


if __name__ == "__main__":
    unittest.main()
