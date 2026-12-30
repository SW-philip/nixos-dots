-- Unit tests for the rail clock's calendar.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_calendar.lua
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

local cal = require("rail.calendar")
local dir = os.tmpname()
os.remove(dir)
cal.path = dir .. "/new/calendar.txt"
cal.linked = dir .. "/new/calendar.tsv"
local function type_in(ui, s) for _, c in utf8.codes(s) do cal.key(ui, c) end end
local function put(s) local f = assert(io.open(cal.path, "w")); f:write(s); f:close() end
local function get() local f = assert(io.open(cal.path)); local s = f:read("a"); f:close(); return s end

test("days and months step across year ends, short months and clock changes", function()
    eq(cal.shift("2026-12-31", 1), "2027-01-01")
    eq(cal.shift("2027-03-13", 1), "2027-03-14"); eq(cal.shift("2027-03-14", 1), "2027-03-15")
    eq(cal.shift_month("2027-01-31", 1), "2027-02-28")
    eq(cal.shift_month("2028-01-31", 1), "2028-02-29")
    eq(cal.shift_month("2026-12-30", 1), "2027-01-30")
    eq(cal.shift_month("2027-01-15", -1), "2026-12-15")
end)

test("grid: 42 days from a Sunday", function()
    local g = cal.grid("2026-12-30")
    eq(#g, 42); eq(g[1].day, "2026-11-29"); eq(g[1].inside, false)
    eq(g[3].day, "2026-12-01"); eq(g[3].inside, true); eq(g[42].day, "2027-01-09")
    eq(cal.grid("2026-11-05")[1].day, "2026-11-01", "a month starting on Sunday")
end)

test("parse: a time in front, or all day", function()
    for typed, want in pairs({
        ["18:30 dinner"] = "18:30 dinner", ["6:30pm dinner"] = "18:30 dinner", ["6 PM dinner"] = "18:00 dinner",
        ["12am bed"] = "00:00 bed", ["12:15 pm lunch"] = "12:15 lunch", ["9:05 am run"] = "09:05 run",
        ["6 eggs"] = "- 6 eggs", ["6 pmt due"] = "- 6 pmt due", ["25:00 x"] = "- 25:00 x", ["13pm x"] = "- 13pm x",
        ["  party  "] = "- party", ["18:30"] = "- 18:30",
    }) do
        local time, title = cal.parse(typed)
        eq((time or "-") .. " " .. title, want, typed)
    end
    eq(select(2, cal.parse("   ")), nil)
end)

test("typing adds an event to the picked day, making the file", function()
    local ui = cal.open()
    cal.press(ui, { day = "2026-12-31" })
    type_in(ui, " 6:30pm dïnnerx")
    cal.key(ui, 0xff08)
    eq(ui.text, "6:30pm dïnner")
    eq(cal.key(ui, 0xff0d), true)
    eq(ui.text, ""); eq(get(), "2026-12-31 18:30 dïnner\n")
    eq(ui.events["2026-12-31"][1].time, "18:30")
end)

test("delete takes two presses and leaves every other line alone", function()
    put("my notes\n2026-12-31 18:30 Dinner\n2026-12-31 Party\n2026-12-31 Party\n")
    local ui = cal.open()
    cal.press(ui, { drop = "2026-12-31 Party" })
    cal.press(ui, { month = 1 })
    cal.press(ui, { drop = "2026-12-31 Party" })
    eq(#ui.events["2026-12-31"], 3, "moving away disarms")
    eq(ui.events["2026-12-31"][1].title, "Party", "all-day first")
    cal.press(ui, { drop = "2026-12-31 Party" })
    eq(get(), "my notes\n2026-12-31 18:30 Dinner\n2026-12-31 Party\n")
end)

test("an edit made while it's open survives", function()
    put("2026-12-31 Party\n")
    local ui = cal.open()
    put("2026-12-31 Party\n2027-01-01 Nap\n")
    ui.day = "2027-01-02"
    type_in(ui, "work"); cal.press(ui, { add = true })
    eq(get(), "2026-12-31 Party\n2027-01-01 Nap\n2027-01-02 work\n")
end)

test("a failed save keeps what was typed and says so", function()
    local path = cal.path
    cal.path = "/proc/nope/calendar.txt"
    local ui = cal.open()
    type_in(ui, "work"); cal.key(ui, 0xff0d)
    cal.path = path
    eq(ui.text, "work"); eq(ui.failed ~= nil, true)
end)

test("linked calendars show once each, can't be deleted, and say when they're stale", function()
    local days, stale = cal.events({ "2026-12-31 18:30 Dinner" }, {
        "2026-12-31\t18:30\tGoogle\tdinner", "2026-12-31\t\tGoogle\tNYE", "2026-12-31\t\tProton\tNYE",
        "!\tGoogle\tthe server said 404", "junk" })
    local d = days["2026-12-31"]
    eq(#d, 2)
    eq(d[1].title, "NYE"); eq(d[1].from, "Google"); eq(d[1].line, nil)
    eq(d[2].line, "2026-12-31 18:30 Dinner")
    eq(#stale, 1); eq(stale[1], "Google isn't updating: the server said 404")
end)

test("escape clears the line first, then closes", function()
    local ui = cal.open()
    type_in(ui, "x")
    eq(cal.key(ui, 0xff1b), true); eq(ui.text, "")
    eq(cal.key(ui, 0xff1b), "close")
    eq(cal.key(ui, 0xffe1), false, "shift alone")
end)

test("times follow the clock's setting", function()
    eq(cal.time_label("00:05", false), "12:05 AM"); eq(cal.time_label("12:00", false), "12:00 PM")
    eq(cal.time_label("18:30", true), "18:30")
end)

os.execute("rm -rf '" .. dir .. "'")
if failures > 0 then os.exit(1) end
