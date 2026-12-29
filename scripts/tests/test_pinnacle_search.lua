-- Unit tests for Horizon's type-to-find (search.lua) and the view it drives.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_search.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local horizon = require("horizon")

local function check(name, ok, why)
    if not ok then print("FAIL " .. name .. ": " .. (why or "")); os.exit(1) end
    print("ok   " .. name)
end

-- the account's apps list (account.lua)
local account = require("account")
local saved = account.data
account.data = {}
check("no apps list: every id allowed", account.allows("ghostty"))
account.data = { apps = { "firefox", "tuxpaint" } }
check("an apps list allows its ids", account.allows("firefox") and account.allows("tuxpaint"))
check("an apps list refuses the rest", not account.allows("ghostty") and not account.allows("rofi"))
account.data = saved

-- type-to-find (search.lua)
local search = require("search")
local list = {
    { id = "firefox", label = "Firefox", fav = true },
    { id = "org.gnome.Fireplace", label = "Fireplace" },
    { id = "foo", label = "Soft Fire Tool" },
    { id = "krita", label = "Krita", generic = "Painting" },
    { id = "nemo", label = "Files" },
}
local names = function(t) local o = {} for i, a in ipairs(t) do o[i] = a.label end return table.concat(o, ",") end
check("nothing typed finds nothing", #search.rank("", list) == 0)
check("prefix beats word beats substring", names(search.rank("fire", list)) == "Firefox,Fireplace,Soft Fire Tool",
    names(search.rank("fire", list)))
check("generic name is found", names(search.rank("paint", list)) == "Krita")
check("punctuation in a query is not a pattern", #search.rank("FI.R", list) == 0)
check("no match is empty", #search.rank("zzz", list) == 0)
local e = search.entry("[Desktop Entry]\nType=Application\nName=Zed\nGenericName=Editor\nExec=zed %U\n[Desktop Action x]\nName=New\n")
check("entry parses name and command", e and e.name == "Zed" and e.generic == "Editor" and e.command == "zed")
check("NoDisplay entries are skipped", search.entry("[Desktop Entry]\nType=Application\nName=X\nExec=x\nNoDisplay=true\n") == nil)
check("links are skipped", search.entry("[Desktop Entry]\nType=Link\nName=X\nExec=x\n") == nil)
local t = { half = {}, sections = {}, matches = { { icon = "F", label = "Firefox", command = "firefox" } }, w = 800, h = 600 }
local tiles, with_parked, hub, image = horizon.items(t)
check("matches replace the tiles, best first", #tiles == 1 and tiles[1].selected and image == "full_image" and not with_parked and hub.msg.back)

-- launch counts (launches.lua) and what they do to the ranking
local launches = require("launches")
local round = launches.decode(launches.encode({ firefox = 12, ["org.kde.krita"] = 3, zero = 0 }))
check("counts survive a round trip", round.firefox == 12 and round["org.kde.krita"] == 3 and round.zero == nil)
check("odd ids are quoted and still round trip", launches.encode({ ["7zip"] = 2, yes = 1 }):find('"7zip": 2', 1, true)
    and launches.decode(launches.encode({ ["7zip"] = 2, yes = 1 }))["7zip"] == 2
    and launches.decode(launches.encode({ yes = 1 })).yes == 1)
check("junk and comments are no counts", next(launches.decode("not yaml {\n# firefox: 3\n")) == nil
    and next(launches.decode(nil)) == nil)
check("no launches is just the comment", launches.encode({}) == "# Horizon launches per app, by desktop id\n")
check("habit grows slowly and stops", search.habit(0) == 0 and search.habit(1) == 3
    and search.habit(10) == 10 and search.habit(1000000) == 25)
local tie = { { id = "a", label = "Alpha Tool" }, { id = "b", label = "Alpha Tools" } }
check("a tie goes to the shorter name", search.rank("alpha", tie)[1].label == "Alpha Tool")
check("launches break the tie the other way", search.rank("alpha", tie, { b = 5 })[1].label == "Alpha Tools")
check("often-used lifts a weaker match past a stronger one",
    names(search.rank("fire", list, { foo = 1000 })) == "Firefox,Soft Fire Tool,Fireplace",
    names(search.rank("fire", list, { foo = 1000 })))
check("a modest habit does not outrank a better match",
    names(search.rank("fire", list, { foo = 10 })) == "Firefox,Fireplace,Soft Fire Tool")

-- yaml.lua and categories.lua
local yaml = require("yaml")
local y = yaml.parse("# c\nA:\n  icon: \"x # y\"\n  Kind:\n    role: [a, b.c, \"d\"]   # trailing\nB:\n  icon: z\n")
check("yaml keeps file order", y._keys[1] == "A" and y._keys[2] == "B")
check("yaml scalars and quoted #", y.A.icon == "x # y" and y.B.icon == "z")
check("yaml nests and lists", y.A.Kind.role[2] == "b.c" and y.A.Kind.role[3] == "d" and #y.A.Kind.role == 3)
check("yaml rejects what it can't read", not pcall(yaml.parse, "just words"))

local categories = require("categories")
local cats = categories.load()
check("apps.yaml has the six dial sections", #cats.sections == 6 and cats.sections[1].name == "Web"
    and cats.sections[3].name == "Media" and cats.sections[3].icon ~= nil)
check("an app knows its place", cats.where.mpv.section == "Media" and cats.where.mpv.kind == "Video"
    and cats.where.mpv.role == "players")
check("a typed name finds the app, installed or not", categories.known(cats, "mpv") == "mpv"
    and categories.known(cats, "krita") == "org.kde.krita" and categories.known(cats, "cell") ==
    "io.github.celluloid_player.Celluloid" and categories.known(cats, "zzz") == nil)
local have = { vlc = true, ["io.github.celluloid_player.Celluloid"] = true, losslesscut = true, spotify = true, steam = true }
local t = categories.tiers(cats, "mpv", have, { vlc = 2, ["io.github.celluloid_player.Celluloid"] = 9 })
check("same-role apps come first, by habit", t.role[1] == "io.github.celluloid_player.Celluloid" and t.role[2] == "vlc"
    and #t.role == 2, table.concat(t.role, ","))
check("then the same section, never the same app twice", #t.kind == 0 and t.section[1] == "spotify" and #t.section == 1,
    table.concat(t.section, ","))
check("an unknown app has no tiers", #categories.tiers(cats, "nope", have).role == 0)
local dup, seen = false, {}
for _, s in ipairs(cats.sections) do for _, k in ipairs(s.kinds) do for _, r in ipairs(k.roles) do
    for _, id in ipairs(r.ids) do
        if cats.where[id].section ~= s.name or cats.where[id].kind ~= k.name then dup = true end
    end
end end end
check("no app is listed in two kinds", not dup)

-- a favourite listed twice is one tile with its first name
local fav = { { id = "p", label = "Pegasus", command = "p", icon = "P" }, { id = "p", label = "Games", command = "p", icon = "G" } }
local scanned = search.scan(fav)
check("a repeat adds a search word, not a tile", scanned[1].label == "Pegasus" and scanned[1].generic == "Games"
    and #search.rank("games", { scanned[1] }) == 1)

-- the halo's places (horizon.halo_places)
for _, screen in ipairs({ { "surface landscape", 1096, 730 }, { "surface portrait", 708, 1140 }, { "desktop", 2490, 1440 } }) do
    local g = horizon.geometry(screen[2], screen[3], true, 4, 0)
    local p = horizon.halo_places(g, screen[2], screen[3], { role = 4, kind = 3, chip = 1 })
    local all = {}
    for _, name in ipairs({ "role", "kind" }) do for _, t in ipairs(p[name]) do all[#all + 1] = t end end
    all[#all + 1] = p.chip
    local ok, why = true, nil
    local cx, cy, side = g.disc.x + g.disc.w / 2, g.disc.y + g.disc.h / 2, g.disc.h / 2
    for i, a in ipairs(all) do
        if a.x < 0 or a.y < 0 or a.x + a.size > screen[2] or a.y + a.size > screen[3] then ok, why = false, "off screen " .. i end
        local dx, dy = a.x + a.size / 2 - cx, a.y + a.size / 2 - cy
        if math.sqrt(dx * dx + dy * dy) < side + a.size / 2 then ok, why = false, "touches the disc " .. i end
        for j = i + 1, #all do
            local b = all[j]
            local ex, ey = a.x + a.size / 2 - b.x - b.size / 2, a.y + a.size / 2 - b.y - b.size / 2
            if math.sqrt(ex * ex + ey * ey) < (a.size + b.size) / 2 then ok, why = false, i .. " overlaps " .. j end
        end
    end
    check(screen[1] .. ": halo fits, clear of the disc and itself", ok and #all == 8, why or (#all .. " tiles"))
end
local fits = true
for _, sh in ipairs({ { 500, 400 }, { 842, 1368 }, { 1298, 912 }, { 1850, 1080 }, { 300, 900 } }) do
    local gx = horizon.geometry(sh[1], sh[2], true, 4, 0)
    local px = horizon.halo_places(gx, sh[1], sh[2], { role = 3, kind = 3, chip = 1 })
    if px.dir == nil then fits = false end
end
check("sized from the screen, the halo has room on every shape", fits)

-- the dial comes from apps.yaml
local t1 = categories.tile("\u{F059F} Floorp")
check("a tile is a glyph and a label", t1.icon == "\u{F059F}" and t1.label == "Floorp")
check("a bare name has no glyph", categories.tile("Floorp").icon == nil and categories.tile("Floorp").label == "Floorp")
local built = categories.build("_half:\n  mpv: \"\u{F040C} Video\"\nMedia:\n  icon: \"\u{F040C}\"\n  Video:\n    players: [mpv]\n_apps:\n  mpv: \"\u{F040C} mpv\"\n")
check("_half and _apps are not sections", #built.sections == 1 and built.half[1].id == "mpv" and built.half[1].label == "Video"
    and built.pins.mpv.label == "mpv")
local dial = require("apps")
check("the dial has four sun tiles and the six sections", #dial.half == 4 and #dial.sections == 6)
check("every dial tile has a glyph and a label", (function()
    for _, a in ipairs(dial.half) do if a.icon == "?" or a.label == "" then return false end end
    for _, s in ipairs(dial.sections) do
        for _, a in ipairs(s.apps) do if a.icon == "?" or a.label == "" then return false end end
    end
    return true
end)())
check("a section keeps the yaml's order", dial.sections[3].name == "Media" and dial.sections[3].apps[1].id == "mpv"
    and dial.sections[3].apps[4].id == "rocks.koreader.KOReader")

-- browsers, and words in the middle of others
check("chrome finds google-chrome, installed or not", categories.known(cats, "chrome") == "google-chrome")
check("edge finds microsoft-edge", categories.known(cats, "edge") == "microsoft-edge")
check("chrom still finds chrome first, the first browser it is a prefix of", categories.known(cats, "chrom") == "google-chrome")
check("tor is Tor Browser, not a word's tail", categories.known(cats, "tor") == "tor-browser")
local sel = { id = "rofi-theme-selector", label = "Rofi Theme Selector" }
check("three letters don't match mid-word", search.score("tor", sel) == 0)
check("four letters do", search.score("lect", sel) > 0)
check("a word start still matches at three", search.score("the", sel) > 0)
local pinned = search.scan({ { id = "firefox", label = "Firefox", icon = "F", command = "firefox" } })
local fx
for _, a in ipairs(pinned) do if a.id == "firefox" then fx = a end end
check("a pinned app keeps its desktop file's words", fx == nil or fx.generic:lower():find("browser") ~= nil,
    fx and fx.generic or "no firefox desktop file here")
local kw = search.entry("[Desktop Entry]\nType=Application\nName=Firefox\nGenericName=Web Browser\nKeywords=browser;web;internet;\nExec=firefox\n")
check("keywords and generic name are both words", kw.generic == "Web Browser browser web internet", kw.generic)

-- suggestions: nothing matched, so the neighbours come into the circle, unringed
local sug = { half = {}, sections = {}, suggest = true, w = 800, h = 600,
    matches = { { icon = "F", label = "Floorp", command = "floorp" }, { icon = "F", label = "Firefox", command = "firefox" } } }
local stiles = horizon.items(sug)
check("suggestions fill the circle, none ringed", #stiles == 2 and not stiles[1].selected and not stiles[2].selected)
sug.suggest = false
check("real matches ring the first", horizon.items(sug)[1].selected == true)

-- variants: one tile, a menu behind it
local vb = categories.build("_variants:\n  projectm: [projectm-chill, projectm-drop]\nMedia:\n  icon: x\n")
check("variants parse both ways", #vb.variants.projectm == 2 and vb.variant_of["projectm-drop"] == "projectm" and #vb.sections == 1)
check("apps.yaml has projectm's phases", categories.load().variants.projectm ~= nil and #categories.load().variants.projectm == 4)
local vlist = search.rank("projectm", { { id = "projectm", label = "projectM" }, { id = "projectm-drop", label = "projectM — Drop", hidden = true } })
check("a hidden variant is not a result", #vlist == 1 and vlist[1].id == "projectm")
local gtiles, _, ghub, gimage = horizon.items({ half = {}, sections = {}, w = 800, h = 600,
    group = { apps = { { label = "projectM", icon = "P" }, { label = "Drop", icon = "P" } } } })
check("a menu shows its tiles with Back", #gtiles == 2 and ghub.msg.back and gimage == "full_image")

-- the flag on a tile that opens a menu
local mt = { half = { { id = "projectm", label = "projectM", icon = "P" }, { id = "mpv", label = "mpv", icon = "M" } },
    sections = {}, w = 800, h = 600, variants = { projectm = { "projectm-drop" }, ghost = { "ghost-x" } },
    byid = { ["projectm-drop"] = { id = "projectm-drop" } } }
local mtiles = horizon.items(mt)
check("a tile with installed variants carries the menu flag", mtiles[1].menu == true and not mtiles[2].menu)
check("variants that aren't installed don't flag it", horizon.has_menu(mt, { id = "ghost" }) == false)
mt.group = { apps = { { id = "projectm", label = "projectM", icon = "P" } } }
check("inside a menu nothing is flagged", horizon.items(mt)[1].menu == false)
check("libreoffice's start center has its six", #categories.load().variants.startcenter == 6)

-- arcs close up when a nearer one is empty
local ga = horizon.geometry(1096, 730, true, 4, 0)
local HS, HG = horizon.halo_metrics(ga.radius)
local pa = horizon.halo_places(ga, 1096, 730, { role = 0, kind = 2, chip = 1 })
check("no role-mates: kind-mates take the nearest arc", #pa.role == 0 and pa.kind[1].arc == 1
    and pa.kind[1].size == HS[1] and pa.chip.arc == 2 and pa.chip.size == HS[2])
local pb = horizon.halo_places(ga, 1096, 730, { role = 0, kind = 0, chip = 1 })
check("a lone chip sits on the nearest arc, full size", pb.chip.arc == 1 and pb.chip.size == HS[1])
local pc = horizon.halo_places(ga, 1096, 730, { role = 2, kind = 0, chip = 1 })
check("an empty middle arc closes up too", pc.role[1].arc == 1 and pc.chip.arc == 2)
local sx = ga.disc.x + ga.disc.w / 2
local near = math.sqrt((pa.kind[1].x + pa.kind[1].size / 2 - sx) ^ 2 + (pa.kind[1].y + pa.kind[1].size / 2 - (ga.disc.y + ga.disc.h / 2)) ^ 2)
check("and it is right outside the disc", math.abs(near - (ga.disc.h / 2 + HG + HS[1] / 2)) < 2, tostring(near))

-- sizes: the disc and tiles stay a polished fraction of a surface-sized screen
local gs = horizon.geometry(1298, 912, true, 14, 0)
check("the disc is about 60% of a surface screen's height", gs.radius * 2 / 912 > 0.55 and gs.radius * 2 / 912 < 0.65)
check("tiles are about 6% of its height", gs.apps[1].size / 912 > 0.055 and gs.apps[1].size / 912 < 0.07)
local few = horizon.geometry(1298, 912, true, 2, 0, true)
local even = horizon.geometry(1298, 912, true, 2, 0)
check("two search results sit together, not opposite", math.abs(few.apps[1].y - few.apps[2].y) < 40 and math.abs(even.apps[1].y - even.apps[2].y) > 300)
check("a dial section still spreads round the ring", math.abs(gs.apps[1].y - gs.apps[8].y) > 300)

-- everything scales from the screen
local gd = horizon.geometry(1850, 1080, true, 14, 0)
check("a desktop monitor gets a bigger disc than a surface", gd.radius > gs.radius and gd.tile > gs.tile)
check("same proportions on both: disc about 60% of the height", math.abs(gd.radius * 2 / 1080 - gs.radius * 2 / 912) < 0.03)
check("tiles keep their share of the disc", math.abs(gd.tile / gd.radius - gs.tile / gs.radius) < 0.02)
local hd = horizon.halo_metrics(gd.radius)
local hsm = horizon.halo_metrics(gs.radius)
check("the halo scales too", hd[1] > hsm[1])
local pd = horizon.halo_places(gd, 1850, 1080, { role = 4, kind = 3, chip = 1 })
check("a desktop halo fits", pd.dir ~= nil and #pd.role == 4 and #pd.kind == 3 and pd.chip ~= nil)

-- tablet mode: a bigger scale, a bigger disc, the same size in logical pixels
check("tablet zoom is 1 when it isn't on", require("tablet").zoom({ name = "eDP-1" }) == 1)
check("the disc grows with the zoom so it keeps its logical size", horizon.radius(1140, 760, 1.2) == horizon.radius(1368, 912, 1),
    horizon.radius(1140, 760, 1.2) .. " vs " .. horizon.radius(1368, 912, 1))
local gt = horizon.geometry(1140, 760, true, 14, 0, nil, 1.2)
local gl = horizon.geometry(1368, 912, true, 14, 0)
check("tiles are the same logical size in tablet mode", gt.tile == gl.tile)
check("a tall tablet screen still fits the disc", horizon.geometry(690, 1140, true, 14, 0, nil, 1.2).radius * 2 + 32 <= 690)

