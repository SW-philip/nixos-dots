#!/usr/bin/env python3
"""Tests for home/kid/kid-music.py. Run: python3 scripts/tests/test_kid_music.py"""
import http.server
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "home/kid/kid-music.py"
spec = importlib.util.spec_from_file_location("kid_music", SCRIPT)
km = importlib.util.module_from_spec(spec)
spec.loader.exec_module(km)


class Stub(http.server.BaseHTTPRequestHandler):
    ready, posted, library = False, [], []

    def log_message(self, *a):
        pass

    def reply(self, obj):
        body = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/":
            self.reply({"playback_ready": Stub.ready})
        elif self.path.startswith("/library/playlists"):
            self.reply({"items": Stub.library})
        elif self.path == "/auth/code":
            self.reply({"code": "ABC123"})
        elif self.path.startswith("/context/tracks"):
            self.reply({"ready": True, "length": 2, "cached": 1, "tracks": [
                {"uri": "spotify:track:a", "track": {"name": "Shake It"}},
                {"uri": "spotify:track:b", "track": None}]})
        elif self.path == "/status":
            self.reply({"paused": False, "track": {"name": "Shake It", "artist_names": ["The Wiggles"]}})

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        Stub.posted.append((self.path, self.rfile.read(n).decode()))
        self.send_response(200)
        self.end_headers()


def playlist(name, *folder):
    return {"name": name, "uri": f"spotify:playlist:{name.replace(' ', '')}", "folder": list(folder)}


def run(port, *args, **extra):
    env = dict(os.environ, KID_MUSIC_URL=f"http://127.0.0.1:{port}", **extra)
    return subprocess.run([sys.executable, str(SCRIPT), *args], env=env, capture_output=True, text=True, check=False)


class KidMusic(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv = http.server.HTTPServer(("127.0.0.1", 0), Stub)
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    def test_frames(self):
        self.assertEqual(km.frame(None, None, None)["class"], "down")
        self.assertIn("code XYZ", km.frame({"playback_ready": False}, None, "XYZ")["tooltip"])
        self.assertEqual(km.frame({"playback_ready": True}, {}, None)["class"], "stopped")
        self.assertEqual(km.frame({"playback_ready": True}, {"paused": True, "track": {"name": "a"}}, None)["class"], "paused")

    def test_unpaired_shows_the_pair_code(self):
        Stub.ready = False
        f = json.loads(run(self.port, "status").stdout)
        self.assertEqual(f["class"], "pair")
        self.assertIn("ABC123", f["tooltip"])

    def test_playing_names_the_song_and_controls_post(self):
        Stub.ready = True
        f = json.loads(run(self.port, "status").stdout)
        self.assertEqual(f["class"], "playing")
        self.assertEqual(f["tooltip"], "Shake It\nThe Wiggles")
        Stub.posted.clear()
        run(self.port, "toggle")
        run(self.port, "play", "spotify:playlist:x")
        self.assertEqual(Stub.posted[0][0], "/player/playpause")
        self.assertEqual(Stub.posted[1], ("/player/play", json.dumps({"uri": "spotify:playlist:x"})))

    def test_frame_lists_what_is_in_her_folder(self):
        Stub.ready = True
        Stub.library = [playlist("Grown Up"), playlist("Trolls", "Kiddo"),
                        playlist("Deep", "kiddo ", "Songs"), playlist("Other", "Work")]
        with tempfile.TemporaryDirectory() as tmp:
            env = {"KID_MUSIC_FOLDER": "Kiddo", "XDG_RUNTIME_DIR": tmp}
            f = json.loads(run(self.port, "status", **env).stdout)
            self.assertEqual(f["playlists"], [{"label": "Trolls", "uri": "spotify:playlist:Trolls"},
                                              {"label": "Deep", "uri": "spotify:playlist:Deep"}])
            # the listing is kept between polls rather than fetched every few seconds
            Stub.library = []
            self.assertEqual(json.loads(run(self.port, "status", **env).stdout)["playlists"], f["playlists"])

    def test_frame_carries_songs_and_play_skips_to_one(self):
        Stub.ready = True
        builtin = json.dumps([{"label": "Built in", "uri": "spotify:playlist:x"}])
        f = json.loads(run(self.port, "status", KID_MUSIC_PLAYLISTS=builtin).stdout)
        self.assertEqual(f["lists"], [{"label": "Built in", "uri": "spotify:playlist:x", "loading": True,
                                       "songs": [{"uri": "spotify:track:a", "name": "Shake It"}]}])
        Stub.posted.clear()
        run(self.port, "play", "spotify:playlist:x", "spotify:track:a")
        self.assertEqual(json.loads(Stub.posted[0][1]),
                         {"uri": "spotify:playlist:x", "skip_to_uri": "spotify:track:a"})

    def test_volume_cap_only_lowers_a_bluetooth_output(self):
        calls = []
        sink = {"node": "bluez_output.x", "volume": "Volume: 0.90"}

        def fake(*cmd):
            calls.append(cmd)
            return sink["node"] if cmd[1] == "inspect" else sink["volume"]

        real, km.run_out = km.run_out, fake
        os.environ["KID_MUSIC_VOLUME_CAP"] = "0.6"
        try:
            km.cap_volume()
            self.assertEqual(calls[-1][1:], ("set-volume", "@DEFAULT_AUDIO_SINK@", "0.6"))
            for node, volume in (("bluez_output.x", "Volume: 0.30"), ("alsa_output.y", "Volume: 0.90")):
                sink.update(node=node, volume=volume)
                calls.clear()
                km.cap_volume()
                self.assertNotIn("set-volume", [c[1] for c in calls])
        finally:
            km.run_out = real
            del os.environ["KID_MUSIC_VOLUME_CAP"]

    def test_no_folder_means_no_playlists_key(self):
        Stub.ready = True
        Stub.library = [playlist("Grown Up")]
        with tempfile.TemporaryDirectory() as tmp:
            f = json.loads(run(self.port, "status", KID_MUSIC_FOLDER="Kiddo", XDG_RUNTIME_DIR=tmp).stdout)
            self.assertNotIn("playlists", f)

    def test_daemon_down_is_a_frame_not_a_crash(self):
        r = run(1, "status")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(json.loads(r.stdout)["class"], "down")


if __name__ == "__main__":
    unittest.main()
