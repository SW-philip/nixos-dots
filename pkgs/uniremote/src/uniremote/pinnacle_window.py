from __future__ import annotations
import subprocess

APP_ID = "com.prepko.uniremote"

# Pinnacle's client API has no window pid, so the window is found by app-id: the
# toggle keeps uniremote single-instance. Centring reuses the config's own rules.lua
# maths (usable area beside the rail) so it lands where the open-time rule put it.
_SCRIPT = """
local home = os.getenv("HOME")
package.path = home .. "/.config/pinnacle/?.lua;" .. home .. "/.config/pinnacle/?/init.lua;" .. package.path
local w
for _, c in ipairs(require("pinnacle.window").get_all()) do
    if c:app_id() == "%(app_id)s" then w = c end
end
if not w then return end
local o = w:output() or require("pinnacle.output").get_focused()
local size = w:size()
if not o or not size then return end
local width = %(width)s or size.width
local r = require("rules")
local area = r.usable(o:loc(), o:logical_size(), require("monitors").side(o),
    require("rail.theme").sizes.width, require("layouts").gaps)
local x, y = r.centre(area, area, width, size.height)
w:set_geometry({ x = x, y = y, width = %(width)s })
print("uniremote-ok")
"""


def place_own_window(width: int | None = None, run=subprocess.run) -> bool:
    """Re-centre the floating uniremote window, first setting its width if given.
    `pinnacle client -e` exits 0 even when the Lua errors, hence the sentinel."""
    script = _SCRIPT % {"app_id": APP_ID, "width": "nil" if width is None else int(width)}
    try:
        done = run(["pinnacle", "client", "-e", script], capture_output=True, text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        return False
    return "uniremote-ok" in done.stdout
