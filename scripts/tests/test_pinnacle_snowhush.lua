-- Unit tests for snowhush.lua's pure parts.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_snowhush.lua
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

local sh = require("snowhush")
local DAY = "2026-12-10"

test("kind: snow, rain, storms rain, the rest nothing", function()
    local k, i = sh.kind({ class = "weather snow snow-heavy" })
    eq(k, "snow"); eq(i, "heavy")
    eq(sh.kind({ class = "weather storm storm-medium" }), "rain")
    eq(sh.kind({ class = "weather rain rain-light" }), "rain")
    eq(sh.kind({ class = "weather cloud cloud-heavy" }), nil)
    eq(sh.kind({ class = "weather error" }), nil)
end)

test("settings: mode, strength, no melting, seasons skipped", function()
    local s = sh.settings("rain", "heavy", { year = 2026, month = 12 })
    assert(s:find("mode=2\n", 1, true)); assert(s:find("intensity=80\n", 1, true))
    assert(s:find("meltSnow=0\n", 1, true)); assert(s:find("wallpaperDepth=0\n", 1, true))
    assert(s:find("newYearSkipped=2026\n", 1, true))
    assert(s:find("fallingOpacity=" .. sh.RAIN_OPACITY .. "\n", 1, true), "rain drawn stronger")
    local jan = sh.settings("snow", "odd", { year = 2027, month = 1 })
    assert(jan:find("mode=0\n", 1, true)); assert(jan:find("intensity=55\n", 1, true))
    assert(jan:find("newYearSkipped=2026\n", 1, true), "January belongs to last year's season")
    assert(jan:find("fallingOpacity=100\n", 1, true), "snow as drawn")
end)

test("next: starts once a day per kind", function()
    eq(sh.next({ ran = {} }, "snow", DAY, 0, false), "start")
    eq(sh.next({ day = DAY, ran = { snow = true } }, "snow", DAY, 0, false), nil)
    eq(sh.next({ day = DAY, ran = { snow = true } }, "rain", DAY, 0, false), "start")
    eq(sh.next({ day = "2026-12-09", ran = { snow = true } }, "snow", DAY, 0, false), "start")
    eq(sh.next({ ran = {} }, nil, DAY, 0, false), nil)
end)

test("next: falls a while, then hushes; snow lies till the day ends", function()
    local s = { day = DAY, ran = { snow = true }, run = { kind = "snow", started = 100, hushed = false, day = DAY } }
    eq(sh.next(s, "snow", DAY, 100 + sh.FALL - 1, true), nil)
    eq(sh.next(s, "snow", DAY, 100 + sh.FALL, true), "hush")
    s.run.hushed = true
    eq(sh.next(s, nil, DAY, 100 + 99999, true), nil, "the weather clearing leaves the snow")
    eq(sh.next(s, nil, "2026-12-11", 100 + 99999, true), "stop")
    eq(sh.next(s, "snow", DAY, 200, false), "forget")
end)

test("next: rain's drops dry up; a new kind takes over", function()
    local s = { day = DAY, ran = { rain = true }, run = { kind = "rain", started = 0, hushed = true, day = DAY } }
    eq(sh.next(s, "rain", DAY, sh.FALL + sh.RAIN_STAYS - 1, true), nil)
    eq(sh.next(s, "rain", DAY, sh.FALL + sh.RAIN_STAYS, true), "stop")
    eq(sh.next(s, "snow", DAY, 10, true), "stop", "snow after rain")
    s.ran.snow = true
    eq(sh.next(s, "snow", DAY, 10, true), nil, "but not a kind already had today")
end)

test("report: rail out of the work area, active windows front to back", function()
    local r = sh.report({ { name = "DP-1", x = 0, y = 0, w = 1920, h = 1080, side = "left" },
        { name = "DP-2", x = 1920, y = 0, w = 1920, h = 1080, side = "right" } }, {
        { id = 3, app_id = "a", x = 0, y = 0, w = 10, h = 10, active = true },
        { id = 1, active = false },
        { id = 2, app_id = "b", x = 0, y = 0, w = 10, h = 10, active = true, floating = true },
        { id = 5, app_id = "c", x = 0, y = 0, w = 10, h = 10, active = true, focused = true, fullscreen = true },
    }, 52)
    eq(r.screens[1].ax, 52); eq(r.screens[1].aw, 1868)
    eq(r.screens[2].ax, 1920); eq(r.screens[2].aw, 1868)
    eq(#r.windows, 3); eq(r.windows[1].id, "5"); eq(r.windows[2].id, "2"); eq(r.windows[3].id, "3")
    eq(r.windows[1].full, true); eq(r.elsewhere[1], "1"); eq(r.moving, false)
end)

test("report: leaf corners and the border around them", function()
    local leaf = { radius = { top_left = 24, top_right = 6, bottom_right = 24, bottom_left = 6 }, thickness = 4 }
    local r = sh.report({}, {
        { id = 1, app_id = "a", x = 100, y = 100, w = 500, h = 400, active = true },
        { id = 2, app_id = "b", x = 0, y = 0, w = 1920, h = 1080, active = true, focused = true, fullscreen = true },
    }, 52, leaf)
    local w = r.windows[2]
    eq(w.x, 96); eq(w.y, 96); eq(w.w, 508); eq(w.h, 408)
    eq(w.radius, 28); eq(w.radius_right, 10)
    eq(r.windows[1].radius, 0); eq(r.windows[1].x, 0)
    sh.EDGE = 10
    eq(sh.report({}, { { id = 1, x = 0, y = 0, w = 9, h = 9, active = true } }, 0, leaf).windows[1].radius_right, 20)
    sh.EDGE = 0
end)

test("report: a window with its own card (sqlch) is the card", function()
    local leaf = { radius = { top_left = 24, top_right = 6, bottom_right = 24, bottom_left = 6 }, thickness = 4 }
    local w = sh.report({}, { { id = 1, x = 100, y = 100, w = 400, h = 600, active = true, card = true } }, 0, leaf).windows[1]
    eq(w.x, 102); eq(w.y, 102); eq(w.w, 388); eq(w.h, 588)
    eq(w.radius, 18); eq(w.radius_right, 18)
end)

if failures > 0 then os.exit(1) end
