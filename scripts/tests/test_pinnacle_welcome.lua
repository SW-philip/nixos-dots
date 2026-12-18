-- Unit tests for the pure parts of the horizn welcome card.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_welcome.lua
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

local view = require("welcome.view")

test("greeting: first name, or the OS name without one", function()
    eq(view.greeting("Philip Repko"), "Welcome, Philip")
    eq(view.greeting("Guest,,,"), "Welcome, Guest")
    eq(view.greeting(""), "Welcome to horizn")
    eq(view.greeting(nil), "Welcome to horizn")
end)

test("step: wraps both ways, unknown current starts at an end", function()
    local t = { "a", "b", "c" }
    eq(view.step(t, "b", 1), "c")
    eq(view.step(t, "c", 1), "a")
    eq(view.step(t, "a", -1), "c")
    eq(view.step(t, "zz", 1), "a")
    eq(view.step(t, "zz", -1), "c")
    eq(view.step({}, "a", 1), nil)
end)

test("title: slug as words", function()
    eq(view.title("navy-coral-light"), "Navy Coral Light")
end)

test("done: only the lesson's own event, and focus has to move", function()
    local open, move, panel = { on = "opened" }, { on = "focused" }, {}
    eq(view.done(open, "opened", 4, 1), true)
    eq(view.done(open, "closed", 4, 1), false)
    eq(view.done(move, "focused", 4, 1), true)
    eq(view.done(move, "focused", 1, 1), false)
    eq(view.done(panel, "opened", 4, 1), false)
end)

test("resume: reads back what save wrote, and nothing else", function()
    local pid, page, index = view.resume(view.save(4321, "lesson", 3))
    eq(pid, 4321); eq(page, "lesson"); eq(index, 3)
    eq(view.resume(""), nil)
    eq(view.resume("4321 nonsense 0"), nil)
    eq(view.resume("4321 lesson 99"), nil)
end)

-- a widget module that records what was built
local function fake()
    local function node(kind) return function(t) return { kind = kind, t = t } end end
    local any = setmetatable({}, { __index = function() return 0 end })
    return {
        text = node("text"), column = node("column"), row = node("row"), container = node("container"),
        button = node("button"), Image = node("image"),
        length = { Fill = "fill", Shrink = "shrink", Fixed = function(n) return n end },
        alignment = any, font = { weight = any, family = { Name = function(n) return n end } },
    }
end

local function walk(n, out)
    if type(n) ~= "table" then return out end
    if n.kind == "text" then out.text[#out.text + 1] = n.t.text end
    if n.kind == "button" then out.press[#out.press + 1] = n.t.on_press end
    if n.kind == "image" then out.images = out.images + 1 end
    for _, v in pairs(n.t or n) do walk(v, out) end
    return out
end

local S = { popover_width = 440, tray_pad = 10, button = {}, pill = {}, leaf = {} }
local C = setmetatable({}, { __index = function() return {} end })
local function built(state)
    local out = walk(view.card(fake(), C, S, state), { text = {}, press = {}, images = 0 })
    out.all = table.concat(out.text, "\n")
    local seen = {}
    for _, m in ipairs(out.press) do seen[m.act] = true end
    out.acts = seen
    return out
end

test("card: welcome greets and offers three ways on", function()
    local v = built({ page = "welcome", name = "Philip Repko" })
    assert(v.all:find("Welcome, Philip", 1, true))
    assert(v.acts.close and v.acts.lessons and v.acts.setup)
    eq(v.images, 0, "no logo path, no image:")
end)

test("card: a lesson with a signal offers Skip, one without offers Next", function()
    local v = built({ page = "lesson", index = 1 })
    assert(v.all:find("1 of " .. #view.LESSONS, 1, true))
    assert(v.all:find("Skip", 1, true) and not v.all:find("Next", 1, true))
    for i, l in ipairs(view.LESSONS) do
        if not l.on then
            v = built({ page = "lesson", index = i })
            assert(v.all:find("Next", 1, true))
        end
    end
end)

test("card: choices show the current values", function()
    local v = built({ page = "setup", theme = "wfp", face = "hands", h24 = false, network = "Connected to x" })
    for _, s in ipairs({ "A few choices", "Wfp", "Hands", "Connected to x", "Finish" }) do
        assert(v.all:find(s, 1, true), s)
    end
    for _, a in ipairs({ "theme", "face", "h24", "wifi", "close" }) do assert(v.acts[a], a) end
end)

os.exit(failures == 0 and 0 or 1)
