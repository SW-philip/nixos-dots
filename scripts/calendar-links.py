#!/usr/bin/env python3
"""Read-only calendars for the rail clock (home/pinnacle/config/rail/calendar.lua).

  calendar-links add <name>      paste a calendar's private iCal link
  calendar-links list
  calendar-links remove <name>
  calendar-links sync            what the timer runs

A link is a password to the calendar: it is stored 0600 and never printed.
"""
import argparse
import datetime as dt
import getpass
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

HOME = Path.home()
LINKS = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "horizn/calendar-links.json"
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "horizn"
PAST, AHEAD = dt.timedelta(days=366), dt.timedelta(days=731)
STALE = 6 * 3600
MAX_BYTES = 32 << 20


class Failure(Exception):
    """A message that is safe to show: never the link."""


def save(path, text):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_name(path.name + ".tmp")
    tmp.unlink(missing_ok=True)
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
        f.write(text)
    tmp.replace(path)


def load(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return {}


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "calendar-links", "Accept": "text/calendar"})
    try:
        with urllib.request.urlopen(request, timeout=60) as r:
            body = r.read(MAX_BYTES + 1)
    except urllib.error.HTTPError as e:
        raise Failure(f"the server said {e.code}") from None
    except (OSError, ValueError):
        raise Failure("couldn't reach the server") from None
    if len(body) > MAX_BYTES:
        raise Failure("the calendar is too big")
    if b"BEGIN:VCALENDAR" not in body[:4096]:
        raise Failure("that link isn't an iCal calendar")
    return body


def clean(text):
    return re.sub(r"\s+", " ", str(text or "")).strip() or "(no title)"


def events(body, now, zone=None):
    """[day, time or "", title] for every day an event touches; zone None is this machine's."""
    import icalendar
    import recurring_ical_events

    first, last = (now - PAST).date(), (now + AHEAD).date()
    out = set()
    for e in recurring_ical_events.of(icalendar.Calendar.from_ical(body)).between(first, last):
        if str(e.get("STATUS", "")).upper() == "CANCELLED":
            continue
        start = e["DTSTART"].dt
        end = e["DTEND"].dt if "DTEND" in e else start + e["DURATION"].dt if "DURATION" in e else start
        title = clean(e.get("SUMMARY"))
        clock = ""
        if isinstance(start, dt.datetime):
            start, end = (t.astimezone(zone) if t.tzinfo else t for t in (start, end))
            clock = start.strftime("%H:%M")
            # ending at midnight isn't a second day
            final = max(start, end - dt.timedelta(seconds=1)).date()
            start = start.date()
        else:
            final = max(start, end - dt.timedelta(days=1))
        day = max(start, first)
        while day <= min(final, last):
            out.add((day.isoformat(), clock if day == start else "", title))
            day += dt.timedelta(days=1)
    return sorted(out)


def merge(links, state, now):
    """The popup's file: day, time, calendar, title; then a "!" line for each calendar gone stale."""
    lines = []
    for name in links:
        s = state.get(name, {})
        lines += ["\t".join((day, clock, name, title)) for day, clock, title in s.get("events", [])]
        if s.get("error") and now - s.get("good", 0) > STALE:
            lines.append(f"!\t{name}\t{s['error']}")
    return "".join(line + "\n" for line in lines)


def pull(url):
    """A calendar's new state: its events, or just the error."""
    try:
        return {"events": events(fetch(url), dt.datetime.now()), "good": time.time(), "error": None}
    except Failure as e:
        return {"error": str(e)}
    except Exception as e:  # noqa: BLE001 — a parser error can quote the calendar, so only its type
        return {"error": f"couldn't read the calendar ({type(e).__name__})"}


def sync(links, state):
    for name, url in links.items():
        state[name] = state.get(name, {}) | pull(url)
    return publish(links, state)


def publish(links, state):
    state = {n: s for n, s in state.items() if n in links}
    save(CACHE / "calendar-state.json", json.dumps(state))
    save(CACHE / "calendar.tsv", merge(links, state, time.time()))
    return state


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="do", required=True)
    for verb in ("add", "remove"):
        sub.add_parser(verb).add_argument("name")
    sub.add_parser("list")
    sub.add_parser("sync")
    a = p.parse_args()

    links = load(LINKS)
    try:
        state = load(CACHE / "calendar-state.json")
    except ValueError:
        state = {}
    if a.do == "add":
        name = clean(a.name)
        url = re.sub(r"^webcals?://", "https://", getpass.getpass("Paste the link (it stays hidden): ").strip())
        if not url.startswith("https://"):
            sys.exit("That needs to be an https:// link; nothing was saved.")
        new = pull(url)
        if new["error"]:
            sys.exit(f"{name}: {new['error']}. Nothing was saved.")
        links[name], state[name] = url, new
        save(LINKS, json.dumps(links))
        publish(links, state)
        print(f"{name}: {len(state[name]['events'])} events. The clock shows them now.")
    elif a.do == "remove":
        if links.pop(a.name, None) is None:
            sys.exit(f"No calendar called {a.name}.")
        save(LINKS, json.dumps(links))
        publish(links, state)
    elif a.do == "list":
        for name in links:
            s = state.get(name, {})
            print(f"{name}: {len(s.get('events', []))} events" + (f", {s['error']}" if s.get("error") else ""))
    else:
        for name, s in sync(links, state).items():
            if s.get("error"):
                print(f"{name}: {s['error']}", file=sys.stderr)


if __name__ == "__main__":
    main()
