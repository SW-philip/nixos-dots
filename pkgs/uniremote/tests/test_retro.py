import json
import socket
import threading

import pytest
from uniremote.api import RetroAPI
from uniremote.status import retro_status


class FakeDaemon:
    """Accepts connections and answers each line with the next canned reply."""

    def __init__(self, replies):
        self.replies = list(replies)
        self.requests = []
        self.srv = socket.socket()
        self.srv.bind(("127.0.0.1", 0))
        self.srv.listen(2)
        self.port = self.srv.getsockname()[1]
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self):
        while True:
            try:
                conn, _ = self.srv.accept()
            except OSError:
                return
            f = conn.makefile("rwb")
            for line in f:
                self.requests.append(json.loads(line))
                reply = self.replies.pop(0)
                if reply is None:  # drop the connection mid-request
                    break
                f.write(json.dumps(reply).encode() + b"\n")
                f.flush()
            conn.close()


@pytest.fixture
def daemon():
    made = []

    def make(*replies):
        d = FakeDaemon(replies)
        made.append(d)
        return d
    yield make
    for d in made:
        d.srv.close()


def test_commands_serialise(daemon):
    d = daemon({"ok": True}, {"ok": True}, {"ok": True})
    api = RetroAPI("127.0.0.1", d.port)
    api.key("KEY_ENTER")
    api.move(3, -4)
    api.launch("desktop")
    assert d.requests == [
        {"cmd": "key", "name": "KEY_ENTER"},
        {"cmd": "move", "dx": 3, "dy": -4},
        {"cmd": "launch", "app": "desktop"},
    ]


def test_error_reply_raises(daemon):
    api = RetroAPI("127.0.0.1", daemon({"ok": False, "error": "menu not reachable"}).port)
    with pytest.raises(RuntimeError, match="menu not reachable"):
        api.quit()


def test_reconnects_once_after_dropped_connection(daemon):
    d = daemon({"ok": True}, None, {"ok": True})
    api = RetroAPI("127.0.0.1", d.port)
    api.key("KEY_UP")
    api.key("KEY_DOWN")  # first attempt is dropped, the retry gets the third reply
    assert [r["name"] for r in d.requests] == ["KEY_UP", "KEY_DOWN", "KEY_DOWN"]


def test_unreachable_raises_oserror():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    with pytest.raises(OSError):
        RetroAPI("127.0.0.1", port).key("KEY_UP")


def test_status_line(daemon):
    d = daemon({"ok": True, "app": None}, {"ok": True, "app": "Desktop"})
    api = RetroAPI("127.0.0.1", d.port)
    assert retro_status(api).line == "menu"
    assert retro_status(api).line == "playing Desktop"


def test_status_offline_when_unreachable():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    st = retro_status(RetroAPI("127.0.0.1", port))
    assert st.online is False and st.name == "Retro"
