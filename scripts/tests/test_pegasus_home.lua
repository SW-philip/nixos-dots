-- Unit tests for the pad Home button's window choice under Pinnacle.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pegasus_home.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
local home = dofile(here .. "/../../home/pegasus/pegasus-home.lua")

local function win(id, app, focused) return { id = id, app = app, focused = focused } end
local function expect(name, want, ...)
    local action, id, remember = home.pick(...)
    local got = table.concat({ tostring(action), tostring(id), tostring(remember) }, " ")
    if got ~= want then
        print("FAIL " .. name .. ": expected '" .. want .. "', got '" .. got .. "'")
        os.exit(1)
    end
    print("ok   " .. name)
end

local game, peg = win(3, "dolphin-emu", true), win(5, "org.pegasus-frontend.Pegasus", false)
expect("starts Pegasus when it isn't running", "spawn nil nil", { game })
expect("focuses Pegasus and remembers where from", "focus 5 3", { game, peg })
expect("focuses Pegasus with nothing focused", "focus 5 nil", { peg })
peg.focused, game.focused = true, false
expect("jumps back to the remembered window", "focus 3 nil", { game, peg, win(8, "floorp") }, 3)
expect("falls back to the newest other window", "focus 8 nil", { game, peg, win(8, "floorp") }, 42)
expect("stays put when Pegasus is alone", "nil nil nil", { peg }, 3)

local function front(name, want, windows)
    local got = tostring((home.front(windows)))
    if got ~= want then
        print("FAIL " .. name .. ": expected '" .. want .. "', got '" .. got .. "'")
        os.exit(1)
    end
    print("ok   " .. name)
end

front("offers to quit a focused Pegasus", "5", { win(3, "dolphin-emu", false), win(5, "org.pegasus-frontend.Pegasus", true) })
front("leaves another focused window alone", "nil", { win(3, "dolphin-emu", true), win(5, "org.pegasus-frontend.Pegasus", false) })
front("does nothing with nothing focused", "nil", {})
