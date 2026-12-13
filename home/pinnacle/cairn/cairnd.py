#!/usr/bin/env python3
"""cairnd: the notification daemon for Pinnacle sessions. Owns
org.freedesktop.Notifications and serves its state on $XDG_RUNTIME_DIR/cairn.sock:
one command per line, answered "ok" or "error: ..."; `watch` instead streams
the state as JSON lines. Spec: docs/superpowers/specs/2026-12-01-cairn-design.md."""
import asyncio
import fcntl
import json
import os
import subprocess
import sys
import time
from pathlib import Path

from cairn_core import Core, flag
from dbus_fast import BusType, Message, MessageType, NameFlag, RequestNameReply, Variant
from dbus_fast.aio import MessageBus
from dbus_fast.service import ServiceInterface, method, signal

NAME = "org.freedesktop.Notifications"
PATH = "/org/freedesktop/Notifications"
CAPS = ["body", "body-markup", "actions", "icon-static", "persistence"]
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
SOCK = RUNTIME / "cairn.sock"
QUIET = STATE / "notify-quiet"
MUTED = STATE / "desktop-prefs-muted"
SOUNDS = {"notify": os.environ.get("CAIRN_NOTIFY_WAV"), "alert": os.environ.get("CAIRN_ALERT_WAV")}
STAMP = RUNTIME / "notify-sound.stamp"  # shared with swaync's notify-sound-once


def muted():
    try:
        return set(MUTED.read_text().splitlines()) - {""}
    except OSError:
        return set()


def plain(hints):
    return {k: (v.value if isinstance(v, Variant) else v) for k, v in hints.items()}


def play(wav):
    """Blocking; run in a thread. Same 15 s flock'ed stamp as swaync, so a
    burst rings once."""
    if not wav:
        return
    with open(f"{STAMP}.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            last = int(STAMP.read_text().strip() or 0)
        except (OSError, ValueError):
            last = 0
        now = int(time.time())
        if now - last < 15:
            return
        STAMP.write_text(f"{now}\n")
    try:
        subprocess.run(["pw-play", wav], check=False)
    except OSError as e:
        print(f"cairnd: pw-play: {e}", file=sys.stderr)


class Notifications(ServiceInterface):
    def __init__(self, daemon):
        super().__init__(NAME)
        self.d = daemon

    @method()
    def GetCapabilities(self) -> "as":
        return CAPS

    @method()
    def Notify(self, app_name: "s", replaces_id: "u", app_icon: "s", summary: "s", body: "s",  # noqa: F821 (dbus signatures)
               actions: "as", hints: "a{sv}", expire_timeout: "i") -> "u":  # noqa: F821
        return self.d.notify(app_name, replaces_id, app_icon, summary, body, actions,
                             plain(hints), expire_timeout)

    @method()
    def CloseNotification(self, id: "u"):  # noqa: F821 (dbus signatures)
        self.d.apply(self.d.core.close(id))

    @method()
    def GetServerInformation(self) -> "ssss":  # noqa: F821 (dbus signatures)
        return ["cairn", "nixos", "1", "1.2"]

    @signal()
    def NotificationClosed(self, id, reason) -> "uu":  # noqa: F821 (dbus signatures)
        return [id, reason]

    @signal()
    def ActionInvoked(self, id, key) -> "us":  # noqa: F821 (dbus signatures)
        return [id, key]


class Daemon:
    def __init__(self):
        self.core = Core()
        self.timers = {}
        self.watchers = set()
        self.iface = Notifications(self)
        self.tasks = set()

    def frame(self):
        f = self.core.frame(QUIET.exists())
        return (json.dumps(f, separators=(",", ":"), ensure_ascii=False) + "\n").encode()

    def push(self):
        line = self.frame()
        for w in list(self.watchers):
            if w.is_closing():
                self.watchers.discard(w)
            elif w.transport.get_write_buffer_size() > 1 << 20:
                # stuck reader: drop it; its reconnect's first frame resyncs it
                self.watchers.discard(w)
                w.close()
            else:
                w.write(line)

    def apply(self, effects):
        loop = asyncio.get_running_loop()
        for kind, nid, arg in effects:
            if kind == "timer":
                old = self.timers.pop(nid, None)
                if old:
                    old.cancel()
                if arg:
                    self.timers[nid] = loop.call_later(arg, self.expire, nid)
            elif kind == "closed":
                self.iface.NotificationClosed(nid, arg)
            elif kind == "invoked":
                self.iface.ActionInvoked(nid, arg)
        self.push()

    def expire(self, nid):
        self.timers.pop(nid, None)
        self.apply(self.core.expire(nid))

    def notify(self, app, replaces, icon, summary, body, actions, hints, expire):
        nid, effects = self.core.notify(app, replaces, icon, summary, body, actions, hints, expire,
                                        now=time.time())
        sound = self.core.sound_for(nid, QUIET.exists(), muted())
        if sound:
            task = asyncio.ensure_future(asyncio.to_thread(play, SOUNDS[sound]))
            self.tasks.add(task)
            task.add_done_callback(self.tasks.discard)
            task.add_done_callback(log_failure)
        self.apply(effects)
        return nid

    def command(self, words):
        cmd, args, c = words[0], words[1:], self.core
        if cmd == "dismiss":
            return c.dismiss(int(args[0]))
        if cmd == "action":
            if len(args) < 2:
                raise IndexError("action needs ID KEY")
            return c.action(int(args[0]), " ".join(args[1:]))
        if cmd == "clear":
            return c.clear(" ".join(args) if args else None)
        if cmd == "dnd":
            return c.set_dnd(flag(c.dnd, args[0]))
        if cmd == "center":
            return c.set_center(flag(c.center, args[0]))
        if cmd == "read-all":
            return c.read_all()
        if cmd == "quiet":
            if flag(QUIET.exists(), args[0]):
                QUIET.parent.mkdir(parents=True, exist_ok=True)
                QUIET.touch()
            else:
                QUIET.unlink(missing_ok=True)
            return []
        raise ValueError(f"unknown command {cmd!r}")

    async def client(self, reader, writer):
        try:
            words = (await reader.readline()).decode(errors="replace").split()
            if words == ["watch"]:
                writer.write(self.frame())
                self.watchers.add(writer)
                while await reader.read(4096):  # until the watcher hangs up
                    pass
                return
            try:
                self.apply(self.command(words))
                writer.write(b"ok\n")
            except (IndexError, ValueError, KeyError) as e:
                writer.write(f"error: {e}\n".encode())
            await writer.drain()
        except (ConnectionError, OSError, ValueError):  # ValueError: line over the 64 KiB limit
            pass
        finally:
            self.watchers.discard(writer)
            writer.close()
            try:
                await writer.wait_closed()
            except (ConnectionError, OSError):
                pass


def log_failure(task):
    if not task.cancelled() and task.exception():
        print(f"cairnd: sound: {task.exception()!r}", file=sys.stderr)


async def owner_of(bus, name):
    """'<unique name> (pid N)' of the name's owner, or None if the bus won't say."""
    async def ask(member, arg):
        reply = await bus.call(Message(destination="org.freedesktop.DBus",
                                       path="/org/freedesktop/DBus",
                                       interface="org.freedesktop.DBus",
                                       member=member, signature="s", body=[arg]))
        if reply.message_type == MessageType.ERROR:
            raise RuntimeError(reply.error_name)
        return reply.body[0]
    try:
        unique = await ask("GetNameOwner", name)
        return f"{unique} (pid {await ask('GetConnectionUnixProcessID', unique)})"
    except (RuntimeError, OSError, EOFError, IndexError):  # best-effort diagnostics only
        return None


async def main():
    d = Daemon()
    bus = await MessageBus(bus_type=BusType.SESSION).connect()
    bus.export(PATH, d.iface)
    reply = await bus.request_name(NAME, NameFlag.DO_NOT_QUEUE)
    if reply != RequestNameReply.PRIMARY_OWNER:
        owner = await owner_of(bus, NAME)
        if owner:
            print(f"cairnd: {NAME} is already owned by {owner}", file=sys.stderr)
        else:
            print(f"cairnd: {NAME} is already owned (swaync running under Pinnacle?)",
                  file=sys.stderr)
        return 1
    SOCK.unlink(missing_ok=True)
    await asyncio.start_unix_server(d.client, path=str(SOCK))
    os.chmod(SOCK, 0o600)
    await bus.wait_for_disconnect()
    return 1


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
