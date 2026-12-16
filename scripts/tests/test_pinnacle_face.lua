-- Unit tests for the rail's clock faces.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_face.lua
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

local face = require("rail.face")
local P = { SPOT = "#110000", MOON = "#220000", SUN = "#330000", HAZE = "#440000", HORIZON = "#550000",
    LIGHT = "#660000" }

test("hour: 24-hour pads, 12-hour wraps noon and midnight", function()
    eq(face.hour(15, true), "15"); eq(face.hour(3, true), "03")
    eq(face.hour(15, false), "3"); eq(face.hour(0, false), "12"); eq(face.hour(12, false), "12")
end)

test("kind: unknown or missing means digits", function()
    eq(face.kind("hands"), "hands"); eq(face.kind("rings"), "rings"); eq(face.kind("binary"), "binary")
    eq(face.kind("glance"), "glance"); eq(face.kind(nil), "glance"); eq(face.kind("nonsense"), "glance")
end)

test("draw: digits need no picture", function()
    eq(face.draw("glance", 3, 0, P), nil)
end)

test("draw: each face uses the palette and moves with the time", function()
    for _, k in ipairs({ "rings", "hands", "binary" }) do
        local a, b = face.draw(k, 3, 0, P), face.draw(k, 9, 41, P)
        assert(a and b and a ~= b, k)
        assert(b:find("#110000", 1, true) or b:find("#220000", 1, true), k)
    end
end)

test("draw: the hands point where the time says", function()
    -- 3:00 on a 160 px face: the minute hand straight up, the hour hand to the right
    local s = face.draw("hands", 3, 0, P)
    assert(s:find("line 80,80 80,18", 1, true), s)
    assert(s:find("line 80,80 120,80", 1, true), s)
end)

test("path: one file per face, time and palette", function()
    local a = face.path("/c", "hands", 3, 5, P)
    assert(a:match("^/c/clock%-hands%-0305%-%x+%.png$"), a)
    local other = { SPOT = "#999999" }
    for k, v in pairs(P) do other[k] = other[k] or v end
    assert(face.path("/c", "hands", 3, 5, other) ~= a)
end)

test("hold: the previous picture stays up while the next one is drawn", function()
    local held = {}
    assert(face.hold(held, "hands", "/c/0900.png", false) == nil, "nothing drawn yet")
    assert(face.hold(held, "hands", "/c/0900.png", true) == "/c/0900.png")
    assert(face.hold(held, "hands", "/c/0901.png", false) == "/c/0900.png")
    assert(face.hold(held, "rings", "/c/r0901.png", false) == nil, "another face is not stood in")
    assert(face.hold(held, "hands", "/c/0901.png", true) == "/c/0901.png")
end)

os.exit(failures == 0 and 0 or 1)
