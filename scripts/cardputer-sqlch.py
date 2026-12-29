#!/usr/bin/env python3
"""Write the sqlch library's MP3 stations to the Cardputer's card as sqlch.txt.

Usage: cardputer-sqlch.py <card mount point>

The firmware decodes MP3 only, so each station is asked what it sends.
"""
import concurrent.futures
import json
import pathlib
import socket
import ssl
import sys
import urllib.parse

LIBRARY = pathlib.Path.home() / ".local/share/sqlch/library.json"


def is_mp3(url, hops=4):
    u = urllib.parse.urlsplit(url)
    tls = u.scheme == "https"
    path = (u.path or "/") + (f"?{u.query}" if u.query else "")
    try:
        sock = socket.create_connection((u.hostname, u.port or (443 if tls else 80)), 8)
        if tls:
            sock = ssl.create_default_context().wrap_socket(sock, server_hostname=u.hostname)
        with sock, sock.makefile("rb") as reply:
            sock.sendall(f"GET {path} HTTP/1.0\r\nHost: {u.hostname}\r\nUser-Agent: sqlch-radio\r\n\r\n".encode())
            status = reply.readline().split()[1:2]
            headers = {}
            while (line := reply.readline().decode("latin-1").strip()):
                name, _, value = line.partition(":")
                headers[name.lower()] = value.strip()
    except (OSError, ValueError):
        return False
    if status and status[0].startswith(b"3") and hops and "location" in headers:
        return is_mp3(urllib.parse.urljoin(url, headers["location"]), hops - 1)
    return status == [b"200"] and headers.get("content-type", "").lower().startswith(("audio/mpeg", "audio/mp3"))


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    stations = json.loads(LIBRARY.read_text())["stations"]
    if isinstance(stations, dict):
        stations = list(stations.values())
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        playable = [s for s, ok in zip(stations, pool.map(lambda s: is_mp3(s["url"]), stations)) if ok]
    lines = sorted((f"{s['name']}\t{s['url']}\n" for s in playable), key=str.lower)
    pathlib.Path(sys.argv[1], "sqlch.txt").write_text("".join(lines))
    print(f"{len(lines)} of {len(stations)} stations written")


if __name__ == "__main__":
    main()
