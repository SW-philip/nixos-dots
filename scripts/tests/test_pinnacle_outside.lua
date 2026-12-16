-- outside.lua: the clear layers that close a card when clicked.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_outside.lua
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

local function output(name)
    return { name = name, logical_size = function() return { width = 1000, height = 500 } end }
end
package.preload["snowcap.layer"] = function()
    return { anchor = { LEFT = "left", RIGHT = "right" }, zlayer = { TOP = "top" },
        keyboard_interactivity = { NONE = "none" } }
end
package.preload["pinnacle.output"] = function()
    return { get_all_enabled = function() return { output("L"), output("R") } end }
end
package.preload["snowcap.widget"] = function() return {} end
package.preload["monitors"] = function() return { side = function(o) return o.name == "R" and "right" or "left" end } end
package.preload["rail.theme"] = function() return { sizes = { width = 40 } } end
local placed = {} -- name → { args, cb }, answered by land()
package.preload["place"] = function()
    return function(args, cb) placed[args.output] = { args = args, cb = cb } end
end
local outside = require("outside")

local live = 0
local function land(name, fails)
    if fails then return placed[name].cb(nil) end
    live = live + 1
    placed[name].cb({ close = function() live = live - 1 end })
end

test("the card waits for its own output's cover only", function()
    local ready = 0
    local drop = outside.guard("R", "top", function() end, function() ready = ready + 1 end)
    land("L"); eq(ready, 0)
    land("R"); eq(ready, 1)
    eq(placed.L.args.anchor, "right"); eq(placed.R.args.anchor, "left")
    drop(); eq(live, 0)
end)

test("a click on either output closes the card and every cover", function()
    local closed = 0
    outside.guard("L", "top", function() closed = closed + 1 end, function() end)
    land("L"); land("R")
    placed.R.args.program:update("out")
    eq(closed, 1); eq(live, 0)
end)

test("a cover that arrives after the card has gone is closed", function()
    local drop = outside.guard("L", "top", function() end, function() end)
    land("L"); drop(); land("R")
    eq(live, 0)
end)

test("a cover that can't be placed doesn't stop the card", function()
    local ready = false
    local drop = outside.guard("L", "top", function() end, function() ready = true end)
    land("L", true); eq(ready, true)
    drop()
end)

test("opening a card closes the one before", function()
    local first, second = 0, 0
    outside.guard("L", "top", function() first = first + 1 end, function() end)
    land("L"); land("R")
    outside.guard("L", "top", function() second = second + 1 end, function() end)
    eq(first, 1); eq(live, 0)
    land("L"); land("R")
    outside.dismiss(); eq(second, 1); eq(live, 0)
    outside.dismiss(); eq(second, 1)
end)

if failures > 0 then os.exit(1) end
