-- Unit tests for the reader-warmth switch (warmth.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_warmth.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local run = os.tmpname()
os.remove(run)
assert(os.execute("mkdir -p " .. run))
local getenv = os.getenv
os.getenv = function(k) if k == "XDG_RUNTIME_DIR" then return run end return getenv(k) end

local spawned = {}
local focused = { app_id = function() return "luajit-2.1" end, title = function() return "KOReader" end }
package.loaded["pinnacle.output"] = { get_by_name = function() return {} end }
package.loaded["pinnacle.process"] = { spawn = function(_, _, verb) spawned[#spawned + 1] = verb end }
package.loaded["pinnacle.window"] = { get_focused = function() return focused end, connect_signal = function() end }

local warmth = require("warmth")
local function expect(name, want, got)
    if got ~= want then
        print("FAIL " .. name .. ": expected " .. tostring(want) .. ", got " .. tostring(got))
        os.exit(1)
    end
    print("ok   " .. name)
end
local function log() local s = table.concat(spawned, " "); spawned = {}; return s end

expect("no switch before setup", nil, warmth.enabled())
warmth.setup()
expect("on by default", true, warmth.enabled())
expect("setup warms a focused reader", "start", log())
warmth.set_enabled(false)
expect("switched off", false, warmth.enabled())
expect("switching off cools the screen", "stop", log())
warmth.setup()
expect("stays off across a reload", false, warmth.enabled())
expect("a focused reader stays cool while off", "stop", log())
warmth.set_enabled(true)
expect("switching on warms the focused reader", "start", log())
os.execute("rm -rf " .. run)
