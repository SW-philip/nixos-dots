#!/usr/bin/env python3
"""sqlch-http-bridge <port> <self> [<peer>=<ip> ...]: HTTP door to sqlch's control socket.

Loopback (the Firefox startpage) gets everything; peers on the tailnet reach the
same port to read /status and send /command. /fleet gathers every host's status
so the startpage can show what plays anywhere, a /command body naming another
host is forwarded to that host's bridge, and /handoff moves playback between hosts.
"""
import ipaddress
import json
import os
import socket
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
SELF = sys.argv[2]
PEERS = dict(a.split("=", 1) for a in sys.argv[3:])
SOCK = os.path.join(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"), "sqlch", "control.sock")
TAILNET = ipaddress.ip_network("100.64.0.0/10")
PEER_TIMEOUT = 1.5
# Starting a stream waits on the network; a short timeout would report a failed
# handoff for a station that is in fact starting.
PLAY_TIMEOUT = 10.0
SEEK_WAIT = 10.0


def sqlch(msg, timeout=2.0):
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(timeout)
        s.connect(SOCK)
        s.sendall((json.dumps(msg) + "\n").encode())
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk
    return json.loads(buf.decode("utf-8", errors="replace"))


def peer(host, path, body=None, timeout=PEER_TIMEOUT):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(f"http://{PEERS[host]}:{PORT}{path}", data=data,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def run_on(host, msg, timeout=PEER_TIMEOUT):
    if host == SELF:
        return sqlch(msg, max(timeout, 2.0))
    # The peer's bridge runs a body without "host" on its own sqlch.
    return peer(host, "/command", msg, timeout + 1.0)


def status_of(host):
    try:
        return sqlch({"cmd": "status"}) if host == SELF else peer(host, "/status")
    except (OSError, ValueError) as e:
        return {"ok": False, "error": str(e)}


def fleet():
    hosts = [SELF, *PEERS]
    with ThreadPoolExecutor(len(hosts)) as ex:
        return {"self": SELF, "hosts": dict(zip(hosts, ex.map(status_of, hosts)))}


def handoff(src, dst):
    st = status_of(src)
    cur = st.get("current")
    if not cur:
        return {"ok": False, "error": f"nothing playing on {src}"}
    item = cur.get("item") or {}
    if cur.get("type") == "station":
        r = run_on(dst, {"cmd": "play", "query": item.get("id") or item.get("name", "")}, PLAY_TIMEOUT)
    else:
        r = run_on(dst, {"cmd": "play_item", "item": item}, PLAY_TIMEOUT)
    if not r.get("ok"):
        return {"ok": False, "error": f"{dst} could not play it: {r.get('error', 'unknown')}"}
    # Stop the source only once the target took over, so a failed handoff never
    # leaves both silent.
    stopped = run_on(src, {"cmd": "stop"})
    pos = st.get("position")
    if cur.get("type") != "station" and pos:
        # mpv rejects a seek until the file is loaded; wait for a playhead.
        deadline = time.monotonic() + SEEK_WAIT
        while time.monotonic() < deadline:
            if status_of(dst).get("position") is not None:
                run_on(dst, {"cmd": "seek", "pos": pos})
                break
            time.sleep(0.5)
    resp = {"ok": True, "from": src, "to": dst}
    if not stopped.get("ok"):
        resp["warning"] = f"{src} did not stop: {stopped.get('error', 'unknown')}"
    return resp


class H(BaseHTTPRequestHandler):
    def _send(self, code, body):
        b = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", len(b))
        self.end_headers()
        self.wfile.write(b)

    def _local(self):
        return ipaddress.ip_address(self.client_address[0]).is_loopback

    def _allowed(self):
        # Bound on all interfaces with the port opened on tailscale0 only; this
        # keeps a LAN client out even if the firewall rule ever widens.
        addr = ipaddress.ip_address(self.client_address[0])
        if addr.is_loopback or addr in TAILNET:
            return True
        self._send(403, {"ok": False, "error": "forbidden"})
        return False

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

    def do_GET(self):
        if not self._allowed():
            return
        if self.path == "/status":
            try:
                self._send(200, sqlch({"cmd": "status"}))
            except (OSError, ValueError) as e:
                self._send(503, {"ok": False, "error": str(e)})
        elif self.path == "/fleet" and self._local():
            self._send(200, fleet())
        else:
            self._send(404, {"error": "not found"})

    def do_POST(self):
        if not self._allowed():
            return
        if self.path == "/handoff" and self._local():
            try:
                n = int(self.headers.get("Content-Length", 0))
                msg = json.loads(self.rfile.read(n))
                src, dst = msg.get("from", SELF), msg.get("to")
                hosts = {SELF, *PEERS}
                if src not in hosts or dst not in hosts or src == dst:
                    self._send(400, {"ok": False, "error": f"bad handoff {src} -> {dst}"})
                else:
                    self._send(200, handoff(src, dst))
            except (OSError, ValueError) as e:
                self._send(503, {"ok": False, "error": str(e)})
            return
        if self.path != "/command":
            self._send(404, {"error": "not found"})
            return
        try:
            n = int(self.headers.get("Content-Length", 0))
            msg = json.loads(self.rfile.read(n))
            host = msg.pop("host", SELF)
            if host == SELF:
                self._send(200, sqlch(msg))
            elif host in PEERS and self._local():
                self._send(200, peer(host, "/command", msg))
            else:
                self._send(400, {"ok": False, "error": f"unknown host {host}"})
        except (OSError, ValueError) as e:
            self._send(503, {"ok": False, "error": str(e)})

    def log_message(self, *_):
        pass


ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
