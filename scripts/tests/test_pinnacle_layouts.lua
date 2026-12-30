-- Unit tests for the pure parts of Pinnacle's layouts and window rules.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_layouts.lua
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
local function near(a, b) if math.abs(a - b) > 1e-9 then error("expected " .. b .. ", got " .. a, 2) end end

local layouts = require("layouts")
local rules = require("rules")

test("strip: one leaf per window, nothing spills", function()
    for n = 0, 7 do eq(#layouts.strip(n, 0).children, n, "n=" .. n) end
end)

test("strip: a lone window fills the output", function()
    near(layouts.strip(1, 0, 0.5).children[1].size_proportion, 1)
end)

test("strip: view column gets the width, the rest share the remainder", function()
    local c = layouts.strip(3, 1, 0.6).children
    near(c[2].size_proportion, 0.6); near(c[1].size_proportion, 0.2); near(c[3].size_proportion, 0.2)
end)

test("strip: traversal order follows column order", function()
    local c = layouts.strip(4, 0).children
    for i = 1, 4 do eq(c[i].traversal_index, i - 1) end
end)

test("strip: out-of-range view is clamped", function()
    local c = layouts.strip(2, 9, 0.7).children
    near(c[2].size_proportion, 0.7)
end)

test("follow: a new window comes into view", function()
    eq(layouts.follow(2, 3, 0), 2)
    eq(layouts.follow(nil, 1, nil), 0)
end)

test("follow: closing keeps the view, clamped", function()
    eq(layouts.follow(3, 2, 0), 0)
    eq(layouts.follow(3, 2, 2), 1)
    eq(layouts.follow(1, 0, 0), 0)
end)

test("rules: allow-listed apps float, sized ones carry a size", function()
    local r = rules.match("weather-radar")
    eq(r.float, true); eq(r.size[1], 512)
    r = rules.match("dev.prepko.auth-agent")
    eq(r.float, true); eq(r.size, nil)
end)

test("rules: unknown apps tile", function()
    local r = rules.match("org.gnome.Calculator")
    eq(r.float, nil); eq(r.fullscreen, nil); eq(r.tag, nil)
end)

test("rules: games fullscreen, case-insensitive where niri was", function()
    eq(rules.match("steam_app_1545450").fullscreen, true)
    eq(rules.match("org.pegasus_frontend.Pegasus").fullscreen, true)
    eq(rules.match("ares").fullscreen, true)
    eq(rules.match("steam", "Steam Big Picture Mode").fullscreen, true)
end)

test("rules: ghostty tiles on tag 1", function()
    local r = rules.match("com.mitchellh.ghostty")
    eq(r.float, nil); eq(r.tag, "1")
end)

test("usable: the rail comes off its side, gaps off every edge", function()
    local loc, size = { x = 2560, y = 0 }, { width = 2560, height = 1440 }
    local a = rules.usable(loc, size, "left", 52, 8)
    eq(a.x, 2560 + 60); eq(a.y, 8); eq(a.width, 2560 - 52 - 16); eq(a.height, 1424)
    a = rules.usable(loc, size, "right", 52, 8)
    eq(a.x, 2568); eq(a.width, 2560 - 52 - 16)
    a = rules.usable(loc, size, nil, 52, 0)
    eq(a.x, 2560); eq(a.width, 2560)
end)

test("resolve: fractions of the area, pixels as-is", function()
    local w, h = rules.resolve({ 0.5, 1 }, { width = 2492, height = 1424 })
    eq(w, 1246); eq(h, 1424)
    w, h = rules.resolve({ 960, 680 }, { width = 2492, height = 1424 })
    eq(w, 960); eq(h, 680)
end)

test("rules: routing matches niri's workspaces", function()
    eq(rules.match("com.mitchellh.ghostty").tag, "1")
    eq(rules.match("firefox").tag, "2")
    eq(rules.match("steam", "Steam").tag, "3")
    eq(rules.match("libreoffice-writer").tag, "5")
    eq(rules.match("dev.zed.Zed").tag, "1", "case-insensitive")
    eq(rules.match("com.github.wwmm.easyeffects").tag, "4")
    eq(rules.match("floorp-b23a0a56-8a71-4697-a76b-e8ec40284c9c").tag, "2", "floorp container")
end)

test("tags: five, named 1-5 in niri's order", function()
    local tags = require("tags")
    eq(#tags, 5)
    local labels = { "code", "browse", "media", "scratch", "office" }
    for i, t in ipairs(tags) do eq(t.name, tostring(i)); eq(t.label, labels[i]) end
end)

test("tags: every tag starts in a layout that exists", function()
    local known = {}
    for _, k in ipairs(layouts.KINDS) do known[k] = true end
    for _, t in ipairs(require("tags")) do
        eq(known[t.layout], true, "tag " .. t.name)
        eq(layouts.DEFAULT[t.name], t.layout)
    end
    eq(layouts.DEFAULT["6"], nil)
end)

test("tags: follow and float come from the tag", function()
    eq(rules.match("firefox").follow, true)
    local saved = rules.tags
    rules.tags = { { name = "9", apps = { "^x$" }, follow = false, float = true, size = { 400, 300 } } }
    local r = rules.match("x")
    rules.tags = saved
    eq(r.tag, "9"); eq(r.follow, false); eq(r.float, true); eq(r.size[1], 400)
end)

test("tags: zenity is not the zen browser", function()
    eq(rules.match("zen-beta").tag, "2")
    eq(rules.match("zenity").tag, nil)
end)

test("rules: utility floats beat tag routing", function()
    eq(rules.match("com.saivert.pwvucontrol").float, true)
    eq(rules.match("com.saivert.pwvucontrol").tag, nil)
end)

test("rules: a dash in an app-id is literal", function()
    eq(rules.match("weatherXradar").float, nil)
end)

test("centre: floats centred on the output", function()
    local x, y = rules.centre({ x = 2560, y = 0 }, { width = 2560, height = 1440 }, 960, 680)
    eq(x, 2560 + 800); eq(y, 380)
end)

test("snap: sqlch-gui windows are recognised by title prefix only", function()
    eq(rules.snap_group("sqlch-gui player"), "sqlch")
    eq(rules.snap_group("sqlch-gui visualizer"), "sqlch")
    eq(rules.snap_group("sqlch-gui"), nil, "no pane name")
    eq(rules.snap_group("my sqlch-gui player"), nil, "not a prefix")
    eq(rules.snap_group(""), nil)
    eq(rules.snap_group(nil), nil)
end)

test("snap: matching floats and carries the group, ahead of app-id rules", function()
    local r = rules.match("dev.prepko.sqlch_gui", "sqlch-gui radio")
    eq(r.float, true); eq(r.snap, "sqlch"); eq(r.size, nil, "never sized by the rules")
    r = rules.match("dev.prepko.sqlch_gui", "something else")
    eq(r.float, nil, "an unrelated window of the same app tiles")
    r = rules.match("nemo", "sqlch-gui player")
    eq(r.snap, "sqlch", "title wins")
end)

local S = require("snaplayout")

test("snaplayout: pane name from title", function()
    eq(S.name("sqlch-gui radio"), "radio")
    eq(S.name("other"), nil)
end)

test("snaplayout: layout text round-trips and survives garbage", function()
    local m = { ["sqlch-gui radio"] = { x = 10, y = -20, w = 320, h = 520 } }
    local back = S.decode(S.encode(m))
    eq(back["sqlch-gui radio"].x, 10); eq(back["sqlch-gui radio"].y, -20)
    eq(back["sqlch-gui radio"].w, 320); eq(back["sqlch-gui radio"].h, 520)
    local bad = S.decode("nonsense\n\t\nsqlch-gui x\t1 2 three 4\nsqlch-gui ok\t1 2 3 4\n")
    eq(bad["sqlch-gui ok"].h, 4); eq(bad["sqlch-gui x"], nil)
    eq(next(S.decode(nil)), nil)
end)

test("snaplayout: clamp keeps a window on its output, rejects off-screen ones", function()
    local outs = { { x = 0, y = 0, w = 1000, h = 800 }, { x = 1000, y = 0, w = 1000, h = 800 } }
    local r = S.clamp({ x = 900, y = 650, w = 320, h = 200 }, outs)
    eq(r.x, 1000); eq(r.y, 600) -- centre (1060, 750) lies on output 2: pulled inside it
    eq(S.clamp({ x = 5000, y = 5000, w = 10, h = 10 }, outs), nil)
end)

test("snaplayout: panes dock beside the player, alternating sides", function()
    local player = { x = 400, y = 50, w = 320, h = 120 }
    local x, y = S.default_place({ 320, 520 }, player, {})
    eq(x, 720); eq(y, 50)
    x, y = S.default_place({ 300, 520 }, player,
        { { name = "radio", rect = { x = 720, y = 50, w = 320, h = 520 } } })
    eq(x, 100); eq(y, 50)
    -- both sides taken: the next pane stacks under the right-hand one
    x, y = S.default_place({ 320, 200 }, player, {
        { name = "radio", rect = { x = 720, y = 50, w = 320, h = 520 } },
        { name = "playlist", rect = { x = 80, y = 50, w = 320, h = 400 } } })
    eq(x, 720); eq(y, 570)
    eq(S.default_place({ 320, 520 }, nil, {}), nil)
end)

test("snaplayout: a full column or side sends the pane outward, or across", function()
    local area = { x = 52, y = 0, w = 1868, h = 1080 }
    local player = { x = 1176, y = 124, w = 336, h = 557 }
    local open = {}
    local want = { { 1512, 124 }, { 856, 124 }, { 536, 124 }, { 216, 124 } }
    for i, p in ipairs(want) do
        local x, y = S.default_place({ 320, 542 }, player, open, area)
        eq(x, p[1], "pane " .. i); eq(y, p[2], "pane " .. i)
        open[#open + 1] = { name = "p" .. i, rect = { x = x, y = y, w = 320, h = 542 } }
    end
end)

test("snaplayout: a pane dragged away does not count as docked", function()
    local player = { x = 400, y = 50, w = 320, h = 120 }
    local x, y = S.default_place({ 320, 520 }, player,
        { { name = "radio", rect = { x = 2304, y = 300, w = 320, h = 542 } } })
    eq(x, 720); eq(y, 50)
end)

local OUTS = { { x = 0, y = 0, w = 1000, h = 800 } }

test("snaplayout: plan docks a pane at its saved size, puts the player back where it was", function()
    local saved = {
        ["sqlch-gui radio"] = { x = 10, y = 20, w = 300, h = 500 },
        ["sqlch-gui player"] = { x = 900, y = 40, w = 320, h = 120 },
    }
    local player = { x = 100, y = 50, w = 320, h = 120 }
    local g = S.plan("sqlch-gui radio", saved, OUTS, player, {})
    eq(g.x, 420); eq(g.y, 50); eq(g.width, 300); eq(g.height, 500)
    saved["sqlch-gui player"].x = 800
    g = S.plan("sqlch-gui player", saved, OUTS, nil, {})
    eq(g.x, 680, "clamped onto the output"); eq(g.y, 40); eq(g.width, nil); eq(g.height, nil)
end)

test("snaplayout: plan drops a size that fills the output", function()
    local saved = { ["sqlch-gui jellyfin"] = { x = 26, y = 0, w = 974, h = 800 } }
    local g = S.plan("sqlch-gui jellyfin", saved, OUTS, { x = 100, y = 50, w = 320, h = 120 }, {})
    eq(g.x, 420); eq(g.y, 50); eq(g.width, nil); eq(g.height, nil)
end)

test("snaplayout: plan does nothing for a pane without a player, or another app", function()
    eq(S.plan("sqlch-gui radio", {}, OUTS, nil, {}), nil)
    eq(S.plan("sqlch-gui player", {}, OUTS, { x = 0, y = 0, w = 1, h = 1 }, {}), nil, "player never stacks")
    eq(S.plan("firefox", { firefox = { x = 0, y = 0, w = 1, h = 1 } }, OUTS, nil, {}), nil)
end)

test("snaplayout: update records sqlch panes with geometry only", function()
    local last = {}
    eq(S.update(last, "sqlch-gui radio", { x = 1, y = 2 }, { width = 3, height = 4 }), true)
    eq(last["sqlch-gui radio"].h, 4)
    eq(S.update(last, "sqlch-gui playlist", nil, { width = 3, height = 4 }), false)
    eq(S.update(last, "sqlch-gui playlist", { x = 1, y = 2 }, nil), false)
    eq(S.update(last, "firefox", { x = 1, y = 2 }, { width = 3, height = 4 }), false)
    eq(last["sqlch-gui playlist"], nil); eq(last.firefox, nil)
end)

test("snaplayout: changed writes only on a difference and keeps hidden panes", function()
    local last = S.decode("sqlch-gui radio\t1 2 3 4\n")
    local written = S.encode(last)
    eq(S.changed(last, written), nil)
    S.update(last, "sqlch-gui playlist", { x = 5, y = 6 }, { width = 7, height = 8 })
    local text = S.changed(last, written)
    eq(S.decode(text)["sqlch-gui radio"].x, 1, "hidden pane kept")
    eq(S.decode(text)["sqlch-gui playlist"].h, 8)
    eq(S.changed({}, ""), nil, "empty map, empty file: no write")
end)

os.exit(failures == 0 and 0 or 1)
