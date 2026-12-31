-- Unit tests for the Swipes settings (swipes.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_swipes.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local failures = 0
local function test(name, fn)
    local ok, err = pcall(fn)
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
    if not ok then failures = failures + 1 end
end
local function eq(a, b, msg)
    if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local swipes = require("swipes")
swipes.PATH = os.tmpname()
os.remove(swipes.PATH)

test("every gesture has a default that is a known action", function()
    local known = {}
    for _, a in ipairs(swipes.ACTIONS) do known[a.id] = true end
    eq(#swipes.GESTURES, 11)
    for _, g in ipairs(swipes.GESTURES) do
        assert(known[swipes.DEFAULTS[g.id]], g.id .. " default is not an action")
    end
end)

test("missing file gives the defaults", function()
    swipes.reset()
    eq(swipes.get("pad_up"), "next_tag")
    eq(swipes.get("hold"), "lock")
    eq(swipes.get("edge_left"), "go_left")
end)

test("clean drops unknown gestures and unknown actions", function()
    local t = swipes.clean({ pad_up = "mute", pad_down = "bogus", nonsense = "launcher" })
    eq(t.pad_up, "mute")
    eq(t.pad_down, "prev_tag")
    eq(t.nonsense, nil)
end)

test("an old file's untouched edges move to the new defaults, once", function()
    local t = swipes.clean({ edge_left = "recall", edge_right = "notifications", pad_left = "panel" })
    eq(t.edge_left, "go_left"); eq(t.edge_right, "go_right"); eq(t.pad_left, "panel")
    eq(swipes.clean({ edge_right = "mute" }).edge_right, "mute")
    swipes.reset()
    swipes.set("edge_right", "notifications")
    swipes.reset()
    eq(swipes.get("edge_right"), "notifications")
    os.remove(swipes.PATH)
end)

test("set persists and survives a reload; rejects bad input", function()
    swipes.reset()
    eq(swipes.set("pinch_out", "panel"), true)
    eq(swipes.set("pinch_out", "bogus"), false)
    eq(swipes.set("bogus", "panel"), false)
    swipes.reset()
    eq(swipes.get("pinch_out"), "panel")
    eq(swipes.get("pinch_in"), "panel")
end)

test("next_action wraps both ways and recovers from an unknown current", function()
    eq(swipes.next_action("launcher", 1), "panel")
    eq(swipes.next_action("launcher", -1), "none")
    eq(swipes.next_action("none", 1), "launcher")
    eq(swipes.next_action("bogus", 1), "panel")
end)

test("label", function()
    eq(swipes.label("prev_tag"), "Previous tag")
    eq(swipes.label("bogus"), "?")
end)

os.remove(swipes.PATH)
os.exit(failures == 0 and 0 or 1)
