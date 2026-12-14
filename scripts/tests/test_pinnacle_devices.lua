-- Unit tests for the Input settings (devices.lua) and the panel's Input section.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_devices.lua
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

local dv = require("devices")
dv.PATH = os.tmpname()
os.remove(dv.PATH)

test("every default is one of its choices", function()
    for key, v in pairs(dv.DEFAULTS) do assert(dv.valid(key, v), key) end
    for key in pairs(dv.CHOICES) do assert(dv.DEFAULTS[key], key .. " has no default") end
end)

test("defaults match an untouched Pinnacle: 500 ms, 25 a second", function()
    dv.reset()
    eq(dv.get("delay"), "500"); eq(dv.get("rate"), "25"); eq(dv.get("tap"), "off")
end)

test("set writes, a fresh read gets it back; junk is refused", function()
    dv.reset()
    assert(dv.set("tap", "on"))
    assert(not dv.set("tap", "maybe"))
    assert(not dv.set("bogus", "on"))
    dv.reset()
    eq(dv.get("tap"), "on")
end)

test("a hand-edited file keeps what's valid", function()
    local f = assert(io.open(dv.PATH, "w"))
    f:write('return { rate = "40", delay = "7", extra = "x" }')
    f:close()
    dv.reset()
    eq(dv.get("rate"), "40"); eq(dv.get("delay"), "500"); eq(dv.all().extra, nil)
end)

test("step stops at the ends", function()
    eq(dv.step("rate", "25", 1), "30")
    eq(dv.step("rate", "50", 1), nil)
    eq(dv.step("pad_speed", "-0.6", -1), nil)
end)

test("every speed has a label", function()
    for _, v in ipairs(dv.CHOICES.pad_speed) do assert(dv.SPEED_LABELS[v], v) end
end)

local sections = require("panel.sections")

test("input section sits after display", function()
    local list = sections.list({})
    for i, s in ipairs(list) do if s.id == "input" then eq(list[i - 1].id, "display") end end
end)

local function headings(rows)
    local h = {}
    for _, r in ipairs(rows) do if r.kind == "heading" then h[#h + 1] = r.text end end
    return table.concat(h, ",")
end

test("input rows: keyboard always, touchpad and mouse only when present", function()
    local t = dv.clean(nil)
    eq(headings(sections.rows("input", { input = t, has = {}, errors = {} }, {})), "Keyboard")
    eq(headings(sections.rows("input", { input = t, has = { touchpad = true, mouse = true }, errors = {} }, {})),
        "Keyboard,Touchpad,Mouse")
end)

test("input press: a choice and a step become a device change; junk is dropped", function()
    local st = { input = dv.clean({ rate = "50" }) }
    local act = sections.press({ act = "dev", key = "caps", value = "escape" }, st, {})
    eq(act.device.key, "caps"); eq(act.device.value, "escape")
    eq(sections.press({ act = "dev", key = "caps", value = "shift" }, st, {}), nil)
    eq(sections.press({ act = "dev_step", key = "rate", dir = -1 }, st, {}).device.value, "40")
    eq(sections.press({ act = "dev_step", key = "rate", dir = 1 }, st, {}), nil)
    eq(sections.press({ act = "dev_step", key = "rate", dir = 3 }, st, {}), nil)
end)

test("toggle rows send the other state", function()
    local rows = sections.rows("input", { input = dv.clean(nil), has = { touchpad = true }, errors = {} }, {})
    for _, r in ipairs(rows) do
        if r.label == "Tap to click" then
            for _, o in ipairs(r.options) do
                if o.label == "On" then eq(o.msg.value, "on") else eq(o.msg, nil) end
            end
        end
    end
end)

os.remove(dv.PATH)
if failures > 0 then os.exit(1) end
