-- Unit tests for Horizon's app logos (logos.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_logos.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local logos = require("logos")

local function check(name, ok, why)
    if not ok then print("FAIL " .. name .. ": " .. (why or "")); os.exit(1) end
    print("ok   " .. name)
end

check("the main group's Icon", logos.icon_name("[Desktop Entry]\nName=Zen\nIcon=zen-browser\n") == "zen-browser")
check("an action's Icon doesn't count",
    logos.icon_name("[Desktop Action new]\nIcon=other\n[Desktop Entry]\nIcon=firefox\n") == "firefox")
check("no Icon, no name", logos.icon_name("[Desktop Entry]\nName=x\nIcon=\n") == nil)
check("a key is stable and short", logos.key("/a/b.svg") == logos.key("/a/b.svg") and #logos.key("/a/b.svg") == 8)
check("and differs by source", logos.key("/a/b.svg") ~= logos.key("/a/c.svg"))
check("an unknown app has no logo", logos.get("no-such-app-anywhere", {}) == nil)
