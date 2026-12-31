-- Unit tests for tablet mode's two-window rule (tablet.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_tablet.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local tablet = require("tablet")

local function expect(name, got, want)
    if got ~= want then
        print("FAIL " .. name .. ": expected '" .. want .. "', got '" .. got .. "'")
        os.exit(1)
    end
    print("ok   " .. name)
end
local function join(t) return table.concat(t, " ") end

local function yes() return true end
local c = tablet.core()
c.seen(1); c.seen(2)
expect("two sharers fit", join(c.overflow({ 1, 2 }, yes)), "")
c.seen(3)
expect("a third parks the least recently used", join(c.overflow({ 1, 2, 3 }, yes)), "1")
c.seen(1)
expect("using a window protects it", join(c.overflow({ 1, 2, 3 }, yes)), "2")
expect("a window never focused goes first", join(c.overflow({ 9, 1, 3 }, yes)), "9")
local function not3(id) return id ~= 3 end
c.seen(3)
expect("an app that doesn't share takes the screen", join(c.overflow({ 1, 2, 3 }, not3)), "1 2")
c.seen(1)
expect("and is not kept beside one that does", join(c.overflow({ 1, 3 }, not3)), "3")
expect("sharing apps", tostring(tablet.shares("com.mitchellh.ghostty")) .. " " .. tostring(tablet.shares("nemo"))
    .. " " .. tostring(tablet.shares("floorp")), "true true false")

c.park(2, "1"); c.park(5, "2"); c.park(6, "1")
expect("a swipe takes the one waiting longest", tostring(c.recall("1")), "2")
expect("closing brings back the latest", tostring(c.latest("1")), "6")
expect("closing never pulls from another tag", tostring((c.latest("4"))), "nil")
expect("a swipe on an empty tag takes any", tostring(c.recall("4")), "2")
c.unpark(2)
expect("unparked is forgotten", tostring(c.recall("1")), "6")
c.gone(6)
expect("closed is forgotten", tostring(c.recall("1")), "5")

local d = tablet.core()
d.load("7 3\n8 1\n")
expect("parked windows survive a reload", d.dump(), "7 3\n8 1\n")

local a = tablet.core()
a.park(3, "1"); a.park(4, "1", true); a.park(5, "1")
expect("a swipe undoes the last one put away", tostring(a.recall("1")), "4")
expect("putting the only window away leaves the screen empty", tostring(a.latest("1")), "5")
a.unpark(5); a.unpark(3)
expect("nothing comes back by itself", tostring((a.latest("1"))), "nil")
a.load(a.dump() .. "6 1\n")
expect("put away survives a reload", a.dump(), "4 1 away\n6 1\n")
expect("stepping goes by age through parked ones", tostring(a.step("1", { 5 }, 5, 1)) .. " " .. tostring(a.step("1", { 5 }, 5, -1)), "6 4")
expect("and stops at the end", tostring((a.step("1", { 7 }, 7, 1))), "nil")
a.seen(8); a.seen(9)
expect("the front window", tostring(a.front({ 7, 8, 9 })), "9")

local t = tablet.tree(2, true, 8)
expect("portrait stacks", t.layout_dir .. " " .. #t.children, "column 2")
expect("landscape sits side by side", tablet.tree(2, false, 8).layout_dir, "row")

local function say(p) return (p.desk and "desk" or "tablet") .. (p.auto and " auto" or "") end
local p = tablet.posture()
p.arrived()
expect("the pointer crossing over starts desk posture", say(p), "desk auto")
expect("crossing again changes nothing", tostring(p.arrived()), "false")
p.lost()
expect("and losing the bridge ends that kind", say(p), "tablet")
p.toggle()
p.lost()
expect("but not one set by hand", say(p), "desk")
p.toggle()
p.arrived()
expect("off by hand is a no to the bridge", say(p), "tablet")
p.covered()
p.arrived()
expect("until the cover has been back", say(p), "desk auto")
expect("an automatic one survives a reload", say(tablet.posture(true, true)), "desk auto")

expect("the bridge's lines", table.concat({
    tablet.bridge_event("The paired computer is controlling this desktop."),
    tablet.bridge_event("Sharing paused: Connection timed out. Retrying the paired connection."),
    tablet.bridge_event("Paired connection authenticated. Keyboard follows the pointer. Emergency return: Ctrl+Alt+Shift+Escape."),
    tostring((tablet.bridge_event("Controlling the paired computer."))),
}, " "), "arrived lost back nil")
