"""quivr health: severities, the Health and Ops tabs, card badges and the attention feed.
Design: docs/superpowers/specs/2026-11-01-quivr-host-health-design.md"""
import json
import os
import time
from collections import namedtuple

from quivr_view import fmt_uptime

OK, UNKNOWN, WARN, BAD = 0, 1, 2, 3
MARK = {OK: "●", UNKNOWN: "?", WARN: "▲", BAD: "✖"}
COLOUR = {OK: "accent", UNKNOWN: "dim", WARN: "warm", BAD: "loud"}
TABS = ("Overview", "Health", "Ops")
STALE_S = 150  # three missed 45 s frames
# (warn, bad); life is a floor, the rest are ceilings
LIMITS = {"failed": (1, 3), "errors": (25, 200), "life": (30, 10), "temp": (80, 92),
          "behind": (1, 25), "deploy_days": (14, 45), "goodnight_h": (30, 54)}

Item = namedtuple("Item", "sev label text tab")


def above(key, value):
    warn, bad = LIMITS[key]
    return BAD if value >= bad else WARN if value >= warn else OK


def below(key, value):
    warn, bad = LIMITS[key]
    return BAD if value <= bad else WARN if value <= warn else OK


class HealthReader:
    """Assembles @health ... @end frames; remembers each disk's first CRC count, because the
    counter never resets and only growth means a bad cable now."""

    def __init__(self):
        self.frame = None
        self.crc0 = {}

    def feed(self, line):
        line = line.rstrip("\n")
        if line.startswith("@health"):
            self.frame = []
            return None
        if self.frame is None:
            return None
        if line == "@end":
            lines, self.frame = self.frame, None
            return self.items(lines)
        self.frame.append(line)
        return None

    def items(self, lines):
        out, msgs = [], []
        for line in lines:
            kind, _, rest = line.partition(" ")
            try:
                item = getattr(self, f"_{kind}", lambda _r: None)(rest)
            except (ValueError, IndexError):
                item = Item(UNKNOWN, kind, "unreadable", 1)
            if kind == "errmsg":
                msgs.append(rest)
            elif item:
                out.append(item)
        return out, msgs

    def _failed(self, rest):
        if rest == "?":
            return Item(UNKNOWN, "units", "can't ask systemd", 1)
        n, *names = rest.split()
        if int(n) == 0:
            return Item(OK, "units", "none failed", 1)
        return Item(above("failed", int(n)), "units", f"{n} failed: {', '.join(names)}", 1)

    def _errors(self, rest):
        if rest == "?":
            return Item(UNKNOWN, "journal", "no journal access", 1)
        return Item(above("errors", int(rest)), "journal", f"{int(rest)} errors in the last hour", 1)

    def _reboot(self, rest):
        if rest == "?":
            return Item(UNKNOWN, "kernel", "can't compare", 1)
        return Item(WARN, "kernel", "reboot pending", 1) if rest == "1" else Item(OK, "kernel", "running the current one", 1)

    def _smart(self, rest):
        dev, state, *kv = rest.split()
        name = os.path.basename(dev)
        if state == "noroot":
            return Item(UNKNOWN, name, "needs root", 1)
        if state == "asleep":
            return Item(OK, name, "asleep", 1)
        vals = dict(p.split("=", 1) for p in kv)
        sev = {"pass": OK, "fail": BAD}.get(state, UNKNOWN)
        text = ["failing its self-check" if state == "fail" else "healthy" if state == "pass" else "no SMART"]
        if vals.get("life"):
            life = int(vals["life"])
            sev = max(sev, below("life", life))
            text.append(f"{life}% life left")
        if int(vals.get("bad") or 0):
            sev = max(sev, WARN)
            text.append(f"{vals['bad']} bad sectors")
        if vals.get("crc"):
            crc = int(vals["crc"])
            grown = crc - self.crc0.setdefault(dev, crc)
            if grown > 0:
                sev = max(sev, WARN)
                text.append(f"CRC errors {crc} (+{grown})")
            elif crc:
                text.append(f"CRC {crc}")
        return Item(sev, name, ", ".join(text), 1)

    def _btrfs(self, rest):
        mp, n = rest.rsplit(" ", 1)
        if n == "noroot":
            return Item(UNKNOWN, f"btrfs {mp}", "needs root", 1)
        return Item(BAD if int(n) else OK, f"btrfs {mp}", f"device errors: {n}" if int(n) else "no device errors", 1)


def load_json(path):
    try:
        with open(path) as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return None


def ops_items(host, fleet, report, diverged, now):
    """What this machine already knows about a host: the fleet-status and goodnight snapshots."""
    out = []
    f = next((h for h in (fleet or {}).get("hosts", []) if h.get("host") == host), None)
    if not f or not f.get("rev"):
        out.append(Item(UNKNOWN, "deployed", "unknown", 2))
    else:
        ref = fleet.get("head_ref") or "main"
        rev = f["rev"].split("-")[0][:7] + (" (dirty)" if f.get("dirty") else "")
        behind = f.get("drift")
        if behind is None:
            out.append(Item(UNKNOWN, "deployed", f"{rev}, not in this clone", 2))
        else:
            text = f"{ref}@{rev}" + (f", {behind} behind" if behind else ", current")
            out.append(Item(above("behind", behind), "deployed", text, 2))
        if f.get("built_age_s") is not None:
            out.append(Item(above("deploy_days", f["built_age_s"] / 86400), "last deploy",
                            fmt_uptime(int(f["built_age_s"])) + " ago", 2))
        if f.get("undervolt") is not None:
            out.append(Item(WARN if f["undervolt"] else OK, "power", "undervoltage seen" if f["undervolt"] else "steady", 2))
    if not report:
        out.append(Item(UNKNOWN, "goodnight", "no report on this machine", 2))
    else:
        age_h = (now - report.get("generated_at", 0)) / 3600
        h = (report.get("hosts") or {}).get(host) or {}
        if h.get("status") == "ok":
            new = [n for n in h.get("new") or [] if n.get("level") in ("warn", "fail")]
            out.append(Item(OK, "audit", h.get("grade", "ok"), 2))
            out += [Item(BAD if n["level"] == "fail" else WARN, n.get("section", "audit"), n.get("text", ""), 2) for n in new]
        else:
            out.append(Item(UNKNOWN, "audit", h.get("status", "not audited"), 2))
        out.append(Item(above("goodnight_h", age_h), "goodnight", f"ran {fmt_uptime(int(max(0, age_h) * 3600))} ago", 2))
        for d in ((report.get("phases") or {}).get("backups") or {}).get("details") or []:
            state, _, text = d.partition(": ")
            name, _, rest = text.partition(": ")
            # backup checks run from desktop; per-host ones name theirs
            owner = next((w for w in name.split() if w in ("surface", "retro", "pi")), "desktop")
            if owner == host:
                out.append(Item(OK if state == "ok" else BAD if state == "fail" else WARN, name, rest or text, 2))
    if diverged is not None:
        out.append(Item(WARN if diverged else OK, "tree-sync", "diverged" if diverged else "in step", 2))
    return out


def worst(items):
    """The finding a card should show, or None. Unknowns never outrank a real answer."""
    found = [i for i in items if i.sev >= WARN]
    return max(found, key=lambda i: i.sev) if found else None


class Summary(namedtuple("Summary", "live ops msgs age")):
    """Everything known about one host; age is None until its first health frame."""

    @property
    def stale(self):
        return self.age is not None and self.age > STALE_S

    @property
    def items(self):
        return list(self.live) + list(self.ops)

    @property
    def sev(self):
        w = worst(self.items)
        return w.sev if w else OK

    def note(self):
        w = worst(self.items)
        if w:
            text = f"{w.label}: {w.text}"
        elif self.age is None:
            text = "checking…"
        else:
            text = next((i.text for i in self.ops if i.label == "deployed"), "healthy")
        return text + (" (stale)" if self.stale else "")


def feed_lines(summaries, report, now, c, limit, width=100):
    """Findings from every host, worst first."""
    found = sorted(((i, host) for host, s in summaries.items() for i in s.items if i.sev >= WARN),
                   key=lambda p: -p[0].sev)
    if not found:
        if any(s.age is None for s in summaries.values()):
            return [f"{c.dim}checking…{c.rs}"]
        when = time.strftime("%H:%M", time.localtime(report["generated_at"])) if report and report.get("generated_at") else None
        return [f"{c.dim}all clear{f' · last goodnight {when}' if when else ''}{c.rs}"]
    lines = []
    for i, host in found[:limit]:
        text = f"{host} · {i.label}: {i.text}"
        lines.append(f"{c.fg(COLOUR[i.sev])}{MARK[i.sev]}{c.rs} {text[:width - 3]}")
    if len(found) > limit:
        lines.append(f"{c.dim}… and {len(found) - limit} more{c.rs}")
    return lines


def tab_bar(tab, c):
    return "  ".join(f"{c.accent}{c.bold}[{t}]{c.rs}" if i == tab else f"{c.dim} {t} {c.rs}" for i, t in enumerate(TABS))


def render_tab(host, tab, summary, c, width, height):
    items = summary.live if tab == 1 else summary.ops
    age = "waiting for the first check…" if tab == 1 and summary.age is None else \
        f"{int(summary.age)}s old" if tab == 1 else "from this machine's snapshots"
    lines = [f"{c.accent}quivr{c.rs} › {c.bold}{host}{c.rs}  {c.dim}{age}{' (stale)' if tab == 1 and summary.stale else ''}{c.rs}",
             tab_bar(tab, c), ""]
    for i in sorted(items, key=lambda i: -i.sev):
        lines.append(f"  {c.fg(COLOUR[i.sev])}{MARK[i.sev]}{c.rs} {i.label[:24]:<24} {i.text[:max(10, width - 32)]}")
    if tab == 1 and summary.msgs:
        lines += ["", f"{c.accent}Most common errors{c.rs}"]
        lines += [f"  {c.dim}{m[:width - 4]}{c.rs}" for m in summary.msgs]
    foot = ["", f"{c.dim}esc back  [ ] host  tab next page  t top  q quit{c.rs}"]
    return "\n".join(lines[:max(1, height - len(foot))] + foot)
