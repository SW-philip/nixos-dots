"""Give every ROM in the Pegasus library its RetroAchievements game ID.

Hashes ROMs with RAHasher, asks RetroAchievements which game each hash is, and
saves the answers where the skylineOS2 theme reads them. Games that already
have an ID are skipped, so rerunning after adding ROMs only does the new ones.
"""
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

ROMS = Path(os.environ.get("ROMS_DIR", "/srv/roms"))
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
SETTINGS = CONFIG / "pegasus-frontend/theme_settings/skylineOS2.json"
API = "https://retroachievements.org/dorequest.php"
SYSTEMS = {
    "nes": ["NES"], "snes": ["SNES"], "genesis": ["MD"], "gba": ["GBA"],
    "nds": ["DS"], "n64": ["N64"], "psx": ["PS1"], "ps2": ["PS2"],
    "psp": ["PSP"], "saturn": ["SAT"], "dreamcast": ["DC"],
    "gamecube-wii": ["dolphin"],
}


# urllib tries addresses one at a time, so a dead IPv6 route costs a full
# timeout per address. Put IPv4 first.
_getaddrinfo = socket.getaddrinfo
socket.getaddrinfo = lambda *a, **k: sorted(_getaddrinfo(*a, **k), key=lambda r: r[0] != socket.AF_INET)


def pegasus_running():
    for comm in Path("/proc").glob("[0-9]*/comm"):
        try:
            if "pegasus-fe" in comm.read_text():
                return True
        except OSError:
            pass
    return False


def games(directory):
    """Yield (title, file) for each listed game whose file is on disk."""
    seen = set()
    for meta in sorted(directory.glob("*metadata.pegasus.txt")):
        title = None
        for line in meta.read_text(errors="replace").splitlines():
            key, _, value = line.partition(":")
            if key == "game":
                title = value.strip()
            elif key == "file" and title and title not in seen:
                rom = directory / value.strip()
                # Scrapes keep entries for files since unpacked or removed.
                if rom.is_file():
                    seen.add(title)
                    yield title, rom


def rom_hash(system, rom):
    if system == "dolphin":  # reads compressed discs, which RAHasher can't
        with tempfile.TemporaryDirectory() as user:
            command = ["dolphin-tool", "verify", "-u", user, "-a", "rchash", "-i", str(rom)]
            out = subprocess.run(command, capture_output=True, text=True).stdout
    else:
        out = subprocess.run(["RAHasher", system, str(rom)], capture_output=True, text=True).stdout
    match = re.search(r"\b[0-9a-f]{32}\b", out)
    return match and match.group()


def game_id(digest):
    query = urllib.parse.urlencode({"r": "gameid", "m": digest})
    request = urllib.request.Request(f"{API}?{query}", headers={"User-Agent": "pegasus-ra-ids/1.0"})
    with urllib.request.urlopen(request, timeout=20) as response:
        # IDs over a billion mark a known game whose ROM version isn't supported.
        return json.load(response).get("GameID", 0) % 1_000_000_000


def main():
    if pegasus_running():
        sys.exit("Close Pegasus first: it overwrites its settings when it exits.")
    settings = json.loads(SETTINGS.read_text()) if SETTINGS.exists() else {}
    ids, missed = {}, []
    for name, systems in SYSTEMS.items():
        for title, rom in games(ROMS / name):
            if settings.get(f"RA_ID::{title}"):
                continue
            hashes = [h for h in (rom_hash(s, rom) for s in systems) if h]
            match = next((i for i in map(game_id, hashes) if i), 0)
            if match:
                ids[f"RA_ID::{title}"] = str(match)
                print(f"{name}: {title} -> {match}", flush=True)
            else:
                missed.append(f"{name}: {title} ({'no match' if hashes else 'could not hash'})")
    # Reread: hashing takes minutes, and pegasus-keys may have saved meanwhile.
    settings = json.loads(SETTINGS.read_text()) if SETTINGS.exists() else {}
    settings.update(ids)
    SETTINGS.parent.mkdir(parents=True, exist_ok=True)
    tmp = SETTINGS.with_suffix(".tmp")
    tmp.touch(mode=0o600)
    tmp.write_text(json.dumps(settings, ensure_ascii=False))
    tmp.replace(SETTINGS)
    print(f"\n{len(ids)} added, {len(missed)} without an ID")
    print("\n".join(missed))


main()
