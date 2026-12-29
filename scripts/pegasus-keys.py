"""Prompt for the skylineOS2 theme's API keys, check each one, and save it.

Input is hidden. Press Enter at a prompt to leave that key as it is.
"""
import getpass
import json
import os
import socket
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

CONFIG = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
SETTINGS = CONFIG / "pegasus-frontend/theme_settings/skylineOS2.json"


# urllib tries addresses one at a time, so a dead IPv6 route costs a full
# timeout per address. Put IPv4 first.
_getaddrinfo = socket.getaddrinfo
socket.getaddrinfo = lambda *a, **k: sorted(_getaddrinfo(*a, **k), key=lambda r: r[0] != socket.AF_INET)


def get(url, **params):
    """Return the decoded JSON, or None if the key was refused."""
    request = urllib.request.Request(
        f"{url}?{urllib.parse.urlencode(params)}", headers={"User-Agent": "pegasus-keys/1.0"}
    )
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        if error.code in (401, 403):
            return None
        sys.exit(f"The site answered with an error ({error.code}); nothing saved for this key.")
    except urllib.error.URLError as error:
        sys.exit(f"Could not reach the site: {error.reason}")


def save(values):
    settings = json.loads(SETTINGS.read_text()) if SETTINGS.exists() else {}
    settings.update(values)
    SETTINGS.parent.mkdir(parents=True, exist_ok=True)
    tmp = SETTINGS.with_suffix(".tmp")
    tmp.touch(mode=0o600)
    tmp.write_text(json.dumps(settings, ensure_ascii=False))
    tmp.replace(SETTINGS)


def main():
    for comm in Path("/proc").glob("[0-9]*/comm"):
        try:
            if "pegasus-fe" in comm.read_text():
                sys.exit("Close Pegasus first: it overwrites its settings when it exits.")
        except OSError:
            pass

    settings = json.loads(SETTINGS.read_text()) if SETTINGS.exists() else {}
    user = settings.get("RetroAchievements Username", "")
    user = input(f"RetroAchievements username [{user}]: ").strip() or user
    key = getpass.getpass("RetroAchievements web API key: ").strip()
    if key:
        profile = get("https://retroachievements.org/API/API_GetUserProfile.php", u=user, y=key)
        if profile and profile.get("User"):
            save({
                "RetroAchievements Username": user,
                "RetroAchievements API Key": key,
                "RA_LoggedIn": "Yes",
                "RA_Username": profile["User"],
            })
            print(f"  ok, logged in as {profile['User']}")
        else:
            print("  refused, not saved")

    key = getpass.getpass("RAWG API key: ").strip()
    if key:
        if get("https://api.rawg.io/api/games", key=key, page_size=1):
            save({"RAWG API Key": key})
            print("  ok")
        else:
            print("  refused, not saved")


main()
