-- Unit tests for the Look page's pure parts (sun.lua, look.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_look.lua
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
local function near(a, b, tol, msg)
    if math.abs(a - b) > tol then error((msg or "") .. " expected " .. b .. " ± " .. tol .. ", got " .. a, 2) end
end

local sun = require("sun")
-- Philadelphia-ish
local LAT, LON = 39.95, -75.17
local function utc(y, mo, d, h, mi)
    -- days from civil (Howard Hinnant), no os.time timezone games
    y = mo <= 2 and y - 1 or y
    local era = (y >= 0 and y or y - 399) // 400
    local yoe = y - era * 400
    local mp = (mo + 9) % 12
    local doy = (153 * mp + 2) // 5 + d - 1
    local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return (era * 146097 + doe - 719468) * 86400 + h * 3600 + (mi or 0) * 60
end

test("sun.position: noon heights at the solstices and equinox", function()
    local _, june = sun.position(utc(2026, 6, 21, 17, 0), LAT, LON)
    local _, dec = sun.position(utc(2026, 12, 21, 17, 0), LAT, LON)
    local _, mar = sun.position(utc(2026, 3, 20, 17, 0), LAT, LON)
    near(june, 73.5, 0.6, "june"); near(dec, 26.6, 0.6, "december"); near(mar, 50.0, 0.8, "march")
end)

test("sun.position: horizon at published sunrise, peak near solar noon", function()
    -- 2026-06-21 sunrise ~05:33 EDT = 09:33 UTC; refraction puts the centre at -0.83°
    local el = sun.position(utc(2026, 6, 21, 9, 33), LAT, LON)
    near(el, -0.83, 0.8, "sunrise")
    local noon_el, noon, rising = sun.position(utc(2026, 6, 21, 17, 3), LAT, LON)
    near(noon_el, noon, 0.5, "solar noon")
    local _, _, morning = sun.position(utc(2026, 6, 21, 14, 0), LAT, LON)
    eq(morning, true); eq(select(3, sun.position(utc(2026, 6, 21, 20, 0), LAT, LON)), false)
    eq(type(rising), "boolean")
end)

test("sun.fraction: 0 at night, 1 at noon in winter and summer alike", function()
    eq(sun.fraction(utc(2026, 12, 21, 5, 0), LAT, LON), 0)
    near(sun.fraction(utc(2026, 12, 21, 17, 0), LAT, LON), 1, 0.02, "winter noon")
    near(sun.fraction(utc(2026, 6, 21, 17, 3), LAT, LON), 1, 0.02, "summer noon")
end)

test("sun.picks: pair differs, follows the day, lone avoids both", function()
    local p = sun.picks(0, true, 7)
    eq(p.left, 1); eq(p.right, 2); eq(p.lone, 3)
    p = sun.picks(1, true, 7) -- noon, at the top: the neighbour has to be darker
    eq(p.left, 7); eq(p.right, 6); eq(p.lone, 5)
    p = sun.picks(0.5, false, 7)
    eq(p.left, 4); eq(p.right, 3); eq(p.lone, 2)
    p = sun.picks(0.5, true, 2)
    eq(p.lone, p.left) -- under three pictures, no third to give
    eq(sun.picks(0.3, true, 0).left, nil)
end)

test("sun.schedule: covers the day, darkest at both ends, brightest at noon", function()
    local w = sun.schedule(utc(2026, 6, 21, 4, 0), LAT, LON, 7) -- local midnight EDT
    eq(w[1].from, utc(2026, 6, 21, 4, 0)); eq(w[#w].to, utc(2026, 6, 22, 4, 0))
    eq(w[1].index, 1); eq(w[#w].index, 1)
    local top = 0
    for i, x in ipairs(w) do
        if i > 1 then eq(x.from, w[i - 1].to) end
        top = math.max(top, x.index)
    end
    eq(top, 7)
end)

test("sun.location: the chosen saved location", function()
    local json = [[{
  "USE_LOCATION": "Work",
  "SAVED_LOCATIONS": [
    { "name": "Home", "lat": 1.5, "lon": 2.5 },
    { "name": "Work", "lat": -33.86, "lon": 151.2 }
  ]
}]]
    local lat, lon, name = sun.location(json)
    eq(lat, -33.86); eq(lon, 151.2); eq(name, "Work")
    eq(sun.location('{"USE_LOCATION": null, "SAVED_LOCATIONS": []}'), nil)
    eq(sun.location(nil), nil)
end)

local look = require("look")

test("look.clean: defaults, unknown keys and values dropped", function()
    local t = look.clean({ wallpaper = "solid", transition = "wobble", junk = 1 })
    eq(t.wallpaper, "solid"); eq(t.transition, "fade"); eq(t.junk, nil)
    eq(look.clean(nil).wallpaper, "sun")
end)

test("look.serialize: round-trips through load", function()
    local t = look.clean({ wallpaper = "theme", transition = "zoom" })
    local back = load(look.serialize(t))()
    eq(back.wallpaper, "theme"); eq(back.transition, "zoom")
end)

test("look.set: writes the file, refuses bad values", function()
    local dir = os.tmpname()
    os.remove(dir)
    look.PATH = dir
    eq(look.set("wallpaper", "nope"), false)
    eq(look.set("wallpaper", "solid"), true)
    eq(dofile(dir).wallpaper, "solid")
    os.remove(dir)
end)

local sections = require("panel.sections")

test("sections.wall_name: by the theme slug", function()
    eq(sections.wall_name("wallpaper-moss-violet-dark.png", "moss-violet-dark"), "main")
    eq(sections.wall_name("wallpaper-olive-plum-nix-flake.png", "olive-plum"), "nix-flake")
    eq(sections.wall_name("wallpaper-x-pos2.png"), "pos2")
end)

test("look rows: wallpaper card, schedule grouped by picture, current lit", function()
    local set = { { file = "wallpaper-t.png" }, { file = "wallpaper-t-pos1.png" } }
    local st = { theme = { slug = "t", mode = "dark" }, transition = "fade", set = set,
        wall = { wanted = "sun", mode = "sun", place = "Home", shown = { ["DP-1"] = "wallpaper-t-pos1.png" } },
        schedule = { { index = 1, from = 0, to = 3600 }, { index = 2, from = 3600, to = 7200 }, { index = 1, from = 7200, to = 86400 } } }
    local rows = sections.rows("theme", st, {})
    local found = {}
    for _, r in ipairs(rows) do
        if r.kind == "keys" then found[#found + 1] = r end
        if r.kind == "choice" and r.label == "Transition" then found.transition = true end
    end
    eq(found.transition, true)
    eq(#found, 2); eq(found[1].desc, "   main"); eq(#found[1].chips, 2); eq(found[2].desc, "● pos1")
    local a = sections.press({ act = "look", key = "wallpaper", value = "solid" }, st, {})
    eq(a.look.key, "wallpaper"); eq(a.look.value, "solid")
end)

test("look rows: a missing set offers to build it", function()
    local st = { theme = { slug = "t" }, wall = { wanted = "sun", mode = "theme", reason = "No wallpaper set yet: switch theme once to build it" } }
    local build = false
    for _, r in ipairs(sections.rows("theme", st, {})) do
        if r.kind == "actions" and r.label == "Build the set" then build = true end
    end
    eq(build, true)
end)

local read = require("panel.read")
local theme = require("rail.theme")

test("read.swatches: colours, mode, current; old drmis output gives none", function()
    local l = read.swatches("charcoal-cyan Dark #0f1822 #1f4651 #63e7f9 #b0a3f7 #63e7f9 #e8e6e6 #4a8cf8 #f7958c \n"
        .. "moss-violet Light #ffffff #eeeeee #123456 - #654321 #000000 #abcdef - ●\n")
    eq(#l, 2); eq(l[1].mode, "dark"); eq(l[1].colors.SUN, "#63e7f9"); eq(l[1].current, false)
    eq(l[1].colors.MOON, "#4a8cf8"); eq(l[1].colors.STAR, "#f7958c")
    eq(l[2].current, true); eq(l[2].colors.METEOR, nil); eq(l[2].colors.MOON, "#abcdef"); eq(l[2].colors.STAR, nil)
    eq(#read.swatches("  charcoal-cyan            Dark\n"), 0)
end)

test("read.swatches: a drmis from before MOON and STAR still reads", function()
    local l = read.swatches("a Dark #000000 #111111 #222222 #333333 #444444 #555555 ●\n")
    eq(#l, 1); eq(l[1].current, true); eq(l[1].colors.LIGHT, "#555555"); eq(l[1].colors.MOON, nil)
end)

test("theme.colors: accent takes the key, its old role takes SUN", function()
    local pal = { SUN = "#111111", METEOR = "#222222", FLARE = "#333333", MOON = "#444444", STAR = "#555555" }
    local function hex(c) local function b(v) return math.floor(v * 255 + 0.5) end; return string.format("#%02x%02x%02x", b(c.red), b(c.green), b(c.blue)) end
    theme.accent = "METEOR"
    local c = theme.colors(pal)
    eq(hex(c.accent), "#222222"); eq(hex(c.live), "#111111"); eq(hex(c.alert), "#333333")
    for key, want in pairs({ MOON = "#444444", STAR = "#555555" }) do
        theme.accent = key
        c = theme.colors(pal)
        eq(hex(c.accent), want); eq(hex(c.live), "#222222"); eq(hex(c.alert), "#333333")
    end
    for _, bad in ipairs({ "FLARE", "bogus" }) do -- FLARE is the alert, never an accent
        theme.accent = bad
        eq(hex(theme.colors(pal).accent), "#111111")
    end
    theme.accent = "SUN"
end)

test("sun.mode_at: light at noon, dark at midnight", function()
    eq(sun.mode_at(utc(2026, 12, 21, 17, 0), LAT, LON), "light")
    eq(sun.mode_at(utc(2026, 12, 21, 5, 0), LAT, LON), "dark")
end)

test("look rows: swatches for the current mode, press sets the theme; accent reloads", function()
    local st = { theme = { slug = "a", mode = "dark" }, wall = {}, accent = "SUN", automode = "off",
        swatches = read.swatches("a Dark #000000 #111111 #222222 #333333 #444444 #555555 ●\n"
            .. "b Dark #000000 #111111 #222222 #333333 #444444 #555555\n"
            .. "c Light #000000 #111111 #222222 #333333 #444444 #555555\n") }
    local rows = sections.rows("theme", st, {})
    local grid
    for _, r in ipairs(rows) do if r.kind == "palettes" then grid = r end end
    eq(#grid.cards, 2); eq(grid.cards[1].msg, nil); eq(grid.cards[2].msg.slug, "b")
    local ui = {}
    eq(grid.open, false)
    eq(sections.press(grid.toggle, st, ui).redraw, true); eq(ui.drop, "palettes")
    eq(sections.press({ act = "theme_set", slug = "b" }, st, ui).sh, "drmis set 'b'"); eq(ui.drop, nil, "picking closes it")
    sections.press(grid.toggle, st, ui); sections.press(grid.toggle, st, ui); eq(ui.drop, nil, "toggles shut")
    eq(sections.press({ act = "theme_set", slug = "x; reboot" }, st, {}), nil)
    eq(sections.press({ act = "look", key = "accent", value = "MOON" }, st, {}).reload, true)
    eq(sections.press({ act = "look", key = "automode", value = "sun" }, st, {}).reload, nil)
end)

test("look.step: next numeric choice, nil past the end", function()
    local dir = os.tmpname(); os.remove(dir); look.PATH = dir
    look.set("gaps", "8")
    eq(look.step("gaps", 1), "12"); eq(look.step("gaps", -1), "4")
    look.set("gaps", "24"); eq(look.step("gaps", 1), nil)
    look.set("border", "0"); eq(look.step("border", -1), nil)
    os.remove(dir)
end)

test("leaf: border 0 rounds the window and draws no border", function()
    local leaf = require("leaf")
    local radius, decorated
    local w = { set_corner_radius = function(_, r) radius = r end }
    local Snow = { integration = { focus_border = function() return { decorate = function() decorated = true end } end } }
    leaf.radius, leaf.thickness = leaf.SHAPES.round, 0
    leaf.decorate(Snow, w)
    eq(radius.top_right, 14); eq(decorated, nil)
    leaf.thickness = 2
    leaf.decorate(Snow, w)
    eq(decorated, true)
end)

test("look rows: windows card; steps and choices reload", function()
    local st = { theme = { slug = "a", mode = "dark" }, wall = {}, look = look.clean({ corners = "round", gaps = "16" }) }
    local seen = {}
    for _, r in ipairs(sections.rows("windows", st, {})) do seen[r.label or r.text or ""] = r end
    eq(seen["Gaps"].value, "16 px"); eq(seen["Corners"].options[3].on, true)
    eq(sections.press({ act = "look", key = "corners", value = "square" }, st, {}).reload, true)
    eq(sections.press({ act = "look_step", key = "gaps", dir = 5 }, st, {}), nil)
end)

test("look hidden: validated list, toggled in ICONS order", function()
    local dir = os.tmpname(); os.remove(dir); look.PATH = dir
    eq(look.set("hidden", "weather,bogus"), false)
    eq(look.set("hidden", "weather"), true)
    eq(look.hidden().weather, true)
    eq(look.toggle_hidden("fleet"), "fleet,weather")
    eq(look.toggle_hidden("weather"), "")
    eq(look.clean({ hidden = "nope" }).hidden, "")
    os.remove(dir)
end)

test("theme.set_density: compact shrinks the rail, normal leaves it", function()
    local w = theme.sizes.width
    theme.set_density("normal"); eq(theme.sizes.width, w)
    theme.set_density("compact"); eq(theme.sizes.width, theme.COMPACT.width); eq(theme.sizes.icon, theme.COMPACT.icon)
end)

test("look rows: rail card with icon toggles; a toggle reloads", function()
    local st = { theme = { slug = "a", mode = "dark" }, wall = {}, look = look.clean({ clock = "both" }),
        icons = { { name = "weather", on = false }, { name = "power", on = true } } }
    local seen = {}
    for _, r in ipairs(sections.rows("bar", st, {})) do seen[r.label or r.text or ""] = r end
    eq(seen["Show on"].options[2].on, true)
    eq(seen["Icons"].items[1].label, "Weather"); eq(seen["Icons"].items[1].on, false)
    local a = sections.press({ act = "icon", name = "weather" }, st, {})
    eq(a.look.key, "hidden"); eq(a.reload, true)
end)

test("look: an account that turns centres off gets the rest, first as default", function()
    local saved = { look.CHOICES.centre, look.DEFAULTS.centre }
    look.allow(function(c) return c ~= "stoic" and c ~= "news" end)
    eq(table.concat(look.CHOICES.centre, ","), "silly,tips"); eq(look.DEFAULTS.centre, "silly")
    eq(look.clean({ centre = "news" }).centre, "silly")
    local names = {}
    for _, c in ipairs(require("panel.sections").allowed_centres()) do names[#names + 1] = c[1] end
    eq(table.concat(names, ","), "silly,tips")
    look.CHOICES.centre, look.DEFAULTS.centre = saved[1], saved[2]
end)

test("centre: silly quotes are attributed and never empty", function()
    local list = require("centre").list("silly")
    eq(#list > 10, true)
    for _, q in ipairs(list) do eq(q.kind, "silly"); eq(type(q.sub), "string") end
end)

os.exit(failures == 0 and 0 or 1)
