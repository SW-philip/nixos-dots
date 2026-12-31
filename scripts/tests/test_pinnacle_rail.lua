-- Unit tests for the pure parts of the Pinnacle rail (theme + view).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_rail.lua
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

local theme = require("rail.theme")

test("rgba parses #rrggbb", function()
    local c = theme.rgba("#ff0080", 0.5)
    eq(c.red, 1.0); eq(c.green, 0.0); eq(c.blue, 128 / 255); eq(c.alpha, 0.5)
end)

test("rgba defaults alpha to 1", function()
    eq(theme.rgba("#000000").alpha, 1.0)
end)

test("rgba rejects junk", function()
    eq(theme.rgba("red"), nil); eq(theme.rgba(nil), nil)
end)

test("colors fall back with no palette", function()
    local c = theme.colors(nil)
    eq(c.accent.red, theme.rgba(theme.fallback.SUN).red)
    eq(c.hairline.alpha, 0.12)
end)

test("colors take palette values, fall back per key", function()
    local c = theme.colors({ SUN = "#ffffff", PIT = "bogus" })
    eq(c.accent.red, 1.0)
    eq(c.rail.red, theme.rgba(theme.fallback.PIT).red)
end)

test("load_palette: missing, good, broken and non-table files", function()
    local home = os.tmpname()
    os.remove(home)
    assert(os.execute("mkdir -p " .. home .. "/.local/share/pinnacle-theme"))
    local file = home .. "/.local/share/pinnacle-theme/palette.lua"
    local getenv = os.getenv
    os.getenv = function(k) if k == "HOME" then return home end return getenv(k) end
    local function write(body) local f = assert(io.open(file, "w")); f:write(body); f:close() end
    local ok, err = pcall(function()
        eq(theme.load_palette(), nil, "missing")
        write('return { SUN = "#ffffff" }')
        eq(theme.load_palette().SUN, "#ffffff", "good")
        write("return {")
        eq(theme.load_palette(), nil, "syntax error")
        write('error("boom")')
        eq(theme.load_palette(), nil, "runtime error")
        write("return 42")
        eq(theme.load_palette(), nil, "non-table")
    end)
    os.getenv = getenv
    os.execute("rm -rf " .. home)
    if not ok then error(err, 0) end
end)

-- Minimal stand-in for snowcap.widget: same constructors and shapes.
local W = {
    length = { Fill = { fill = {} }, Shrink = { shrink = {} }, Fixed = function(n) return { fixed = n } end },
    alignment = { START = 1, CENTER = 2, END = 3 },
    font = { family = { Name = function(n) return { name = n } end }, weight = { NORMAL = 4, SEMIBOLD = 6 },
        style = { NORMAL = 0, ITALIC = 2 } },
    text = function(t) return { text = t } end,
    column = function(c) return { column = c } end,
    row = function(r) return { row = r } end,
    container = function(c) return { container = c } end,
    button = function(b) return { button = b } end,
    scrollable = function(sc) return { scrollable = sc } end,
    Image = function(i) return { image = i } end,
    stack = function(st) return { stack = st } end,
    mouse_area = function(m) return { mouse_area = m } end,
    mouse = { interaction = { POINTER = 1 } },
    image = { content_fit = { CONTAIN = 1, COVER = 2, FILL = 3, NONE = 4, SCALE_DOWN = 5 } }, -- an enum table, as in snowcap; not callable
}
local view = require("rail.view")
require("ui").image_ok = function(p) return type(p) == "string" end  -- the paths here are made up
local C, S = theme.colors(nil), theme.sizes
local tags = {
    { name = "1", active = false, occupied = true },
    { name = "2", active = true, occupied = true },
    { name = "3", active = false, occupied = false },
}

test("occupied: union of every window's tag ids", function()
    local set = view.occupied({ { { id = 1 }, { id = 4 } }, {}, { { id = 4 } } })
    eq(set[1], true); eq(set[4], true); eq(set[2], nil)
end)

test("tag_list follows the order, skips missing names and nil lookups", function()
    local props = { [1] = { id = 13, name = "3", active = true, handle = "h3" },
        [3] = { id = 11, name = "1", active = false, handle = "h1" } }
    local list = view.tag_list({ "1", "2", "3" }, props, { [13] = true })
    eq(#list, 2)
    eq(list[1].name, "1"); eq(list[1].occupied, false); eq(list[1].handle, "h1"); eq(list[1].id, 11)
    eq(list[2].name, "3"); eq(list[2].active, true); eq(list[2].occupied, true)
end)

test("active tag chip is tall, accent, and switches on press", function()
    local b = view.tag_chip(W, C, S, tags[2]).button
    eq(b.height.fixed, S.active)
    eq(b.style.active.background.color, C.accent)
    eq(b.on_press.tag, "2")
end)

test("occupied and empty chips", function()
    eq(view.tag_chip(W, C, S, tags[1]).button.height.fixed, S.occupied)
    local e = view.tag_chip(W, C, S, tags[3]).button
    eq(e.height.fixed, S.empty)
    eq(e.style.active.background.color, C.none)
end)

test("chip label fills the chip so it centres", function()
    local label = view.tag_chip(W, C, S, tags[1]).button.child.text
    eq(label.height, W.length.Fill)
    eq(label.valign, W.alignment.CENTER)
end)

test("left rail: body then hairline", function()
    local r = view.rail(W, C, S, { side = "left", tags = tags }).row
    eq(#r.children, 2)
    eq(r.children[2].container.width.fixed, 1)
end)

test("right rail: hairline first, clock on top", function()
    local r = view.rail(W, C, S, { side = "right", tags = tags,
        clock = { hh = "18", mm = "42", dow = "Sun", day = "30" } }).row
    eq(r.children[1].container.width.fixed, 1)
    local col = r.children[2].container.child.column
    local clock = col.children[1].button
    eq(clock.on_press.horizon, true)
    eq(clock.child.column.children[1].column.children[1].text.text, "18")
    eq(clock.child.column.children[2].text.text, "Sun")
end)

-- the tags sit under the clock, so its height may not change between a drawn face and digits
test("clock: the time takes the same height as digits and as a picture", function()
    local function slot(clk)
        local col = view.rail(W, C, S, { side = "left", tags = tags, clock = clk }).row.children[1]
        return col.container.child.column.children[1].button.child.column.children[1].column
    end
    local digits = slot({ hh = "9", mm = "05", dow = "Sun", day = "3" })
    local face = slot({ face = "/c/clock.png", hh = "9", mm = "05", dow = "Sun", day = "3" })
    eq(digits.height.fixed, S.time)
    eq(face.height.fixed, S.time)
    eq(digits.children[1].text.height.fixed * 2 + digits.spacing, S.time, "digits fill the slot")
    eq(face.padding.top * 2 + face.children[1].image.height.fixed, S.time, "picture centred")
end)

test("the logo opens Horizon from the top of a rail, clock or not", function()
    local function kids(model)
        model.side, model.tags, model.logo = "left", tags, "/nix/store/x-logo.png"
        return view.rail(W, C, S, model).row.children[1].container.child.column.children
    end
    local clk = { hh = "18", mm = "42", dow = "Sun", day = "30" }
    for _, k in ipairs({ kids({}), kids({ clock = clk }) }) do
        eq(k[1].button.on_press.horizon, true)
        eq(k[1].button.child.image.handle.path, "/nix/store/x-logo.png")
    end
    eq(kids({ clock = clk })[2].button.child.column.children[2].text.text, "Sun")
    eq(kids({ clock = clk })[2].button.on_press.calendar, true, "the clock is the calendar's")
    local mid = kids({ clock = clk, mid = true })
    eq(mid[#tags + 1].column.height, W.length.Fill)
    eq(mid[#tags + 2].button.child.image.handle.path, "/nix/store/x-logo.png", "with the clock, under the thumb")
end)

test("tablet mode: the clock sits mid-rail, between two fills", function()
    local col = view.rail(W, C, S, { side = "right", tags = tags, mid = true, status = { { name = "volume", icon = "v" } },
        clock = { hh = "18", mm = "42", dow = "Sun", day = "30" } }).row.children[2].container.child.column
    for i, child in ipairs(col.children) do
        if child.button and child.button.on_press.horizon then
            eq(col.children[i - 1].column.height, W.length.Fill)
            eq(col.children[i + 1].column.height, W.length.Fill)
            return
        end
    end
    error("no clock")
end)

test("broken view is a full-width rail", function()
    local b = view.broken(W, C, S).container
    eq(b.width.fixed, S.width)
    eq(b.style.background.color, C.bar)
    eq(b.child.text.text, "!")
end)

test("rail width adds up", function()
    local r = view.rail(W, C, S, { side = "left", tags = tags }).row
    eq(r.children[1].container.width.fixed + r.children[2].container.width.fixed, S.width)
end)

test("colors: live is METEOR, alert is FLARE, with fallbacks", function()
    local c = theme.colors({ METEOR = "#000000" })
    eq(c.live.red, 0.0)
    eq(c.alert.red, theme.rgba(theme.fallback.FLARE).red)
end)

test("sizes carry status icon and popover sizes", function()
    assert(theme.sizes.icon and theme.sizes.glyph and theme.sizes.value)
    assert(theme.sizes.popover_width and theme.sizes.leaf.top_left == 13)
end)

local markup = require("rail.markup")

test("markup: spans, entities, lines", function()
    local lines = markup.parse("<span foreground='#fff'>Volume:</span> <b>42%</b>\na &amp; b &lt;c&gt;")
    eq(#lines, 2)
    eq(lines[1].runs[1].text, "Volume:")
    eq(lines[1].runs[2].text, " ")
    eq(lines[1].runs[3].text, "42%"); eq(lines[1].runs[3].bold, true)
    eq(lines[2].runs[1].text, "a & b <c>")
end)

test("markup: size=small, nested close, unknown tags dropped", function()
    local l = markup.parse("<span size='small'>x <i>y</i></span>z<foo/>")[1].runs
    eq(l[1].text, "x "); eq(l[1].small, true)
    eq(l[2].text, "y"); eq(l[2].small, true)
    eq(l[3].text, "z"); eq(l[3].small, false)
    eq(#l, 3)
end)

test("markup: rule lines and blank lines", function()
    local lines = markup.parse("a\n<span foreground='#111'>────</span>\n\nb")
    eq(lines[2].rule, true); eq(lines[1].rule, false)
    eq(#lines[3].runs, 0); eq(lines[3].rule, false)
end)

test("markup: strip", function()
    eq(markup.strip("<span font_family=\"Hack\">󰕾</span> 42% &amp;"), "󰕾 42% &")
end)

local modules = require("rail.modules")

test("modules: side order", function()
    eq(table.concat(modules.order.left, ","), "fleet,sqlch,music,network,bluetooth,volume")
    eq(table.concat(modules.order.right, ","), "eggclock,weather,notification,mug,battery,power")
end)

test("modules: their folder's playlists replace the built-in ones", function()
    local def = { play = "km play", playlists = { { label = "Built in", cmd = "b" } } }
    local b = modules.buttons("music", def, { playlists = {
        { label = "Trolls", uri = "spotify:playlist:abc123" },
        { label = "Sneaky", uri = "spotify:playlist:x; rm -rf ~" },
        { label = "A very long playlist name that goes on and on", uri = "spotify:playlist:d4" },
    } })
    eq(#b, 2)
    eq(b[1].label, "Trolls")
    eq(b[1].cmd, "km play spotify:playlist:abc123")
    eq(b[1].list, true)
    eq(utf8.len(b[2].label), 24)
    eq(modules.buttons("music", def, {})[1].label, "Built in")
    eq(modules.buttons("music", def, { playlists = {} })[1].label, "Built in")
end)

test("modules: music shows its state and offers the feed's playlists", function()
    eq(modules.icon("music", { class = "playing" }).role, "live")
    eq(modules.icon("music", { class = "pair" }).role, "alert")
    local b = modules.buttons("music", { toggle = "t", next = "n",
        playlists = { { label = "Dance", cmd = "p1" }, { label = "Sleepy", cmd = "p2" } } })
    eq(#b, 4); eq(b[1].cmd, "t"); eq(b[3].label, "Dance"); eq(b[4].cmd, "p2")
    eq(#modules.buttons("volume", { playlists = { { label = "x", cmd = "y" } } }) > 0, true)
    for _, x in ipairs(modules.buttons("volume", { playlists = { { label = "x", cmd = "y" } } })) do
        eq(x.label ~= "x", true)
    end
end)

test("songs: a press plays from that song, and only plain uris get through", function()
    local songs = require("rail.songs")
    local frame = { now = { context = "spotify:playlist:b", track = "spotify:track:t" }, lists = {
        { label = "A", uri = "spotify:playlist:a", songs = {} },
        { label = "B", uri = "spotify:playlist:b", songs = { { uri = "spotify:track:t", name = "Song" } } } } }
    eq(songs.tab(frame), 2); eq(songs.tab(frame, 1), 1); eq(songs.tab(frame, 9), 2)
    local feed = { play = "km play" }
    eq(songs.command({ play = "spotify:playlist:b", skip = "spotify:track:t" }, feed),
        "km play spotify:playlist:b spotify:track:t")
    eq(songs.command({ play = "spotify:playlist:b", skip = "spotify:track:t; reboot" }, feed), nil)
    local rows = songs.rows(W, C, S, frame)
    eq(rows[2].scrollable.child.column.children[1].button.on_press.skip, "spotify:track:t")
end)

test("modules: eggclock counts down, then shows what hatched", function()
    local i = modules.icon("eggclock", { text = "🥚 47 min to hatch" })
    eq(i.glyph, "🥚"); eq(i.value, "47"); eq(i.role, "text")
    local h = modules.icon("eggclock", { text = "🦄" })
    eq(h.glyph, "🦄"); eq(h.value, nil); eq(h.role, "live")
end)

test("modules: power shows only where no battery feed runs", function()
    eq(modules.wanted("power", {}), true)
    eq(modules.wanted("power", { battery = {} }), true) -- the desktop: a battery def with no exec
    eq(modules.wanted("power", { battery = { exec = "b" } }), false)
    eq(modules.wanted("battery", { battery = { exec = "b" } }), true)
    eq(modules.wanted("volume", { volume = {} }), false)
    eq(modules.icon("power", nil).glyph, "󰐥")
    eq(modules.session("power"), true); eq(modules.panel("power"), nil); eq(modules.panel("battery"), "power"); eq(modules.panel("volume"), nil)
end)

test("modules: no frame is a dim dot", function()
    local i = modules.icon("volume", nil)
    eq(i.glyph, "·"); eq(i.role, "dim")
end)

test("modules: volume level, muted dim, full alert", function()
    local i = modules.icon("volume", { text = "󰕾 42%", class = { "medium", "vol-40" } })
    eq(i.glyph, "󰕾"); eq(i.value, "42"); eq(i.role, "text")
    eq(modules.icon("volume", { text = "󰕾 42%", class = { "muted", "vol-40" } }).role, "dim")
    eq(modules.icon("volume", { text = "󰕾 100%", class = { "full", "vol-100" } }).role, "alert")
end)

test("modules: network, bluetooth, sqlch roles", function()
    eq(modules.icon("network", { text = "󰈀", class = "wired" }).role, "text")
    eq(modules.icon("network", { text = "󰖪", class = "offline" }).role, "alert")
    eq(modules.icon("bluetooth", { text = "󰂱", class = "on" }).role, "live")
    eq(modules.icon("bluetooth", { text = "󰂲", class = "off" }).role, "dim")
    local s = modules.icon("sqlch", { text = "󰒮 󰐊 Some — Song 󰒭", class = "playing" })
    eq(s.glyph, utf8.char(0xF483)); eq(s.role, "live")
    eq(modules.icon("sqlch", { text = "󰒮 󰏤 Some — Song 󰒭", class = "paused" }).role, "text")
    local idle = modules.icon("sqlch", { text = "󰑬 sqlch v0.2.0", class = "idle" })
    eq(idle.glyph, utf8.char(0xF483)); eq(idle.role, "dim")
end)

test("modules: weather strips markup and the unit letter", function()
    local w = modules.icon("weather", { text = "<span foreground=\"#e0def4\">󰖙</span>  <span>45°F</span>",
        class = "weather sun" })
    eq(w.glyph, "󰖙"); eq(w.value, "45°"); eq(w.role, "text"); eq(w.value_role, "light")
end)

test("modules: cairn bell states", function()
    local function bell(f) return modules.icon("notification", f) end
    local down = bell({ down = true })
    eq(down.value, "!"); eq(down.role, "dim")
    eq(bell({ dnd = true, unread = 2, items = {} }).role, "dim")
    eq(bell({ dnd = true, unread = 2, items = {} }).value, nil)
    local none = bell({ unread = 0, items = {} })
    eq(none.role, "dim"); eq(none.value, nil)
    local some = bell({ unread = 2, items = { { read = false, urgency = 1 }, { read = false, urgency = 1 } } })
    eq(some.role, "text"); eq(some.value, "2")
    eq(bell({ unread = 1, items = { { read = false, urgency = 2 } } }).role, "alert")
    eq(bell({ unread = 0, items = { { read = true, urgency = 2 } } }).role, "dim")
end)

test("modules: buttons resolve commands, drop missing ones", function()
    local feed = { click = "c", middle = "m" } -- no right
    local b = modules.buttons("volume", feed)
    eq(#b, 5) -- −5, +5, Test, Mute, Mixer
    eq(b[3].cmd, "sfx volume")
    eq(b[4].label, "Mute"); eq(b[4].cmd, "c")
    eq(#modules.buttons("network", feed), 1)
    eq(modules.buttons("network", {})[1].panel, "network") -- a panel button needs no feed key
    eq(modules.buttons("bluetooth", {})[1].panel, "bluetooth")
    eq(modules.direct("notification"), nil)
    eq(modules.direct("volume"), nil)
    eq(modules.direct("sqlch"), "click")
end)

test("modules: folders gather their members, and open above their button", function()
    local function e(name, role) return { name = name, icon = { glyph = "x", role = role or "text" } } end
    local function names(list)
        local t = {}
        for i, v in ipairs(list) do t[i] = v.name end
        return table.concat(t, " ")
    end
    local bar = { e("fleet"), e("sqlch", "live"), e("music"), e("network", "alert"), e("volume") }
    local shut = modules.fold(bar, {})
    eq(names(shut), "fleet folder:media folder:connect")
    eq(shut[2].minis[1].role, "live"); eq(shut[3].minis[1].role, "alert")
    local open = modules.fold(bar, { connect = true })
    eq(names(open), "fleet folder:media network volume folder:connect")
    eq(open[5].open, true); eq(open[3].tray, "connect")
end)

test("modules: a folder of one stays loose", function()
    local bar = { { name = "music", icon = { glyph = "x", role = "text" } } }
    eq(modules.fold(bar, {})[1].name, "music")
end)

test("folder button: same height open or shut, toggles its folder", function()
    local minis = { { glyph = "a", role = "live" }, { glyph = "b", role = "text" } }
    local shut = view.folder_button(W, C, S, { folder = "media", minis = minis }).button
    local open = view.folder_button(W, C, S, { folder = "media", minis = minis, open = true }).button
    eq(shut.on_press.folder, "media"); eq(open.on_press.folder, "media")
    eq(shut.height.fixed, S.folder); eq(open.height.fixed, S.folder)
    eq(shut.child.column.children[1].row.children[1].text.text, "a")
    eq(open.style.active.background.color, C.accent)
end)

test("rail: an open folder's icons share a tray with its button, button last", function()
    local bar = { { name = "network", icon = { glyph = "n", role = "text" } },
        { name = "volume", icon = { glyph = "v", role = "text" } } }
    local r = view.rail(W, C, S, { side = "left", tags = tags,
        status = modules.fold(bar, { connect = true }) }).row
    local kids = r.children[1].container.child.column.children
    local drawer = kids[#kids].column.children -- etch, icons beside the edge's etch, etch
    eq(drawer[1].column.children[1].container.style.background.color, C.cut)
    local held = drawer[2].row.children[1].column.children
    eq(#held, 3); eq(held[1].button.on_press.module, "network"); eq(held[3].button.on_press.folder, "connect")
end)

test("rail: with glow pictures, icons glow, light on hover", function()
    local bar = { { name = "network", icon = { glyph = "n", role = "text" } },
        { name = "volume", icon = { glyph = "v", role = "live" } } }
    local glow = { rest = arg[0], lit = here .. "/test_pinnacle_rail.lua" } -- any readable files
    local status = modules.fold(bar, { connect = true })
    for _, e in ipairs(status) do e.halo = glow end
    local r = view.rail(W, C, S, { side = "left", tags = tags, hot = "network", status = status }).row
    local kids = r.children[1].container.child.column.children
    local held = kids[#kids].column.children[2].row.children[1].column.children
    local hot, rest = held[1].mouse_area, held[2].mouse_area
    eq(hot.on_enter.enter, "network"); eq(hot.on_exit.exit, "network")
    local function layers(m) return m.child.button.child.stack.children end
    eq(layers(hot)[1].image.handle.path, glow.lit)
    eq(layers(hot)[2].container.child.column.children[1].text.style.color, C.accent)
    eq(layers(rest)[1].image.handle.path, glow.rest)
    eq(layers(rest)[2].container.child.column.children[1].text.style.color, C.live) -- a colour that means something stays
    local up, down = layers(hot)[2].container, layers(rest)[2].container
    eq(up.padding.top, down.padding.top - require("rail.glow").RISE) -- the lit one has climbed
end)

test("rail: etched lines between neighbouring buttons, none for a lone one", function()
    local function kids(status)
        local r = view.rail(W, C, S, { side = "left", tags = {}, status = status }).row
        return r.children[1].container.child.column.children
    end
    local one = { name = "a", icon = { glyph = "a", role = "text" } }
    local two = { name = "b", icon = { glyph = "b", role = "text" } }
    local k = kids({ one, two })
    eq(#k - #kids({ one }), 2) -- the second button and its line
    eq(k[#k - 1].column.children[1].container.style.background.color, C.cut)
end)

local pips = require("rail.pips")

test("pips: match entry, app, then entry's last segment", function()
    assert(pips.matches("firefox", { app = "Firefox", entry = "firefox" }))
    assert(pips.matches("Element", { app = "Element", entry = "" }))
    assert(pips.matches("desktop", { app = "x", entry = "org.telegram.desktop" }))
    assert(pips.matches("org.telegram.desktop", { app = "Telegram", entry = "org.telegram.desktop" }))
    assert(not pips.matches("ghostty", { app = "notify-send", entry = "" }))
    assert(not pips.matches(nil, { app = "x" }))
    assert(not pips.matches("", { app = "", entry = "" }))
end)

test("pips: flag only tags you can't see", function()
    local windows = {
        { app_id = "firefox", on_active = false, tag_ids = { 3 } },
        { app_id = "firefox", on_active = true, tag_ids = { 1 } },
        { app_id = "ghostty", on_active = false, tag_ids = { 5 } },
    }
    local flags = pips.flag({}, windows, { app = "Firefox", entry = "firefox" })
    eq(flags[3], true); eq(flags[1], nil); eq(flags[5], nil)
end)

test("pips: fresh seeds on the first frame, then reports new unread items", function()
    local notes, seen = pips.fresh(nil, { items = { { id = 1, app = "A", entry = "a", read = false } } })
    eq(#notes, 0)
    notes, seen = pips.fresh(seen, { items = {
        { id = 2, app = "B", entry = "b", read = false },
        { id = 3, app = "C", entry = "", read = true },
        { id = 1, app = "A", entry = "a", read = false },
    } })
    eq(#notes, 1); eq(notes[1].app, "B"); eq(notes[1].entry, "b")
    local kept
    notes, kept = pips.fresh(seen, { down = true })
    eq(#notes, 0); eq(kept, seen)
end)

local markup_for_view = require("rail.markup")

test("flagged chip: alert label and border, active never flagged", function()
    local b = view.tag_chip(W, C, S, { name = "4", active = false, occupied = true, flagged = true }).button
    eq(b.child.text.style.color, C.alert)
    eq(b.style.active.border.color, C.alert); eq(b.style.active.border.width, 1)
    local a = view.tag_chip(W, C, S, { name = "2", active = true, occupied = true, flagged = true }).button
    eq(a.style.active.background.color, C.accent)
    eq(a.style.active.border.width, nil)
end)

test("status icon: glyph in role colour, value below, open gets a chip", function()
    local b = view.status_icon(W, C, S, "volume", { glyph = "󰕾", value = "42", role = "text" }, false).button
    eq(b.on_press.module, "volume")
    local col = b.child.column
    eq(col.children[1].text.text, "󰕾"); eq(col.children[1].text.style.color, C.text)
    eq(col.children[2].text.text, "42")
    eq(b.style.active.background.color, C.plate)
    local open = view.status_icon(W, C, S, "volume", { glyph = "󰕾", role = "dim" }, true).button
    eq(open.style.active.background.color, C.chip)
    eq(open.child.column.children[1].text.style.color, C.accent)
    eq(#open.child.column.children, 1)
end)

test("rail: status sits at the bottom after a fill spacer", function()
    local r = view.rail(W, C, S, { side = "left", tags = tags,
        status = { { name = "volume", icon = { glyph = "󰕾", role = "text" } } } }).row
    local kids = r.children[1].container.child.column.children
    eq(kids[#kids - 1].column.height, W.length.Fill)
    eq(kids[#kids].button.on_press.module, "volume")
end)

-- A card: [1] header, [3] tabs or the content tray, [5] the next tray; the last is the footer.
local function card_blocks(card) return card.container.child.container.child.column.children end
local function text_rows(card) return card_blocks(card)[3].container.child.column.children end
local function footer_tray(card) local b = card_blocks(card); return #b >= 5 and b[#b].container end
local function tab_chips(card) return card_blocks(card)[3].container.child.row.children end
local function tab_panes(card)
    return card_blocks(card)[5].container.child.column.children[1].scrollable.child.row.children
end

test("popover: header, labels dim, rule becomes hairline, snark dim, buttons", function()
    local lines = markup_for_view.parse("Head\nVolume: 42%\n────\nquip")
    local card = view.popover(W, C, S, lines, { { label = "Mute", cmd = "x" } }, { glyph = "g", title = "Volume" })
    local rows = text_rows(card)
    local head = card_blocks(card)[1].row.children
    eq(head[1].text.text, "g"); eq(head[2].text.text, "Volume"); eq(head[2].text.style.color, C.light)
    eq(rows[1].row.children[1].text.style.color, C.text, "the first line is not a title")
    local label = rows[2].row.children[1].text
    eq(label.text, "Volume:"); eq(label.style.color, C.dim)
    eq(rows[2].row.children[2].text.style.color, C.text)
    eq(rows[3].column.children[1].container.height.fixed, 1)
    eq(rows[4].row.children[1].text.style.color, C.dim)
    eq(card_blocks(card)[3].container.style.background.color, C.well) -- text and buttons each sit in a tray
    local tray = footer_tray(card)
    eq(tray.style.background.color, C.well)
    local buttons = tray.child.row.children
    eq(buttons[1].button.on_press.action, 1)
end)

test("popover: a first line that only repeats the header is dropped", function()
    local lines = markup_for_view.parse("<b>󰕾 Volume</b>\n────\nLevel: 42%")
    local rows = text_rows(view.popover(W, C, S, lines, {}, { glyph = "g", title = "Volume" }))
    eq(#rows, 1); eq(rows[1].row.children[1].text.text, "Level:")
    eq(rows[1].row.children[2].text.style.color, C.text, "not dimmed as a footnote")
    local bare = text_rows(view.popover(W, C, S, markup_for_view.parse("Volume\n\nx"), {}, { title = "Volume" }))
    eq(#bare, 1, "no leading gap"); eq(bare[1].row.children[1].text.text, "x")
end)

test("markup: a labelled rule is a section heading", function()
    local lines = markup_for_view.parse("<span>── Days ──────</span>\n────\n─ x")
    eq(lines[1].rule, true); eq(lines[1].label, "Days")
    eq(lines[2].rule, true); eq(lines[2].label, nil)
    eq(lines[3].rule, false)
end)

test("popover: section heading resets the snark dimming, icons drawn in mono", function()
    local lines = markup_for_view.parse("<b>󰖙  Home</b>\n────\nquip\n── Days ──\nFriday: 54°")
    local rows = text_rows(view.popover(W, C, S, lines, {}))
    local title = rows[1].row.children
    eq(title[1].text.text, "󰖙"); eq(title[1].text.style.font.family.name, "JetBrainsMono Nerd Font")
    eq(title[2].text.text, "  Home"); eq(title[2].text.style.font.family.name, "Josefin Sans")
    eq(rows[3].row.children[1].text.style.color, C.dim)            -- snark after a bare rule
    local heading = rows[4].column.children[1].row.children
    eq(heading[1].text.text, "DAYS"); eq(heading[1].text.style.color, C.accent)
    eq(heading[2].container.height.fixed, 1)
    eq(rows[5].row.children[1].text.text, "Friday:"); eq(rows[5].row.children[1].text.style.color, C.dim)
    eq(rows[5].row.children[2].text.style.color, C.text)           -- not dimmed by the earlier rule
end)

test("panel: tabs, blocks, unknown types skipped, bad tab falls back", function()
    local panel = { tabs = {
        { name = "Now", blocks = {
            { type = "hero", glyph = "󰖙", title = "Home", value = "46°", lines = { "Clear" } },
            { type = "grid", cells = { { "Humidity", "51%" }, { "Wind", "7" }, { "Clouds", "0%" } } },
            { type = "bogus" },
            { type = "note", text = "quip" },
        } },
        { name = "Ahead", blocks = {
            { type = "columns", cols = { { "1pm", "󰖐", "46°", "20%" } } },
            { type = "table", rows = { { "Wed", "󰖝", "46° / 30°", "0%" } } },
        } },
    } }
    local function card_rows(tab)
        return view.panel(W, C, S, panel, tab, { { label = "Radar" } })
    end
    local card9 = card_rows(9)
    local chips = tab_chips(card9)
    eq(chips[1].button.on_press.tab, 1); eq(chips[1].button.style.active.background.color, C.accent)
    eq(chips[2].button.style.active.background.color, C.none)
    local panes = tab_panes(card9)
    eq(#panes, 2, "every tab is laid out")
    eq(panes[1].column.width.fixed, S.popover_width - 28 - 2 * S.tray_pad) -- inside the text tray
    local now = panes[1].column.children
    eq(now[1].row.children[2].text.text, "46°"); eq(now[1].row.children[2].text.style.color, C.light)
    local grid = now[2].column.children
    eq(#grid, 2, "two cells to a row")
    eq(grid[1].row.children[1].column.children[1].text.text, "Humidity")
    eq(grid[1].row.children[1].column.children[1].text.style.color, C.dim)
    eq(#grid[2].row.children[2].column.children, 0, "odd cell count leaves an empty slot")
    eq(now[3].text.text, "quip"); eq(now[3].text.style.color, C.dim)
    -- the hidden tab is drawn, but in transparent colours
    local hidden = panes[2].column.children
    eq(hidden[1].row.children[1].column.children[3].text.style.color, C.none)
    eq(footer_tray(card9).child.row.children[1].button.on_press.action, 1)

    local ahead = tab_panes(card_rows(2))[1].column.children
    local col = ahead[1].row.children[1].column.children
    eq(col[2].text.style.font.family.name, "JetBrainsMono Nerd Font")
    eq(col[4].text.text, "20%"); eq(col[4].text.style.color, C.dim)
    local cells = ahead[2].column.children[1].row.children
    eq(#cells, 4); eq(cells[4].text.text, "0%"); eq(cells[4].text.halign, W.alignment.END)
end)

test("panel: a single tab draws no tab row", function()
    local rows = text_rows(view.panel(W, C, S, { tabs = { { name = "Now", blocks = { { type = "note", text = "x" } } } } }, 1, {}))
    eq(#rows, 1); eq(rows[1].column.children[1].text.text, "x")
end)

test("modules: weather has no Forecast or Radar button (both are tabs)", function()
    local b = modules.buttons("weather", { click = "t", right = "r", middle = "m" })
    eq(#b, 1); eq(b[1].label, "Location")
end)

test("panel: radar shows the asked frame native-size, else the latest", function()
    local frames = { { path = "/r/1.png", at = "9:00am" }, { path = "/r/2.png", at = "9:10am" } }
    local function radar_pane(frame, tab)
        local panel = { tabs = { { name = "Now", blocks = { { type = "note", text = "x" } } },
            { name = "Radar", blocks = { { type = "radar", frames = frames, map = { frame = frame } } } } } }
        local panes = tab_panes(view.panel(W, C, S, panel, tab, {}))
        local radar = panes[tab == 2 and 1 or 2] -- the open tab is laid out first
        return radar.column.children[1].column.children
    end
    local side = S.popover_width - 28 - 2 * S.tray_pad
    local kids = radar_pane(nil, 2)
    local function caption(k) return k[2].row.children[1].column.children[1].text.text end
    local function shown(k) return k.stack.children[2].image end
    eq(shown(kids[1]).handle.path, "/r/2.png"); eq(shown(kids[1]).width.fixed, side)
    eq(shown(kids[1]).content_fit, W.image.content_fit.NONE)
    eq(caption(kids), "9:10am  ·  latest")
    kids = radar_pane(1, 2)
    eq(shown(kids[1]).handle.path, "/r/1.png"); eq(caption(kids), "9:00am")
    eq(shown(radar_pane(99, 2)[1]).handle.path, "/r/2.png", "past the end is the latest")
    local ghost = radar_pane(nil, 1)[1]
    eq(ghost.image, nil, "a hidden radar loads no image"); eq(ghost.column.height.fixed, side)
end)

local map = require("rail.map")

test("map: picks survive a round trip; unknown ids are dropped", function()
    eq(map.serialize(map.parse(nil)), "terrain rain", "the default")
    eq(map.serialize(map.parse("vapor planes rain bogus\n")), "vapor rain planes")
    eq(map.serialize(map.parse("lights")), "lights", "rain stays off")
    local s = map.parse("terrain rain")
    eq(map.serialize(map.pick(s, "bigfoot")), "terrain rain bigfoot")
    eq(map.serialize(map.pick(s, "rain")), "terrain")
    eq(map.serialize(map.pick(s, "lights")), "lights rain")
    eq(map.pick(s, "x; reboot"), nil)
    eq(table.concat(map.needs(map.parse("lights rain iss")), ","), "lights,labels,iss")
    eq(table.concat(map.needs(map.parse("terrain silly")), ","), "terrain,silly", "silly stands in for the real names")
    eq(map.live(map.parse("rain iss")), true); eq(map.live(map.parse("rain bigfoot")), false)
end)

test("map: base, rain, names, then markers; fetched pictures before the feed's", function()
    local b = { frames = { { path = "r1s", big = "r1b", at = "9:00am" }, { path = "r2s", big = "r2b", at = "9:10am" } },
        layers = { terrain = { small = "ts", big = "tb" }, labels = { small = "ls", big = "lb" },
            planes = { small = "old", big = "old" } } }
    local o = { state = map.parse("rain planes iss"), pics = { planes = { small = "ps", big = "pb" } }, frame = 1 }
    eq(table.concat(map.paths(b, o, "small"), " "), "ts r1s ls ps", "a layer not drawn yet is left out")
    o.frame = math.huge
    eq(table.concat(map.paths(b, o, "big"), " "), "tb r2b lb pb")
    o.state = map.parse("terrain")
    eq(table.concat(map.paths(b, o, "big"), " "), "tb lb")
end)

test("map: every frame stays drawn under the base, so playback never waits on a load", function()
    local frames = { { path = "r1s", big = "r1b" }, { path = "r2s", big = "r2b" } }
    local kids = map.stack(W, { "tb", "r2b" }, 10, 10, map.frames({ frames = frames }, "big")).stack.children
    local order = {}
    for i = 2, #kids do order[#order + 1] = kids[i].image.handle.path end
    eq(table.concat(order, " "), "r1b r2b tb r2b")
end)

test("panel: the still map opens the big one, with the alerts here under it", function()
    local function kids(alerts, frames)
        local b = { type = "radar", frames = frames or { { path = "r", big = "R", at = "9:00am" } }, alerts = alerts,
            layers = { alerts = { small = "a", big = "A" } }, map = { state = map.STILL } }
        return tab_panes(view.panel(W, C, S, { tabs = { { name = "Now", blocks = {} }, { name = "Radar", blocks = { b } } } }, 2, {}))[1]
            .column.children[1].column.children
    end
    local k = kids({ rows = {} })
    eq(k[1].mouse_area.on_press.map, "big"); eq(#k[1].mouse_area.child.stack.children, 3, "alert areas and rain")
    eq(k[4].text.text, "No alerts here")
    eq(kids({ rows = {}, note = "Couldn't check for alerts" })[4].text.text, "Couldn't check for alerts")
    local row = { event = "Flood Warning", ["until"] = "until 4:00am", role = "alert" }
    k = kids({ rows = { row, row, row, row, row } })[4].column.children
    eq(#k, 4); eq(k[4].text.text, "+2 more"); eq(k[1].row.children[1].text.style.color, C.alert)
    eq(#kids({ rows = { row } }, {}), 1, "alerts show without a radar picture")
end)

test("big map: the list says what each layer found", function()
    local b = { frames = {}, layers = {} }
    local items = map.items(W, C, b, { state = map.parse("rain quakes"), pics = { quakes = { note = "1 this week" } } })
    eq(#items, #map.BASES + #map.OVERLAYS + 2); eq(items[7].msg.id, "rain"); eq(items[7].on, true)
    eq(items[11].child.column.children[2].text.text, "1 this week")
end)

test("weather icon: marked only while a warning is in force", function()
    local quiet = modules.icon("weather", { text = "x 40F", class = "weather rain" })
    eq(quiet.mark, false); eq(view.status_icon(W, C, S, "weather", quiet).button.child.stack, nil)
    local loud = modules.icon("weather", { text = "x 40F", class = "weather rain warning" })
    eq(loud.mark, true); eq(view.status_icon(W, C, S, "weather", loud).button.child.stack.children[2].container.child.text.style.color, C.alert)
end)

test("panel: radar with no frames draws nothing", function()
    local panel = { tabs = { { name = "Radar", blocks = { { type = "radar", frames = {} } } } } }
    eq(#text_rows(view.panel(W, C, S, panel, 1, {}))[1].column.children, 0)
end)

local policy = require("rail.policy")

test("feed backoff doubles to 30", function()
    eq(policy.backoff(nil), 1); eq(policy.backoff(1), 2); eq(policy.backoff(16), 30); eq(policy.backoff(30), 30)
end)

test("feed delay resets only after a frame and 10 s up", function()
    eq(policy.next_delay(8, true, 12), nil)
    eq(policy.next_delay(8, true, 2), 16, "frame then quick death")
    eq(policy.next_delay(8, false, 60), 16, "long run, no frame")
    eq(policy.next_delay(nil, false, 0), 1)
end)

test("feed interval: streaming, once, seconds", function()
    eq(policy.interval(nil), nil)
    eq(policy.interval("once"), false); eq(policy.interval("soon"), false)
    eq(policy.interval(0), false); eq(policy.interval(-5), false)
    eq(policy.interval(300), 300); eq(policy.interval("60"), 60)
end)

test("proc stat: fields counted from the last paren", function()
    local st = policy.parse_stat("4242 (we (ird) n) S 1 4242 4242 0 -1 4194560 1 2 3 4 5 6 7 8 20 0 1 0 987654 1 2")
    eq(st.pgrp, 4242); eq(st.session, 4242); eq(st.starttime, "987654")
    eq(policy.parse_stat("garbage"), nil); eq(policy.parse_stat(nil), nil)
end)

test("pgid guard: only our own session leader, never 0/1/own group", function()
    local pgid, start = policy.parse_pgid_file("4242 987654\n")
    eq(pgid, 4242); eq(start, "987654")
    eq(policy.parse_pgid_file("junk"), nil)
    local st = { pgrp = 4242, session = 4242, starttime = "987654" }
    assert(policy.may_kill(4242, "987654", st, 100))
    assert(not policy.may_kill(4242, "111", st, 100), "pid reused")
    assert(not policy.may_kill(4242, "987654", { pgrp = 4242, session = 7, starttime = "987654" }, 100))
    assert(not policy.may_kill(4242, "987654", nil, 100), "gone")
    assert(not policy.may_kill(4242, "987654", st, 4242), "own group")
    assert(not policy.may_kill(0, "1", { pgrp = 0, session = 0, starttime = "1" }, 100))
    assert(not policy.may_kill(1, "1", { pgrp = 1, session = 1, starttime = "1" }, 100))
    assert(not policy.may_kill(nil, "1", st, 100))
end)

-- Every text string in a stub widget tree.
local function all_text(t, out)
    out = out or {}
    if type(t) ~= "table" then return out end
    if type(t.text) == "table" and type(t.text.text) == "string" then out[#out + 1] = t.text.text end
    for _, v in pairs(t) do if type(v) == "table" then all_text(v, out) end end
    return out
end
local function has(t, s)
    for _, x in ipairs(all_text(t)) do if x:find(s, 1, true) then return true end end
    return false
end

local cairn = require("rail.cairn")

test("cairn: age", function()
    eq(cairn.age(1000, 990), "now"); eq(cairn.age(1000, 880), "2m")
    eq(cairn.age(10000, 2800), "2h"); eq(cairn.age(300000, 100000), "2d")
    eq(cairn.age(1000, "junk"), "now")
end)

test("cairn: groups by app newest first, filtered", function()
    local items = { { id = 3, app = "B" }, { id = 2, app = "A" }, { id = 1, app = "B" } }
    local g = cairn.groups(items)
    eq(#g, 2); eq(g[1].app, "B"); eq(#g[1].items, 2); eq(g[2].app, "A")
    eq(#cairn.groups(items, "A"), 1)
    local five = {}
    for i = 1, 5 do five[i] = { id = i, app = "app" .. i } end
    eq(#cairn.apps(five), 4)
end)

test("cairn: command builds cli args and quotes keys", function()
    local frame = { items = { { id = 7, actions = { { "default", "" }, { "it's", "Go" } } },
        { id = 8, actions = {} } } }
    eq(cairn.command({ cairn = "dismiss", id = 7 }, frame), "dismiss 7")
    eq(cairn.command({ cairn = "action", id = 7, key = "it's" }, frame), "action 7 'it'\\''s'")
    eq(cairn.command({ cairn = "default", id = 7 }, frame), "action 7 default")
    eq(cairn.command({ cairn = "default", id = 8 }, frame), nil)
    eq(cairn.command({ cairn = "open", id = 8 }, frame), "dismiss 8")
    eq(cairn.command({ cairn = "clear" }, frame), "clear")
    eq(cairn.command({ cairn = "dnd" }, frame), "dnd toggle")
    eq(cairn.command({ cairn = "rm -rf" }, frame), nil)
    eq(cairn.command({ cairn = "dismiss", id = "7; x" }, frame), nil)
end)

test("cairn: body trimmed to lines, markup stripped", function()
    eq(cairn.lines("<b>a</b>\n\nb\nc", 2), "a\nb")
    assert(utf8.len(cairn.lines(string.rep("x", 400), 2)) <= 2 * cairn.LINE + 1)
end)


local C0 = theme.colors(nil)
local function item(id, app, summary, extra)
    local it = { id = id, app = app, summary = summary, body = "b", actions = {}, urgency = 1,
        time = 1000, read = true, toast = false }
    for k, v in pairs(extra or {}) do it[k] = v end
    return it
end

test("cairn toasts: newest three with toast set", function()
    local items = {}
    for i = 5, 1, -1 do items[#items + 1] = item(i, "A", "t" .. i, { toast = i ~= 4 }) end
    local t = cairn.toasts({ items = items })
    eq(#t, 3); eq(t[1].id, 5); eq(t[2].id, 3); eq(t[3].id, 2)
    eq(#cairn.toasts({ down = true }), 0)
end)

test("cairn toasts: card shows app, age, three body lines, open on body", function()
    local it = item(9, "FluffyChat", "Dad", { body = "l1\nl2\nl3\nl4", time = 940,
        actions = { { "default", "" }, { "reply", "Reply" } } })
    local tree = cairn.stack(W, C0, theme.sizes, { it }, 1000)
    assert(has(tree, "FluffyChat · 1m")); assert(has(tree, "Dad"))
    assert(has(tree, "l1\nl2\nl3")); assert(not has(tree, "l4")); assert(has(tree, "Reply"))
    local function opens(t)
        if type(t) ~= "table" then return false end
        if t.button and t.button.on_press.cairn == "open" then return true end
        for _, v in pairs(t) do if opens(v) then return true end end
        return false
    end
    assert(opens(tree))
end)

test("cairn center: empty, down", function()
    local ui = { expanded = {}, max_height = 400 }
    assert(has(cairn.center(W, C0, theme.sizes, { items = {} }, ui, 1000), "Nothing new"))
    assert(has(cairn.center(W, C0, theme.sizes, { down = true }, ui, 1000), "cairn is not running"))
end)

test("cairn center: filters, groups, +N more, bottom row", function()
    local items = { item(5, "Signal", "s5"), item(4, "Signal", "s4"), item(3, "Signal", "s3"),
        item(2, "Signal", "s2"), item(1, "Mail", "m1", { actions = { { "reply", "Reply" } } }) }
    local ui = { expanded = {}, max_height = 400 }
    local tree = cairn.center(W, C0, theme.sizes, { items = items, dnd = true }, ui, 1060)
    local chips = footer_tray(tree).child.row.children -- Clear all / DND / Quiet get their own tray
    eq(#chips, 3)
    assert(has(tree, "All")); assert(has(tree, "Mail"))
    assert(has(tree, "SIGNAL")); assert(has(tree, "1m"))
    assert(has(tree, "s3")); assert(not has(tree, "s2")); assert(has(tree, "+1 more"))
    assert(has(tree, "Reply")); assert(has(tree, "Clear all")); assert(has(tree, "DND"))
    ui.expanded.Signal = true
    assert(has(cairn.center(W, C0, theme.sizes, { items = items }, ui, 1060), "s2"))
    ui.filter = "Mail"
    local only = cairn.center(W, C0, theme.sizes, { items = items }, ui, 1060)
    assert(has(only, "m1")); assert(not has(only, "s5"))
end)

test("cairn center: long lists scroll", function()
    local items = {}
    for i = 1, 8 do items[i] = item(i, "app" .. i, "x" .. i) end
    local tree = cairn.center(W, C0, theme.sizes, { items = items }, { expanded = {}, max_height = 300 }, 1000)
    local function find_scroll(t)
        if type(t) ~= "table" then return nil end
        if t.scrollable and t.scrollable.direction.vertical then return t.scrollable end
        for _, v in pairs(t) do local s = find_scroll(v); if s then return s end end
    end
    local s = find_scroll(tree)
    assert(s, "no scrollable"); eq(s.height.fixed, 300)
end)

test("cairn center: a filter keeps the list height", function()
    local function find_scroll(t)
        if type(t) ~= "table" then return nil end
        if t.scrollable and t.scrollable.direction.vertical then return t.scrollable end
        for _, v in pairs(t) do local s = find_scroll(v); if s then return s end end
    end
    local items = { item(3, "Signal", "s3"), item(2, "Signal", "s2"),
        item(1, "Mail", "m1", { actions = { { "reply", "Reply" } } }) }
    local ui = { expanded = {}, max_height = 900 }
    local all = find_scroll(cairn.center(W, C0, theme.sizes, { items = items }, ui, 1000)).height.fixed
    ui.filter = "Mail"
    eq(find_scroll(cairn.center(W, C0, theme.sizes, { items = items }, ui, 1000)).height.fixed, all)
    ui.filter = "Gone"
    local gone = cairn.center(W, C0, theme.sizes, { items = items }, ui, 1000)
    assert(has(gone, "Nothing new")); eq(find_scroll(gone).height.fixed, all)
    assert(all > 100 and all < 900, tostring(all))
end)

local sky = require("rail.sky")

local function find(t, key)
    if type(t) ~= "table" then return nil end
    if t[key] then return t[key] end
    for _, v in pairs(t) do local f = find(v, key); if f then return f end end
end

test("sky.read: family and intensity from the feed class", function()
    local f, i = sky.read({ class = "weather cloud cloud-heavy" })
    eq(f, "cloud"); eq(i, "heavy")
    eq(sky.read({ class = { "weather", "storm", "storm-heavy" } }), "storm")
    eq(sky.read({ class = "weather error" }), nil); eq(sky.read(nil), nil)
end)

test("sky.colors: clear sky and unknown leave colours alone", function()
    local same = sky.colors(C0, "sun")
    eq(same.rail, C0.rail); eq(sky.colors(C0, nil).text, C0.text)
end)

test("sky.colors: storm dims, a flash lights backgrounds but not text", function()
    local dark = sky.colors(C0, "storm", 0)
    local lit = sky.colors(C0, "storm", 1)
    assert(dark.rail.red <= C0.rail.red + 1e-9)
    eq(lit.rail.red, C0.light.red); eq(lit.well.alpha, 1)
    eq(lit.text, C0.text)
end)

test("sky.rail_anchor: up from the bottom to the weather icon, nil without one", function()
    local S0 = { glyph = 18, value = 10 }
    local status = { { name = "weather", icon = { glyph = "x", value = "40" } },
        { name = "notification", icon = { glyph = "b" } }, { name = "power", icon = { glyph = "p" } } }
    local a = sky.rail_anchor(S0, status)
    eq(a % 8, 0)
    assert(a > 2 * 30 and a < 2 * 60, "anchor " .. a)
    local last = sky.rail_anchor(S0, { { name = "weather", icon = { glyph = "x" } } })
    assert(last < a)
    eq(sky.rail_anchor(S0, { { name = "volume", icon = {} } }), nil)
    eq(sky.rail_anchor(S0, nil), nil)
end)

local S1 = { glyph = 18, value = 10 }
local function icon(v) return { glyph = "x", value = v } end
local stack = { -- the single-display rail, top to bottom
    { name = "fleet", icon = icon() }, { name = "sqlch", icon = icon() }, { name = "network", icon = icon() },
    { name = "bluetooth", icon = icon() }, { name = "volume", icon = icon("40") },
    { name = "weather", icon = icon("40") }, { name = "notification", icon = icon() },
    { name = "mug", icon = icon() }, { name = "battery", icon = icon("90") }, { name = "power", icon = icon() },
}

test("sky.fade: 1 at the icon, 0 at the reach, falling", function()
    eq(sky.fade(0), 1)
    eq(sky.fade(sky.reach), 0); eq(sky.fade(sky.reach + 40), 0)
    assert(sky.fade(40) > sky.fade(120))
end)

test("sky.strength: heavy beside weather, fading up the rail, none far below", function()
    local s = sky.strength(S1, stack)
    eq(s.weather, 1)
    assert(s.volume > s.bluetooth and s.bluetooth > s.network and s.network > s.sqlch and s.sqlch >= s.fleet,
        "up the rail must fall off")
    assert(s.volume > 0.5, "volume " .. s.volume)
    assert(s.fleet < 0.1, "fleet " .. s.fleet)
    assert(s.notification > 0 and s.notification < s.volume, "notification is sparse")
    eq(s.mug, 0); eq(s.battery, 0)
    eq(s.clock, nil)
end)

test("sky.strength: symmetric before weights", function()
    local plain = { { name = "a", icon = icon() }, { name = "weather", icon = icon() }, { name = "b", icon = icon() } }
    local s = sky.strength(S1, plain)
    assert(math.abs(s.a - s.b) < 1e-9, s.a .. " vs " .. s.b)
end)

test("sky.strength: a rail without the weather icon has no sky", function()
    local left = { stack[1], stack[2], stack[3], stack[4], stack[5] }
    eq(next(sky.strength(S1, left)), nil)
    eq(next(sky.strength(S1, nil)), nil)
end)

test("sky.card_job: a picture per family, colour and strength; refuses odd input", function()
    local s = { family = "rain", intensity = "heavy", colour = "#9fafe9", dir = "/c/glow",
        python = "/nix/py", script = "/s/weather_mood.py" }
    local job = sky.card_job(s, 55)
    eq(job.out, "/c/glow/card3/rain-heavy-9fafe9-55.png")
    assert(job.cmd:find("'/nix/py' '/s/weather_mood.py' card rain heavy '#9fafe9' 55 '/c/glow/card3/rain-heavy-9fafe9-55.png'", 1, true), job.cmd)
    eq(sky.card_job(s, 0), nil)
    eq(sky.card_job(nil, 55), nil)
    s.dir = "/c'/glow"
    eq(sky.card_job(s, 55), nil)
end)

test("sky.rail_job: a picture per size, refuses odd input", function()
    local s = { family = "rain", intensity = "heavy", colour = "#9fafe9", dir = "/c/glow",
        python = "/nix/py", script = "/s/weather_mood.py" }
    local job = sky.rail_job(s, 51, 1080, 240)
    eq(job.out, "/c/glow/rail/rain-heavy-9fafe9-51x1080-240.png")
    assert(job.cmd:find("'/nix/py' '/s/weather_mood.py' rail rain heavy '#9fafe9' 51 1080 240", 1, true), job.cmd)
    eq(sky.rail_job(s, 51, 1080, nil), nil)
    eq(sky.rail_job(nil, 51, 1080, 240), nil)
    local bad = {}
    for k, v in pairs(s) do bad[k] = v end
    bad.family = "rain; rm"
    eq(sky.rail_job(bad, 51, 1080, 240), nil)
    bad.family, bad.dir = "rain", "/c/it's"
    eq(sky.rail_job(bad, 51, 1080, 240), nil)
end)

test("sky jobs: a missing dir/python/script field refuses, whichever it is", function()
    for _, field in ipairs({ "dir", "python", "script" }) do
        local s = { family = "rain", intensity = "heavy", colour = "#9fafe9", dir = "/c/glow",
            python = "/nix/py", script = "/s/weather_mood.py" }
        s[field] = nil
        eq(sky.rail_job(s, 51, 1080, 240), nil, field)
        eq(sky.card_job(s, 55), nil, field)
    end
end)

test("view.rail: a sky picture goes under the icons", function()
    W.stack = function(t) return { stack = t } end
    local model = { side = "right", tags = {}, status = {}, sky = "/c/rail/rain.png" }
    local drawn = find(view.rail(W, C, S, model), "image")
    eq(drawn and drawn.handle.path, "/c/rail/rain.png")
    model.sky = nil
    eq(find(view.rail(W, C, S, model), "image"), nil)
    W.stack = nil
end)

test("sky.strike: starts bright, ends dark, every step bounded", function()
    for _, r in ipairs({ 0, 0.5, 0.999 }) do
        local steps = sky.strike(function() return r end)
        assert(steps[1][1] > 0.5); eq(steps[#steps][1], 0)
        for _, st in ipairs(steps) do assert(st[1] >= 0 and st[1] <= 1 and st[2] >= 0 and st[2] < 0.2) end
    end
    local g = sky.gap(function() return 0 end); assert(g >= 4 and sky.gap(function() return 1 end) <= 12)
end)

test("hero: a glow PNG replaces the glyph and value runs", function()
    local img = { path = "/x.png", width = 40, height = 30 }
    local hero = { type = "hero", glyph = "g", title = "Town", value = "72°", glow = { glyph = img, value = img } }
    local card = view.panel(W, C0, S, { tabs = { { name = "Now", blocks = { hero } } } }, 1, {})
    local im = find(card, "image")
    assert(im, "no image"); eq(im.handle.path, "/x.png"); eq(im.width.fixed, 40)
    assert(not has(card, "72°"))
    local plain = view.panel(W, C0, S, { tabs = { { name = "Now", blocks = { { type = "hero", value = "72°",
        glow = { value = { path = "/x.png" } } } } } } }, 1, {})
    assert(has(plain, "72°"), "a glow without a size falls back to text")
end)

test("theme.colors: palette keys resolved, bad ones dropped", function()
    local c = theme.colors({ STAR = "#00ff00", BAD = "nope" })
    eq(c.palette.STAR.green, 1.0); eq(c.palette.BAD, nil)
    eq(next(theme.colors(nil).palette), nil)
end)

local CP = theme.colors({ PIT = "#101010", LIGHT = "#ffffff", DAWN = "#c0c0c0", NIGHT = "#000000",
    ECLIPSE = "#00ffff", STAR = "#0000ff", FLARE = "#ff0000", SUN = "#ffaa00" })

test("sky.dress: accent, rule and heat from mood keys; nil mood is a no-op", function()
    local d = sky.dress(CP, { accent = "ECLIPSE", heat = "FLARE" })
    eq(d.mood_accent.blue, 1.0); eq(d.mood_accent.red, 0)
    eq(d.mood_rule.alpha, 0.35)
    eq(d.mood_heat.red, 1.0)
    eq(d.rail, CP.rail)
    eq(sky.dress(CP, nil), CP)
    eq(sky.dress(CP, { accent = "MISSING" }).mood_accent, nil)
end)

test("sky.colors: storm dims the dressed accent; palette table passes through", function()
    local dressed = sky.dress(CP, { accent = "ECLIPSE" })
    local stormy = sky.colors(dressed, "storm")
    assert(stormy.mood_accent.blue < 1, "accent dimmed")
    eq(stormy.palette, CP.palette)
end)

test("sky.colors: pictured skies leave every colour alone", function()
    for _, family in ipairs({ "cloud", "fog", "rain", "snow" }) do
        eq(sky.colors(CP, family).rail, CP.rail)
        eq(sky.colors(CP, family).text, CP.text)
    end
end)

test("sky.box: the well goes opaque over the card", function()
    local b = sky.box(CP)
    eq(b.well.alpha, 1); eq(CP.well.alpha, 0.6)
    assert(math.abs(b.well.red - CP.rail.red * 0.4) < 1e-9)
end)

local function colors_of(t, s, out)
    -- every colour a text with string s is drawn in
    out = out or {}
    if type(t) ~= "table" then return out end
    if type(t.text) == "table" and t.text.text == s then out[#out + 1] = t.text.style.color end
    for _, v in pairs(t) do if type(v) == "table" then colors_of(v, s, out) end end
    return out
end
local DRESSED = sky.dress(CP, { accent = "ECLIPSE", heat = "FLARE" })
local function now_card(blocks, C)
    return view.panel(W, C or DRESSED, S, { tabs = { { name = "Now", blocks = blocks }, { name = "Ahead", blocks = {} } } }, 1, {})
end

test("mood: section label and active tab take the accent", function()
    local card = now_card({ { type = "section", label = "Sun" } })
    eq(colors_of(card, "SUN")[1], DRESSED.mood_accent)
    eq(colors_of(card, "Now")[1], DRESSED.on_accent)
    local now = tab_chips(card)[1]
    eq(now.button.style.active.background.color, DRESSED.mood_accent)
end)

test("mood: no mood takes the theme accent", function()
    local card = now_card({ { type = "section", label = "Sun" } }, CP)
    eq(colors_of(card, "SUN")[1], CP.accent)
end)

test("hero: glyph in accent, number in heat, badges with keys, marked line", function()
    local hero = { type = "hero", glyph = "g", title = "Home", value = "34°", lines = { "Clear", "▲ 60°" },
        mark_line = 2, badges = { { text = "gusty" }, { text = "rain in 40m", key = "STAR" } } }
    local card = now_card({ hero })
    eq(colors_of(card, "g  ")[1], DRESSED.mood_accent)
    eq(colors_of(card, "34°")[1], DRESSED.mood_heat)
    eq(colors_of(card, "gusty")[1], DRESSED.light)
    eq(colors_of(card, "rain in 40m")[1], CP.palette.STAR)
    eq(colors_of(card, "▲ 60°")[1], DRESSED.light)
    eq(colors_of(card, "Clear")[1], DRESSED.text)
end)

test("grid: a marked cell's value is bright", function()
    local card = now_card({ { type = "grid", cells = { { "Wind", "20 mph", true }, { "Clouds", "0%" } } } })
    eq(colors_of(card, "20 mph")[1], DRESSED.light)
    eq(colors_of(card, "0%")[1], DRESSED.text)
end)

test("badges block draws keyed pills, ghost panes stay invisible", function()
    local card = view.panel(W, DRESSED, S, { tabs = { { name = "Now", blocks = {} },
        { name = "Ahead", blocks = { { type = "badges", items = { { text = "Rain likely", key = "STAR" } } } } } } }, 1, {})
    eq(colors_of(card, "Rain likely")[1], DRESSED.none)
end)


local function ahead_card(blocks)
    return view.panel(W, DRESSED, S, { tabs = { { name = "Ahead", blocks = blocks } } }, 1, {}, nil, nil,
        { glyph = "g", title = "Weather" })
end

test("hours: glyph, temperature and rain chance coloured by keys; empty pop hidden", function()
    local card = ahead_card({ { type = "hours", slots = {
        { label = "7pm", glyph = "m", temp = "40°", pop = "", glyph_key = "ECLIPSE", heat_key = "STAR" },
        { label = "1am", glyph = "r", temp = "38°", pop = "80%", glyph_key = "STAR", heat_key = "STAR",
          pop_spec = { key = "STAR", alpha = 1, bold = true } } } } })
    eq(colors_of(card, "m")[1], CP.palette.ECLIPSE)
    eq(colors_of(card, "40°")[1], CP.palette.STAR)
    eq(colors_of(card, "80%")[1].alpha, 1)
    eq(#colors_of(card, ""), 0, "an empty pop draws no text")
end)

test("days: range bar spans lo..hi on the week's scale, marked day bright", function()
    local card = ahead_card({ { type = "days", min = 30, max = 70, rows = {
        { day = "Thu", glyph = "c", lo = 30, hi = 50, pop = "", glyph_key = "HAZE",
          lo_key = "STAR", hi_key = "FLARE", mark = true } } } })
    local bar = view.range_bar(W, DRESSED, 30, 50, 30, 70, "STAR", "FLARE")
    local segs = bar.container.child.row.children
    eq(segs[1].container.width.fixed, 0)                    -- starts at the week's min
    eq(segs[2].container.width.fixed + segs[3].container.width.fixed, 45) -- half the 90px track
    eq(segs[2].container.style.background.color, CP.palette.STAR)
    eq(segs[3].container.style.background.color, CP.palette.FLARE)
    eq(colors_of(card, "Thu •")[1], DRESSED.light)
    assert(has(card, "30°") and has(card, "50°"))
end)

test("range bar: a flat week and a one-degree day still draw", function()
    local segs = view.range_bar(W, DRESSED, 40, 40, 40, 40, "STAR", "STAR").container.child.row.children
    assert(segs[2].container.width.fixed + segs[3].container.width.fixed >= 4)
end)

test("sky.dress: frame from the mood key at half alpha, nil when missing", function()
    local d = sky.dress(CP, { frame = "STAR" })
    eq(d.frame.blue, 1.0); eq(d.frame.alpha, 0.5)
    eq(sky.dress(CP, { frame = "MISSING" }).frame, nil)
    eq(sky.dress(CP, {}).frame, nil)
end)

local function card_style(card) return card.container.child.container.style end

local function boxed(B)
    return view.panel(W, DRESSED, S, { tabs = { { name = "Now", blocks = { { type = "hero", title = "Town" } } },
        { name = "Ahead", blocks = {} } } }, 1, {}, B)
end

test("panel: tab bar on the plain card, the open tab in a box of B's colours", function()
    local framed = sky.dress(CP, { frame = "STAR" })
    local B = sky.colors(sky.box(framed), "storm")
    local card = view.panel(W, framed, S, { tabs = { { name = "Now", blocks = { { type = "hero", title = "Town" } } },
        { name = "Ahead", blocks = {} } } }, 1, { { label = "Go" } }, B)
    local blocks = card_blocks(card)
    assert(blocks[3].container.child.row, "tab bar under the header, outside the box")
    local box = blocks[5].container
    eq(box.style.background.color, B.well); eq(box.style.border.color, B.frame)
    eq(blocks[7].container.style.background.color, framed.well, "footer stays plain")
    eq(blocks[7].container.style.border.color, framed.rim, "footer keeps the plain rim")
    eq(card_style(card).background.color, framed.rail); eq(card_style(card).border.color, framed.edge)
    eq(colors_of(card, "Town")[1], B.light)
end)

test("panel: without B the box takes C and the plain rim", function()
    local box = card_blocks(boxed(nil))[5].container
    eq(box.style.background.color, DRESSED.well); eq(box.style.border.color, DRESSED.rim)
end)

test("panel: the weather picture covers the first tab only", function()
    W.stack = function(t) return { stack = t } end
    W.image = W.image or { content_fit = { NONE = 4 } }
    local panel = { tabs = { { name = "Now", blocks = {} }, { name = "Ahead", blocks = {} } } }
    local here = arg[0] -- any readable file stands in for the picture
    local now = view.panel(W, DRESSED, theme.sizes, panel, 1, nil, DRESSED, here)
    local ahead = view.panel(W, DRESSED, theme.sizes, panel, 2, nil, DRESSED, here)
    W.stack = nil
    assert(find(now, "stack"), "Now has the picture")
    eq(find(ahead, "stack"), nil)
end)

local function count(node, key, n)
    n = n or 0
    if type(node) ~= "table" then return n end
    if node[key] then n = n + 1 end
    for _, v in pairs(node) do n = count(v, key, n) end
    return n
end

test("hours and days: a slot with a sky gets a picture, hidden tabs load none", function()
    W.stack = function(t) return { stack = t } end
    local here = arg[0]
    local blocks = {
        { type = "hours", slots = { { label = "7pm", glyph = "r", temp = "40°", sky = here },
            { label = "10pm", glyph = "m", temp = "38°" } } },
        { type = "days", min = 30, max = 70, rows = {
            { day = "Thu", glyph = "c", lo = 30, hi = 50, sky = here },
            { day = "Fri", glyph = "s", lo = 30, hi = 50 } } } }
    local shown = ahead_card(blocks)
    local hidden = view.panel(W, DRESSED, S, { tabs = { { name = "Now", blocks = {} },
        { name = "Ahead", blocks = blocks } } }, 1, {})
    W.stack = nil
    eq(count(shown, "image"), 2)
    eq(count(hidden, "image"), 0)
    assert(has(shown, "10pm") and has(shown, "Fri"), "plain slots still draw")
end)

test("modules.icon: fleet counts hosts out of step, quiet when in step", function()
    local ok = modules.icon("fleet", { text = "<span>󰒋</span> <span alpha=\"1%\">0</span>", class = "ok" })
    eq(ok.glyph, "󰒋"); eq(ok.value, nil); eq(ok.role, "text")
    local warn = modules.icon("fleet", { text = "<span>󰒋</span> 2", class = "warn" })
    eq(warn.value, "2"); eq(warn.role, "text"); eq(warn.value_role, "alert")
    eq(modules.icon("fleet", { text = "󰒋 1", class = "bad" }).role, "alert")
    eq(modules.icon("fleet", { text = "󰒋 0", class = "stale" }).role, "dim")
    local b = modules.buttons("fleet", { click = "q", right = "r" })
    eq(#b, 2); eq(b[1].label, "Quivr"); eq(b[2].cmd, "r")
end)

test("table block: role colours the glyph, label_width widens the first stop", function()
    local pal = theme.colors({ AURORA = "#ff0000" })
    local tree = view.panel(W, pal, S, { tabs = { { name = "Fleet", blocks = {
        { type = "table", label_width = 72, rows = { { "desktop", "▲", "2 behind", "1h", "AURORA" },
            { "pi", "✕", "down", nil, "alert" } } } } } } }, 1, {})
    local seen = {}
    local function walk(t)
        if type(t) ~= "table" then return end
        if t.text and type(t.text) == "table" and t.text.text then seen[t.text.text] = t.text end
        for _, v in pairs(t) do walk(v) end
    end
    walk(tree)
    eq(seen["desktop"].width.fixed, 72)
    eq(seen["▲"].style.color.red, 1)
    eq(seen["✕"].style.color, pal.alert)
end)

test("mug: shown only while the feed has a reading", function()
    local m = require("rail.modules")
    eq(m.present("mug", nil), false)
    eq(m.present("mug", { text = "", class = "away" }), false)
    eq(m.present("mug", { text = "󰅶 57", class = "" }), true)
    eq(m.present("volume", nil), true, "other modules never hide")
end)

test("mug: colour by state, no temperature when empty", function()
    local m = require("rail.modules")
    local i = m.icon("mug", { text = "󰅶 57", class = "perfect" })
    eq(i.role, "live"); eq(i.value, "57"); eq(i.glyph, "󰅶")
    eq(m.icon("mug", { text = "󰅶 40", class = "" }).role, "text")
    local e = m.icon("mug", { text = "󰅶", class = "empty" })
    eq(e.role, "dim"); eq(e.value, nil)
    eq(m.icon("mug", { text = "󰅶 40", class = "low" }).role, "alert")
    eq(m.icon("mug", { text = "󰅶", class = "low empty" }).role, "alert")
end)

test("sqlch: the rail card draws track, artist and details, no waybar hints", function()
    local panel = { tabs = { { name = "Now", blocks = {
        { type = "hero", glyph = "󰎆", title = "Sweet Sour", value = "", lines = { "Band Of Skulls" },
          mark_line = 1, badges = { { text = "Rock", key = "SUN" } } },
        { type = "rule" },
        { type = "grid", cells = { { "Station", "YNOT Radio", true }, { "Status", "Playing" },
            { "Plays", "395" }, { "Stream", "streaming.live365.com" } } },
    } } } }
    local tree = view.panel(W, C, S, panel, 1, { { label = "Prev" } }, nil, nil, { glyph = "x", title = "sqlch" })
    for _, s in ipairs({ "Sweet Sour", "Band Of Skulls", "Rock", "YNOT Radio", "395", "streaming.live365.com" }) do
        assert(has(tree, s), "missing " .. s)
    end
    assert(not has(tree, "Right-click"), "waybar hint leaked")
end)

test("ui.veil: base alone without a picture or a stack, wrapped when both", function()
    local ui = require("ui")
    local base = W.container({})
    eq(ui.veil(W, base, "/x.png", 6), base)
    W.stack = function(t) return { stack = t } end
    local real = ui.image_ok
    ui.image_ok = function(p) return p == "/x.png" end
    eq(ui.veil(W, base, "/y.png", 6), base)
    assert(ui.veil(W, base, "/x.png", 6) ~= base)
    ui.image_ok = real
    W.stack = nil
end)

test("view.popover: overlay param adds the picture to the content tray", function()
    local lines = require("rail.markup").parse("hello")
    W.stack = function(t) return { stack = t } end
    eq(find(view.popover(W, C, S, lines, {}, nil, nil), "image"), nil)
    local dressed = find(view.popover(W, C, S, lines, {}, nil, "/c/sky.png"), "image")
    eq(dressed and dressed.handle.path, "/c/sky.png")
    W.stack = nil
end)

if failures > 0 then os.exit(1) end
