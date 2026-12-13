-- Unit tests for the auto-rotation rule (iio.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_iio.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local iio = require("iio")

local log = {}
local r = iio.rotator(function(t) log[#log + 1] = t end)
local function expect(name, want)
    local got = table.concat(log, " ")
    log = {}
    if got ~= want then
        print("FAIL " .. name .. ": expected '" .. want .. "', got '" .. got .. "'")
        os.exit(1)
    end
    print("ok   " .. name)
end

r.orientation("left-up")
expect("nothing turns before the cover state is known", "")
r.cover(true)
r.orientation("right-up")
expect("cover on stays landscape", "normal")
r.cover(false)
expect("detaching applies how it is being held", "270")
r.orientation("left-up")
r.orientation("left-up")
r.orientation("bottom-up")
expect("follows each turn once", "90 180")
r.lock(true)
r.orientation("normal")
expect("locked holds the current turn", "")
r.lock(false)
expect("unlocking catches up", "normal")
r.lock(true)
r.orientation("left-up")
r.cover(true)
r.cover(false)
expect("a lock does not turn the screen after a reattach", "")

local lines = {
    { "=== Has accelerometer (orientation: left-up, tilt: vertical)", "left-up" },
    { "    Accelerometer orientation changed: bottom-up", "bottom-up" },
    { "    Tilt changed: tilted-down", nil },
    { "=== Has accelerometer (orientation: undefined, tilt: undefined)", nil },
}
for _, l in ipairs(lines) do
    if iio.parse(l[1]) ~= l[2] then
        print("FAIL parse: " .. l[1])
        os.exit(1)
    end
end
print("ok   reads monitor-sensor lines")
