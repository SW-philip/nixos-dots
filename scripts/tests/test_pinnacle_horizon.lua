-- Unit tests for Horizon (horizon.lua) and its app lists (apps.lua).
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_horizon.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local horizon = require("horizon")

local function check(name, ok, why)
    if not ok then print("FAIL " .. name .. ": " .. (why or "")); os.exit(1) end
    print("ok   " .. name)
end

local function clear(tiles, w, h)
    for i, a in ipairs(tiles) do
        if a.x < 0 or a.y < 0 or a.x + a.size > w or a.y + a.size > h then return false, "off screen: " .. i end
        for j = i + 1, #tiles do
            local b = tiles[j]
            local dx = (a.x + a.size / 2) - (b.x + b.size / 2)
            local dy = (a.y + a.size / 2) - (b.y + b.size / 2)
            if math.sqrt(dx * dx + dy * dy) < (a.size + b.size) / 2 then return false, i .. " overlaps " .. j end
        end
    end
    return true
end

local function all(g)
    local t = {}
    for _, list in ipairs({ g.apps, g.parked, { g.hub } }) do
        for _, v in ipairs(list) do t[#t + 1] = v end
    end
    return t
end

-- portrait and landscape tablet (minus the rail), and at a desk
for _, s in ipairs({ { 708, 1140 }, { 1088, 760 }, { 1316, 912 } }) do
    local w, h = s[1], s[2]
    local half = horizon.geometry(w, h, false, 12, 6)
    local full = horizon.geometry(w, h, true, 6, 6)
    local at = " " .. w .. "x" .. h
    check("half shows four apps and four parked" .. at, #half.apps == 4 and #half.parked == 4)
    check("full shows every section, the parked stay on the half" .. at, #full.apps == 6 and #full.parked == 0)
    check("half tiles are clear" .. at, clear(all(half), w, h))
    check("full tiles are clear" .. at, clear(all(full), w, h))
    local most = 0
    for _, sec in ipairs(require("apps").sections) do most = math.max(most, #sec.apps) end
    check("the biggest section's ring is clear" .. at, clear(all(horizon.geometry(w, h, true, most, 0)), w, h))
    local function outside(g, box)
        for _, t in ipairs(all(g)) do
            local cx, cy = t.x + t.size / 2, t.y + t.size / 2
            local nx = math.max(box.x, math.min(cx, box.x + box.w))
            local ny = math.max(box.y, math.min(cy, box.y + box.h))
            if (cx - nx) ^ 2 + (cy - ny) ^ 2 < (t.size / 2) ^ 2 then return false end
        end
        return true
    end
    local function on_track(g, cx)
        for _, t in ipairs(all(g)) do
            local dx, dy = t.x + t.size / 2 - cx, t.y + t.size / 2 - h // 2
            if math.sqrt(dx * dx + dy * dy) - t.size / 2 < g.inner - 1 then return false end
        end
        return true
    end
    check("half: every bubble rides the track" .. at, on_track(half, w))
    check("half: the quote box keeps clear of them" .. at, outside(half, half.centre))
    check("half: the quote box sits inside the track" .. at,
        half.centre.x >= w - half.inner and half.centre.x + half.centre.w <= w
        and (w - half.centre.x) ^ 2 + (half.centre.h / 2) ^ 2 <= half.inner ^ 2)
    local sections = horizon.geometry(w, h, true, 6, 0)
    sections.hub = { x = -1000, y = -1000, size = 0 }
    check("full: the sections ride the track" .. at, on_track(sections, w - sections.radius - 16))
    check("full: the quote box keeps clear of them" .. at, outside(sections, sections.centre))
    -- the rim buttons are segments of the track: apart, and pressed only inside their own
    local function segments_apart(g)
        local segs = {}
        for _, t in ipairs(all(g)) do if t.seg then segs[#segs + 1] = t.seg end end
        table.sort(segs, function(a, b) return a.a0 < b.a0 end)
        for i = 2, #segs do if segs[i].a0 < segs[i - 1].a1 - 1e-9 then return false end end
        return #segs > 0 and segs[#segs].a1 - segs[1].a0 <= 360 + 1e-9
    end
    -- a press all over a segment's tile finds it, and nothing off the tile does
    local function presses_right(g)
        for _, t in ipairs(all(g)) do
            if t.seg then
                for r = g.band.ri - 6, g.band.ro + 6, 3 do
                    for a = t.seg.a0 - 4, t.seg.a1 + 4, 0.7 do
                        local x, y = r * math.cos(math.rad(a)), -r * math.sin(math.rad(a))
                        local hit = horizon.inside(horizon.segment_outline(g.band, t.seg, g.radius), x, y)
                        local pad = math.deg(8 / r)
                        local deep = r > g.band.ri + 8 and r < g.band.ro - 8 and a > t.seg.a0 + pad and a < t.seg.a1 - pad
                        local off = r < g.band.ri or r > g.band.ro or a < t.seg.a0 or a > t.seg.a1
                        if (deep and not hit) or (off and hit) then
                            return false, string.format("r %.1f a %.1f in %s..%s", r, a, t.seg.a0, t.seg.a1)
                        end
                    end
                end
            end
        end
        return true
    end
    check("half: a segment presses all over, and only there" .. at, presses_right(half))
    check("full: a segment presses all over, and only there" .. at, presses_right(sections))
    check("half: its rim segments are apart" .. at, segments_apart(half))
    check("full: its rim segments are apart" .. at, segments_apart(sections))
    check("a segment has an outline" .. at, select(2, horizon.segment_shape(half.band, half.apps[1].seg, half.radius, 2)) ~= nil)
    -- the plate's foot, pressed only inside it
    for _, g in ipairs({ half, sections }) do
        local plan = horizon.centre_plan(g, { kind = "news", label = "NPR", text = "A headline about a thing", link = "x" },
            horizon.FACES.news)
        local c = plan and plan.foot.cap
        local where = (g.full and " full" or " half") .. at
        check("the foot has an outline" .. where, c and horizon.cap_shape(c, g.radius, 1) ~= nil)
        local right = c ~= nil
        for y = c and c.chord - 6 or 0, c and c.rp + 6 or -1, 2 do
            for x = -c.rp - 6, c.rp + 6, 2 do
                local d, hit = math.sqrt(x * x + y * y), horizon.inside(horizon.cap_outline(c, g.radius), x, y)
                local off = d > c.rp or y < c.chord or (c.half and x > 0)
                local deep = d < c.rp - 10 and y > c.chord + 1 and not (c.half and x > -1)
                if (off and hit) or (deep and not hit) then right = false end
            end
        end
        check("the foot presses all over, and only there" .. where, right)
        -- parted into the two arrows, apart, with the words above them
        local function side(name) return { rp = c.rp, chord = c.chord, half = c.half, side = name } end
        local edge, start, area = -math.huge, math.huge, { prev = 0, next = 0 }
        for _, name in ipairs({ "prev", "next" }) do
            check(name .. " has an outline" .. where, horizon.cap_shape(side(name), g.radius, 1) ~= nil)
            for y = math.ceil(c.chord), c.rp, 2 do
                for x = -c.rp, c.rp, 2 do
                    if horizon.inside(horizon.cap_outline(side(name), g.radius), x, y) then
                        area[name] = area[name] + 1
                        if name == "prev" then edge = math.max(edge, x) else start = math.min(start, x) end
                    end
                end
            end
        end
        check("the arrows are apart" .. where, edge < start, edge .. " " .. start)
        check("the arrows are near enough the same size" .. where,
            math.min(area.prev, area.next) > 0.6 * math.max(area.prev, area.next), area.prev .. " " .. area.next)
        local function story(x, y) return horizon.inside(horizon.story_outline(c), x, y) end
        check("the story's presses end above the arrows" .. where, story(-5, c.chord - 5)
            and not story(-5, c.chord + 1) and not story(-c.rp, c.chord - 5))
        check("the words end above the foot" .. where, plan and plan.lines[#plan.lines].y - g.cy + plan.lh <= c.chord)
    end
    -- a section's plate: its name up top, Back its foot, room between for a line
    do
        local plan = horizon.back_plan(sections)
        local c = plan.cap
        check("back: the foot has an outline" .. at, horizon.cap_shape(c, sections.radius, 1) ~= nil)
        check("back: name, then the middle, then the foot" .. at,
            plan.title.y + plan.title.h <= plan.middle.y and plan.middle.y + plan.middle.h <= sections.cy + c.chord
            and plan.middle.h > 0 and plan.title.w > 0)
    end
    -- the search halo: segments of rings outside the disc, as big on the full disc as
    -- on the half sun, apart from each other and on screen
    do
        local g = horizon.geometry(w, h, true, 3, 0, true)
        local place = horizon.halo_places(g, w, h, { role = 3, kind = 2, chip = 1 })
        if place.dir then
            local sizes = horizon.halo_metrics(half.radius)
            local rings, ok, why = {}, true, ""
            for _, name in ipairs({ "role", "kind" }) do
                for _, t in ipairs(place[name]) do rings[#rings + 1] = t end
            end
            if place.chip then rings[#rings + 1] = place.chip end
            for i, t in ipairs(rings) do
                if t.size ~= sizes[t.arc] then ok, why = false, "size " .. t.size .. " ~= " .. sizes[t.arc] end
                if t.band.ri < g.disc.h / 2 then ok, why = false, "inside the disc" end
                if t.seg.a1 <= t.seg.a0 then ok, why = false, "empty segment" end
                for j = i + 1, #rings do
                    local u = rings[j]
                    if u.arc == t.arc and u.seg.a0 < t.seg.a1 - 1e-9 and t.seg.a0 < u.seg.a1 - 1e-9 then
                        ok, why = false, i .. " overlaps " .. j
                    end
                    if u.arc ~= t.arc and u.band.ri < t.band.ro and t.band.ri < u.band.ro then
                        ok, why = false, "rings " .. t.arc .. " and " .. u.arc .. " cross"
                    end
                end
            end
            check("halo: segments the half's size, apart, outside the disc" .. at, ok, why)
            check("halo: every ring shows" .. at, #place.role > 0 and #place.kind > 0 and place.chip ~= nil)
        end
    end
    check("half hugs the edge" .. at, half.disc.x + half.disc.w == w)
    check("full is a whole disc on screen" .. at, full.disc.w == full.disc.h and full.disc.x >= 0)
end

check("a parked app borrows its app's glyph",
    horizon.glyph({ { icon = "F", id = "firefox" } }, "firefox") == "F")
check("by the last part of a reverse-DNS id",
    horizon.glyph({ { icon = "G", id = "com.mitchellh.ghostty" } }, "com.mitchellh.ghostty") == "G"
    and horizon.glyph({ { icon = "K", id = "org.kde.krita" } }, "krita") == "K")
check("and otherwise its initial", horizon.glyph({}, "org.kde.krita") == "K")
check("a parked app's logo is its app's",
    select(2, horizon.glyph({ { icon = "K", id = "org.kde.krita" } }, "krita")) == "org.kde.krita"
    and select(2, horizon.glyph({}, "firefox")) == "firefox")

local apps = require("apps")
local parse = apps.parse
check("exec loses its field codes",
    parse("[Desktop Entry]\nName=Floorp\nExec=floorp --name floorp %U\n") == "floorp --name floorp")
check("a terminal app opens in ghostty", parse("[Desktop Entry]\nExec=btop\nTerminal=true\n") == "ghostty -e btop")
check("an action's exec is not the app's",
    parse("[Desktop Entry]\nName=T\n[Desktop Action new]\nExec=thunderbird -compose\n") == nil
    and parse("[Desktop Action p]\nExec=x -P\n[Desktop Entry]\nExec=thunderbird %u\n") == "thunderbird")
check("%% is a percent", parse("[Desktop Entry]\nExec=sh -c 'date +%%H'\n") == "sh -c 'date +%H'")

local have = { floorp = "floorp", ["org.pegasus_frontend.Pegasus"] = "pegasus-fe", mpv = "mpv" }
local half, sections = apps.resolve(function(id) return have[id] end, {})
check("the half keeps what is installed", #half == 2 and half[1].command == "floorp" and half[2].label == "Games")
local names = {}
for _, sec in ipairs(sections) do names[#names + 1] = sec.name end
check("empty sections drop out", table.concat(names, " ") == "Web Games Media")
local seen = {}
for _, sec in ipairs(apps.sections) do
    for _, a in ipairs(sec.apps) do
        check("filed once: " .. a.id, not seen[a.id] or a.id == "floorp" or a.id == "thunderbird"
            or a.id == "com.mitchellh.ghostty")
        seen[a.id] = true
    end
end
for _, a in ipairs(apps.half) do check("on the half and in a section: " .. a.id, seen[a.id]) end

local token = { full = false, half = half, sections = sections }
local tiles, parked, hub, image, quote = horizon.items(token)
check("half: its apps, the parked, More, the quote", #tiles == 2 and parked and hub.msg.more
    and image == "half_image" and quote)
token.full = true
tiles, parked, hub, image, quote = horizon.items(token)
check("full: the sections and the quote", #tiles == 3 and tiles[2].label == "Games" and tiles[2].msg.section == 2
    and not parked and hub == nil and image == "full_image" and quote)
token.section = 2
tiles, parked, hub, image, quote = horizon.items(token)
check("a section: its apps and Back, no quote", #tiles == 1 and tiles[1].label == "Pegasus" and tiles[1].msg.app == 1
    and not parked and hub.msg.back and image == "full_image" and not quote)

local centre = require("centre")
local q = centre.quotes()
check("quotes are quoted and signed", #q > 20 and q[1].text:sub(1, 3) == "“" and q[1].sub == "Marcus Aurelius")
local chips = centre.chips({ { name = "Apps", entries = { { desc = "Terminal", chips = { "Mod + Enter" } } } },
    { name = "Touch", entries = { { desc = "Terminal", chips = { "3 fingers ↑" } } } } })
check("a bind's first chip wins", chips.Terminal == "Mod + Enter")
local list = { { "A", "bound", bind = "Terminal" }, { "B", "gone", bind = "Nope" }, { "C", "plain" },
    { "D", "touchy", touch = true }, { "E", "fleety", fleet = true } }
local tips = centre.tips(chips, { touch = false, fleet = true }, list)
check("tips carry their live keys", tips[1].text == "bound" and tips[1].keys == "Mod + Enter" and tips[1].label == "A")
check("a tip whose bind is gone drops out", #tips == 3 and tips[2].text == "plain" and tips[3].text == "fleety")
check("touch tips need a touchscreen", #centre.tips(chips, { touch = true, fleet = false }, list) == 3)
for _, t in ipairs(centre.TIPS) do
    check("tip fits the well: " .. t[2]:sub(1, 30), utf8.len(t[2]) <= 90)
end
local rss = [==[<rss><channel><title>NPR</title>
<item><title>Storms &amp; floods hit the &#8216;coast&#8217;</title><link>https://n.pr/a</link>
<pubDate>Wed, 09 Dec 2026 14:00:00 -0500</pubDate></item>
<item><title><![CDATA[A <b>second</b> story]]></title><link>https://n.pr/b</link></item></channel></rss>]==]
local items = centre.parse_rss(rss)
check("headlines from the feed", #items == 2 and items[1].title == "Storms & floods hit the ‘coast’"
    and items[1].link == "https://n.pr/a" and items[2].title == "A second story")
check("their times are UTC", items[1].time == 1796842800 and items[2].time == nil,
    tostring(items[1].time))
check("named zones count", centre.rfc822("Wed, 09 Dec 2026 18:32:09 EST") == centre.rfc822("Wed, 09 Dec 2026 23:32:09 GMT"))
local now = 1796842800
local kept = centre.merge({ { time = now - 40 * 86400, slug = "npr", link = "old", title = "Old", about = "" },
    { time = now - 86400, slug = "npr", link = "https://n.pr/b", title = "Was", about = "" } },
    { { slug = "npr", items = items } }, now)
check("the archive adds new stories, updates known ones and drops old ones", #kept == 2
    and kept[1].link == "https://n.pr/a" and kept[2].title == "A second story" and kept[2].time == now - 86400)
check("the archive reads back", centre.parse_archive("5\tnpr\tl\tT\t\nbad\n")[1].title == "T")
check("a row hides its summary", centre.row({ title = "T", time = now, about = "words" }, "NPR", "/i.png", now)
    == "just now  ·  T\0icon\x1f/i.png\x1fmeta\x1fNPR words\n")
local mix = centre.interleave({
    { name = "A", items = { { title = "a1", time = now - 60 }, { title = "a2", time = now - 120 }, { title = "a3", time = now - 180 } } },
    { name = "B", logo = "/b.png", items = { { title = "old", time = now - 3 * 86400 }, { title = "b1", time = now - 30 } } },
    { name = "C", items = {} } }, now)
check("outlets take turns, freshest first", #mix == 4 and mix[1].label == "B" and mix[2].label == "A"
    and mix[3].text == "a2" and mix[4].text == "a3", (mix[1] or {}).text)
check("stale stories drop out", mix[1].text == "b1")
check("a headline carries its outlet's icon", mix[1].logo == "/b.png" and mix[2].logo == nil)
check("ages read plainly", centre.ago(1000, 1030) == "just now" and centre.ago(0, 2400) == "40 min ago"
    and centre.ago(0, 3 * 3600) == "3 h ago" and centre.ago(0, 3 * 86400) == "3 days ago")

-- The centre set to the curve
local lines = horizon.round_lines(("word "):rep(30), 16, 0.5, 250, 21, true, 0, 30)
local widest, mid
for i, l in ipairs(lines) do if not widest or l.width > widest then widest, mid = l.width, i end end
check("lines follow the curve: widest in the middle", mid > 1 and mid < #lines
    and lines[1].width < widest and lines[#lines].width < widest)
local ok_fit = true
for _, l in ipairs(lines) do if utf8.len(l.text) * 8 > l.width then ok_fit = false end end
check("every line fits its chord", ok_fit)
check("the block is centred", math.abs(lines[1].dy + (lines[#lines].dy + 21)) <= 21)
check("too much to fit is nil", horizon.round_lines(("word "):rep(400), 16, 0.5, 100, 21, true, 0, 10) == nil)
for _, wh in ipairs({ { 708, 1140 }, { 1920, 1080 }, { 1368, 912 } }) do
    for _, full in ipairs({ false, true }) do
        local g = horizon.geometry(wh[1], wh[2], full, full and 6 or 4, full and 0 or 2)
        local every = require("centre").quotes()
        for _, t in ipairs(require("centre").TIPS) do every[#every + 1] = { kind = "tips", text = t[2], keys = "Mod + X" } end
        every[#every + 1] = { kind = "news", label = "Ars Technica", sub = "3 h ago", text = "Incoming Sen. Adam Hamilton: Americans want ‘humble servants’ in Congress, and other things said at length today" }
        for _, item in ipairs(every) do
            local plan = horizon.centre_plan(g, item, horizon.FACES[item.kind])
            if not plan then check("every item fits " .. wh[1] .. (full and " full" or " half"), false, item.text) end
            for _, l in ipairs(plan.lines) do
                local function inside(x, y)
                    return (x - g.cx) ^ 2 + (y - g.cy) ^ 2 <= (g.inner * horizon.PLATE) ^ 2 + 1
                end
                if not (inside(l.x, l.y) and inside(l.x, l.y + plan.lh)) then
                    check("lines stay on the plate", false, l.text)
                end
            end
        end
        local plan = horizon.centre_plan(g, every[#every], horizon.FACES.news)
        local short = horizon.centre_plan(g, { kind = "news", label = "BBC", text = "Short one", link = "x" },
            horizon.FACES.news)
        local where = wh[1] .. (full and " full" or " half")
        check("source and foot keep their spots at " .. where, short.foot.mid == plan.foot.mid
            and short.axis == plan.axis and short.label.y == plan.label.y)
        -- the full disc is centred; the half is set from the curve, the link on its axis
        local off = math.abs(plan.foot.x + plan.foot.w / 2 - plan.axis)
        if full then
            off = math.max(off, math.abs(plan.label.x + plan.label.w / 2 - plan.axis))
            for _, l in ipairs(plan.lines) do off = math.max(off, math.abs(l.x + l.w / 2 - plan.axis)) end
        else
            for _, l in ipairs(plan.lines) do
                local c = math.sqrt(math.max(0, (g.inner * horizon.PLATE) ^ 2 - math.max((l.y - g.cy) ^ 2,
                    (l.y + plan.lh - g.cy) ^ 2)))
                off = math.max(off, math.abs(l.x - (g.cx - c + math.floor(g.inner * horizon.PLATE * 0.1))) - 2)
            end
        end
        check((full and "everything centred" or "words start at the curve, link on its axis") .. " at " .. where,
            off <= 1, tostring(off))
        local rim = math.sqrt((plan.axis - g.cx) ^ 2 + (plan.foot.mid - g.cy) ^ 2) + plan.foot.button / 2
        check("the foot's row stays on the plate at " .. where, rim <= g.inner * horizon.PLATE, tostring(rim))
        local function inside(x, y) return (x - g.cx) ^ 2 + (y - g.cy) ^ 2 <= (g.inner * horizon.PLATE) ^ 2 + 1 end
        check("the source stays on the plate at " .. where, inside(plan.label.x, plan.label.y)
            and inside(plan.label.x + plan.label.w, plan.label.y))
        check("every item sits in the well at " .. wh[1] .. "x" .. wh[2] .. (full and " full" or " half"), true)
    end
end

local sun = require("sun")
local function near(t, want)
    local d = math.abs(sun.moon(t) - want)
    return math.min(d, 1 - d) < 0.03
end
check("the new moon the count starts from", near(947182440, 0))
check("the full moon of 24 December 2026", near(1798075680, 0.5))
check("a quarter on, it is first quarter", near(947182440 + 86400 * 7.38, 0.25))

local mask = horizon.mask
check("waxing is lit from the right", mask(0.1, 100).side == "right" and mask(0.4, 100).side == "right")
check("waning from the left", mask(0.6, 100).side == "left" and mask(0.9, 100).side == "left")
check("a crescent is cut back, a gibbous filled out",
    mask(0.1, 100).ellipse == "black" and mask(0.4, 100).ellipse == "white"
    and mask(0.9, 100).ellipse == "black" and mask(0.6, 100).ellipse == "white")
check("quarters are straight down the middle", mask(0.25, 100).rx == 0)
do
    local dark = { LIGHT = "#e8e7e7", NIGHT = "#19110b", FADE = "#592b22", SUN = "#65d7c9", MOON = "#f1d78c",
        STAR = "#f694c2", METEOR = "#f7c4bc" }
    local function sum(hex) return tonumber(hex:sub(2, 3), 16) + tonumber(hex:sub(4, 5), 16) + tonumber(hex:sub(6, 7), 16) end
    check("neighbouring buttons differ in colour", horizon.hue(dark, 1) ~= horizon.hue(dark, 2)
        and horizon.hue(dark, 1) == horizon.hue(dark, 5) and horizon.hue(dark, nil) == nil)
    for n = 1, 4 do
        local rest, lit = horizon.look(dark, horizon.hue(dark, n)), horizon.look(dark, horizon.hue(dark, n), "hover")
        check("button " .. n .. ": its rim is paler than its fill, and lightens lit",
            sum(rest.rim_top) > sum(rest.top) and sum(lit.rim_top) > sum(rest.rim_top) and sum(lit.top) > sum(rest.top))
    end
end
check("mixing goes the share of the way", horizon.mix("#000000", "#ffffff", 0.5) == "#808080"
    and horizon.mix("#102030", "#102030", 0.7) == "#102030")
check("the spin eases out and lands", horizon.ease(0) == 0 and horizon.ease(1) == 1 and horizon.ease(0.5) > 0.5)
check("the spin sets off gently", horizon.ease(0.03) < 0.03)
check("a lone button doesn't wait", horizon.wait(1, 1) == 0)
check("buttons set off one by one", horizon.wait(1, 5) == 0 and horizon.wait(2, 5) > 0 and horizon.wait(3, 5) > horizon.wait(2, 5))
check("a full ring doesn't take longer to leave", horizon.wait(40, 40) <= horizon.SPIN.spread + 1e-9)
-- each one closes up behind the one before, never into it
do
    local S = horizon.SPIN
    local function left(t, i, n) return S.sweep * (1 - horizon.ease(math.max(0, math.min(1, (t - horizon.wait(i, n)) / S.seconds)))) end
    local ok = true
    for t = 0, 1.2, 0.01 do for i = 2, 9 do ok = ok and left(t, i, 9) >= left(t, i - 1, 9) end end
    check("a button never runs into the one before", ok)
end

-- tablet scale is 2.4: a fractional stroke once crashed every button's render
do
    local ok, err = pcall(function()
        horizon.segment(nil, { ri = 100, ro = 180 }, { a0 = 20, a1 = 60 }, 200, true, 2.4)
        horizon.cap(nil, { rp = 180, chord = 60, half = false }, 200, 2.4)
    end)
    check("buttons render at a fractional scale", ok, tostring(err))
end

-- The login warm-up draws what a first tap will ask for: the tablet's screen at
-- both its scales, and a plain sun to stand in until today's spots are drawn.
do
    local tmp = os.tmpname(); os.remove(tmp)
    local dir = tmp .. "/pinnacle-horizon"
    os.execute("mkdir -p '" .. dir .. "' && touch '" .. dir .. "/sunspots-" .. os.date("%Y%m%d") .. ".jpg'")
    local real, drawn = os.getenv, {}
    os.getenv = function(k) if k == "XDG_CACHE_HOME" then return tmp end return real(k) end
    package.loaded["pinnacle.process"] = { spawn = function(a)
        assert(#a[#a] < 128 * 1024, "shell argument too long: " .. #a[#a])
        for f in a[#a]:gmatch("png:'([^']-)'%.%$%$") do drawn[#drawn + 1] = f:match("[^/]+$") end
    end }
    package.loaded["pinnacle.output"] = { get_all_enabled = function()
        return { { name = "eDP-1", logical_size = function() return { width = 1440, height = 912 } end,
            scale = function() return 2 end } }
    end }
    horizon.setup({})
    os.getenv = real
    os.execute("rm -rf '" .. tmp .. "'")
    local function has(pattern)
        for _, f in ipairs(drawn) do if f:match(pattern) then return true end end
        return false
    end
    local stamp = os.date("%Y%m%d")
    check("warm-up draws the desk scale", has("^sun%-" .. stamp .. "%-x200%-273%-.*half"))
    check("warm-up draws the tablet scale", has("^sun%-" .. stamp .. "%-x240%-273%-.*half"))
    check("warm-up draws a plain sun to fall back on", has("^sun%-x240%-273%-.*half"))
    check("and its full disc", has("^sun%-x240%-232%-.*full"))
end

-- The views through Snowcap's real encoder: a field of the wrong shape only fails
-- when the layer is built. Runs with the LUA_PATH and LUA_CPATH of a Pinnacle
-- config process (/proc/<pid>/environ) and protoc on PATH; skipped elsewhere.
if not pcall(require, "pb") then
    print("skip encode: needs the Lua env Pinnacle runs its config with")
    return
end
local lib = package.searchpath("pinnacle", package.path):gsub("%.lua$", ""):gsub("/init$", "")
package.path = lib .. "/snowcap/?.lua;" .. lib .. "/snowcap/?/init.lua;" .. package.path
require("snowcap.grpc.protobuf").build_protos()
local W, pb = require("snowcap.widget"), require("pb")
local theme = require("rail.theme")
for _, mode in ipairs({ { "half", false }, { "sections", true }, { "section", true, 1 }, { "tip", false, nil, 2 } }) do
    local def = horizon.view({ w = 708, h = 1140, full = mode[2], section = mode[3], colors = theme.colors(nil),
        day = true, centre = { { kind = "news", glyph = "x", label = "NPR", text = "A headline about a thing", sub = "3 h ago",
            link = "https://x" }, { kind = "tips", text = "t", keys = "Mod + V" } }, pick = mode[4] or 1,
        half = half, sections = sections, parked = { { id = 1, app_id = "nemo" } },
        half_image = "/x.png", full_image = "/x.png", pill = function() return "/p.png" end,
        segment = function() return "/s.png", { x = -10, y = -10, w = 20, h = 20 } end,
        cap = function() return "/c.png", { x = -10, y = 10, w = 20, h = 20 } end })
    local ok, err = pcall(pb.encode, ".snowcap.widget.v1.WidgetDef", W.widget_def_into_api(def))
    check(mode[1] .. " view encodes", ok, tostring(err))
    check(mode[1] .. " view is one mouse area", def.mouse_area and def.mouse_area.child.stack ~= nil)
end
-- what a press finds: each button at its middle, the disc between them, outside off it
do
    local token = { w = 708, h = 1140, full = false, colors = theme.colors(nil), day = true, pick = 1, half = half,
        sections = sections, parked = { { id = 1, app_id = "nemo" } }, half_image = "/x.png",
        centre = { { kind = "tips", text = "t" }, { kind = "tips", text = "u" } },
        segment = function() return "/s.png", { x = -10, y = -10, w = 20, h = 20 } end,
        cap = function() return "/c.png", { x = -10, y = 10, w = 20, h = 20 } end }
    horizon.view(token)
    local g = horizon.geometry(708, 1140, false, #horizon.items(token), 1, false)
    local function at(x, y) local t = horizon.target(token.targets, x, y); return t and t.key end
    for i, t in ipairs(g.apps) do
        check("app " .. i .. " is found at its middle", at(t.x + t.size / 2, t.y + t.size / 2) == "app" .. i)
    end
    check("the parked window is found", at(g.parked[1].x + g.parked[1].size / 2, g.parked[1].y + g.parked[1].size / 2) == "parked1")
    check("the words are found", at(g.cx - 20, g.cy) == "story", at(g.cx - 20, g.cy))
    check("off the disc closes", at(5, 5) == "outside")
    check("between the buttons is the disc", at(g.disc.x + 1, g.cy) ~= "outside")
end
-- mid-spin, under the pointer and a press, and a search with its halo and a
-- missing app: the turned pictures and the hover areas encode too
do
    local a1, a2 = half[1], half[2]
    local def = horizon.view({ w = 708, h = 1140, full = true, colors = theme.colors(nil), day = false, pick = 1,
        half = half, sections = sections, parked = {}, query = "zen", spin = 0.3, hot = "app1", down = "app1",
        matches = { a1 }, suggest = true, missing = "Zen isn't installed here",
        halo = { role = { a2 }, kind = { a1 }, chip = { index = 1, name = "Web" } },
        half_image = "/x.png", full_image = "/x.png",
        segment = function() return "/s.png", { x = -10, y = -10, w = 20, h = 20 } end,
        cap = function() return "/c.png", { x = -10, y = 10, w = 20, h = 20 } end })
    local ok2, err2 = pcall(pb.encode, ".snowcap.widget.v1.WidgetDef", W.widget_def_into_api(def))
    check("a search mid-spin, hovered and pressed, encodes", ok2, tostring(err2))
end
-- drawn by Snowcap, where its client can: every ring button moves, by one key
if W.animate then
    local def = horizon.view({ w = 708, h = 1140, full = true, colors = theme.colors(nil), day = true, pick = 1, motion = 7,
        half = half, sections = sections, parked = {}, full_image = "/y.png",
        segment = function() return "/s.png", { x = -10, y = -10, w = 20, h = 20 } end,
        cap = function() return "/c.png", { x = -10, y = 10, w = 20, h = 20 } end })
    local ok3, bytes = pcall(pb.encode, ".snowcap.widget.v1.WidgetDef", W.widget_def_into_api(def))
    check("a view in motion encodes", ok3, tostring(bytes))
    local moving = 0
    local function count(t)
        if type(t) ~= "table" then return end
        if t.animate then moving = moving + 1; assert(t.animate.key == 7) end
        for _, v in pairs(t) do count(v) end
    end
    count(pb.decode(".snowcap.widget.v1.WidgetDef", bytes))
    check("the disc, tiles and labels all move", moving == 1 + 2 * #sections, tostring(moving))
    local function opens(motion)
        local v = horizon.view({ w = 708, h = 1140, full = false, colors = theme.colors(nil), day = true, pick = 1,
            motion = motion, opening = 7, half = half, sections = sections, parked = {}, half_image = "/y.png" })
        local ok4, sent = pcall(pb.encode, ".snowcap.widget.v1.WidgetDef", W.widget_def_into_api(v))
        check("an opening view encodes", ok4, tostring(sent))
        return pb.decode(".snowcap.widget.v1.WidgetDef", sent).mouse_area.child.animate
    end
    local rise = opens(7)
    check("opening slides and fades the whole launcher", rise and rise.fade and rise.turn_degrees > 0)
    check("a later motion doesn't slide it again", not opens(8))
    for _, full in ipairs({ false, true }) do
        local v = horizon.view({ w = 708, h = 1140, full = full, colors = theme.colors(nil), day = true, pick = 1,
            leaving = 9, half = half, sections = sections, parked = {}, half_image = "/y.png", full_image = "/y.png" })
        local ok5, sent = pcall(pb.encode, ".snowcap.widget.v1.WidgetDef", W.widget_def_into_api(v))
        check("a closing view encodes", ok5, tostring(sent))
        local region = pb.decode(".snowcap.widget.v1.WidgetDef", sent).input_region
        check("closing lets clicks through", region and not region.add)
        local hold = region.child.animate
        local go = hold.child.animate
        -- how far each holds the scene from its place when it starts, right and down
        local function start(a)
            local arm, turn = 1140 / 2 - a.center_y, math.rad(a.turn_degrees)
            return -arm * math.sin(turn), arm * math.cos(turn) - arm
        end
        local hx, hy = start(hold)
        local gx, gy = start(go)
        check("closing starts where it was", math.abs(hx + gx) < 0.1 and math.abs(hy + gy) < 0.1)
        check("and ends off the screen", hx >= horizon.geometry(708, 1140, full, 4, 0).radius, tostring(hx))
    end
end
local rail = require("rail.view").rail(W, theme.colors(nil), theme.sizes, { side = "right", mid = true,
    tags = { { name = "1", active = true } }, clock = { hh = "18", mm = "42", dow = "Sun", day = "30" } })
local ok, err = pcall(pb.encode, ".snowcap.widget.v1.WidgetDef", W.widget_def_into_api(rail))
check("rail with the clock button encodes", ok, tostring(err))

