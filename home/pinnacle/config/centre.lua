-- What Horizon shows inside its track: Stoic quotes, the news or tips, as the
-- Look page's "centre" setting says. Each is a list of
-- { kind, glyph, label, text, sub?, keys?, link? }; a tap opens the link
-- or moves on, and the arrows under it go back and forward.

local M = {}

-- Outlets rated near the centre and high on facts, so no one slant runs the
-- rotation; Ars for tech. AllSides was tried and dropped: its feed carries the
-- partisan outlets' own headlines.
M.FEEDS = {
    { "npr", "NPR", "https://feeds.npr.org/1001/rss.xml" },
    { "bbc", "BBC", "https://feeds.bbci.co.uk/news/world/rss.xml" },
    { "pbs", "PBS NewsHour", "https://www.pbs.org/newshour/feeds/rss/headlines" },
    { "csm", "CS Monitor", "https://rss.csmonitor.com/feeds/all" },
    { "ars", "Ars Technica", "https://feeds.arstechnica.com/arstechnica/index" },
}
local NEWS_STALE = 30 * 60
local NEWS_FRESH = 36 * 3600 -- older stories drop out
local PER_SOURCE = 6
local NEWS_KEPT = 30 * 86400 -- how far back the search goes

local function cache_dir()
    return (os.getenv("XDG_CACHE_HOME") or (os.getenv("HOME") or "") .. "/.cache") .. "/pinnacle-horizon"
end
function M.news_file(slug) return cache_dir() .. "/news-" .. slug .. ".xml" end

-- Each outlet's own icon, kept beside this file in outlets/<slug>.png (rounded,
-- 96 px; BBC's is drawn, its served icon has no letters).
local OUTLETS = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") or "") .. "/.config") .. "/pinnacle/outlets"
function M.outlet_logo(slug)
    local path = OUTLETS .. "/" .. slug .. ".png"
    local f = io.open(path)
    if f then f:close(); return path end
end

-- The well-known lines, in the old public-domain translations or close to them.
M.QUOTES = {
    { "Waste no more time arguing about what a good man should be. Be one.", "Marcus Aurelius" },
    { "If it is not right, do not do it; if it is not true, do not say it.", "Marcus Aurelius" },
    { "The best way of avenging thyself is not to become like the wrong-doer.", "Marcus Aurelius" },
    { "Very little is needed to make a happy life; it is all within yourself, in your way of thinking.",
        "Marcus Aurelius" },
    { "Loss is nothing else but change, and change is Nature's delight.", "Marcus Aurelius" },
    { "Look within. Within is the fountain of good, and it will ever bubble up, if thou wilt ever dig.",
        "Marcus Aurelius" },
    { "The soul becomes dyed with the colour of its thoughts.", "Marcus Aurelius" },
    { "Confine thyself to the present.", "Marcus Aurelius" },
    { "How much time he gains who does not look to see what his neighbour says or does or thinks.",
        "Marcus Aurelius" },
    { "Do every act of your life as though it were the very last act of your life.", "Marcus Aurelius" },
    { "Our life is what our thoughts make it.", "Marcus Aurelius" },
    { "Accept the things to which fate binds you, and love the people with whom fate brings you together.",
        "Marcus Aurelius" },
    { "We suffer more often in imagination than in reality.", "Seneca" },
    { "While we are postponing, life speeds by.", "Seneca" },
    { "It is not the man who has too little, but the man who craves more, that is poor.", "Seneca" },
    { "Begin at once to live, and count each separate day as a separate life.", "Seneca" },
    { "No man was ever wise by chance.", "Seneca" },
    { "As is a tale, so is life: not how long it is, but how good it is, is what matters.", "Seneca" },
    { "Associate with those who will make a better man of you.", "Seneca" },
    { "Wherever there is a human being, there is an opportunity for a kindness.", "Seneca" },
    { "Men are disturbed not by the things which happen, but by the opinions about the things.", "Epictetus" },
    { "No man is free who is not master of himself.", "Epictetus" },
    { "First say to yourself what you would be; and then do what you have to do.", "Epictetus" },
    { "If you want to improve, be content to be thought foolish and stupid.", "Epictetus" },
    { "Wealth consists not in having great possessions, but in having few wants.", "Epictetus" },
    { "Of things some are in our power, and others are not.", "Epictetus" },
    { "He is a wise man who does not grieve for the things which he has not, but rejoices for those which he has.",
        "Epictetus" },
    { "Only the educated are free.", "Epictetus" },
}

-- Curated how-tos. A tip that names a bind (its description in binds.lua) shows
-- that bind's live keys and drops out if the bind is gone; `touch` tips need the
-- Surface, `fleet` ones the ~/nixos checkout (the guest account has neither).
M.TIPS = {
    { "Windows", "Hold Shift as you drag to pull a window out of its snap group.",
        bind = "Move window alone, out of its snap group" },
    { "Windows", "Grab a window anywhere and drag to resize it.", bind = "Resize window" },
    { "Windows", "Pop a window out to float above the tiles, and back.", bind = "Toggle floating" },
    { "Windows", "Hop focus between the floating windows and the tiled ones.",
        bind = "Focus between floating and tiled" },
    { "Layout", "Switch a tag between dwindle and a scrolling strip of columns.",
        bind = "Switch tag layout: dwindle / scroll" },
    { "Layout", "Widen the focused column from the keyboard; the key before it narrows it.", bind = "Wider" },
    { "Tags", "Take the focused window along with you to the next tag.", bind = "Take window to next tag" },
    { "Apps", "Anything you copied lately is one keystroke away.", bind = "Clipboard history" },
    { "Apps", "Wi-Fi, sound, Bluetooth and the Look page share one panel.", bind = "Control panel" },
    { "Apps", "Notifications slide out of the rail and wait there.", bind = "Notifications" },
    { "Capture", "Snip a region and mark it up before it saves.", bind = "Screenshot + annotate" },
    { "Capture", "Record the screen; the same keys stop it.", bind = "Toggle screen recording" },
    { "Theme", "Step through the themes without opening a menu.", bind = "Next theme" },
    { "Session", "Turn the monitors off without locking.", bind = "Monitors off / on" },
    { "Session", "Every bind, grouped, on one sheet.", bind = "Show keybinds" },
    { "Horizon", "Start typing while Horizon is open to search every app." },
    { "Horizon", "Tap the middle of the moon for another; a headline's button opens the story." },
    { "Horizon", "Settings › Look › Launcher picks quotes, news or tips for this spot." },
    { "Horizon", "Find any headline from the last month by keyword; / does it from here too.", bind = "Search the news" },
    { "Rail", "Settings › Look › Icons hides the rail icons you never use." },
    { "Touch", "On dwindle, swipe in from the right to park a window, from the left to pull it out.", touch = true },
    { "Touch", "On a scroll tag, swipe in from either side to move along it.", touch = true },
    { "Touch", "Swipe in from the top edge for the control panel.", touch = true },
    { "Touch", "Swipe in from the right edge while the sun is up to open the whole disc.", touch = true },
    { "Fleet", "goodnight hold skips tonight's overnight run.", fleet = true },
    { "Fleet", "goodnight run --dry-run builds tonight's deploy without switching anything.", fleet = true },
    { "Fleet", "quivr shows every host's CPU, memory and temperatures, live.", fleet = true },
    { "Fleet", "on <host> <app> runs an app on another machine and shows its window here.", fleet = true },
    { "Fleet", "tree-sync rebase settles a DIVERGED wip without a merge.", fleet = true },
    { "Fleet", "secrets add puts a new key or password straight into sops.", fleet = true },
    { "Fleet", "ff shows this machine and the fleet's last known state at a glance.", fleet = true },
}

-- Lines from the shows in their library (/srv/Videos/kid_and_henry). Shows only:
-- never a YouTube channel or creator.
M.SILLY = {
    { "Take chances, make mistakes, get messy!", "Ms. Frizzle, The Magic School Bus" },
    { "Seatbelts, everyone!", "Ms. Frizzle, The Magic School Bus" },
    { "Science rules!", "Bill Nye the Science Guy" },
    { "Me want cookie!", "Cookie Monster, Sesame Street" },
    { "One! Ah ah ah!", "The Count, Sesame Street" },
    { "My cabbages!", "The Cabbage Merchant, Avatar" },
    { "Yip yip!", "Aang, Avatar" },
    { "Sharing tea with a fascinating stranger is one of life's true delights.", "Uncle Iroh, Avatar" },
    { "Pikachu, I choose you!", "Ash, Pokémon" },
    { "Looks like Team Rocket's blasting off again!", "Team Rocket, Pokémon" },
    { "Oh, Toodles!", "Mickey, Mickey Mouse Clubhouse" },
    { "Meeska, Mooska, Mickey Mouse!", "Mickey, Mickey Mouse Clubhouse" },
    { "Hot dog!", "Mickey, Mickey Mouse Clubhouse" },
    { "Grappling hook!", "Mabel, Gravity Falls" },
    { "For real life?", "Bluey" },
    { "Wackadoo!", "Bluey" },
}

local GLYPH = { stoic = "\u{F0757}", silly = "\u{F01F9}", news = "\u{F0395}", tips = "\u{F0336}" }

function M.silly()
    local out = {}
    for i, q in ipairs(M.SILLY) do
        out[i] = { kind = "silly", glyph = GLYPH.silly, label = "Silly", text = "“" .. q[1] .. "”", sub = q[2] }
    end
    return out
end

function M.quotes()
    local out = {}
    for i, q in ipairs(M.QUOTES) do
        out[i] = { kind = "stoic", glyph = GLYPH.stoic, label = "Stoic", text = "“" .. q[1] .. "”", sub = q[2] }
    end
    return out
end

-- Pure: bind description -> its first key chip, from keys.groups() output.
function M.chips(groups)
    local out = {}
    for _, g in ipairs(groups or {}) do
        for _, e in ipairs(g.entries or {}) do
            if e.chips and e.chips[1] and not out[e.desc] then out[e.desc] = e.chips[1] end
        end
    end
    return out
end

-- Pure: the tips this account and machine can use. `chips` from M.chips; `can`
-- says what's here ({ touch = bool, fleet = bool }).
function M.tips(chips, can, list)
    local out = {}
    for _, t in ipairs(list or M.TIPS) do
        local chip = t.bind and (chips or {})[t.bind]
        local fits = (not t.touch or can.touch) and (not t.fleet or can.fleet) and (not t.bind or chip)
        if fits then
            out[#out + 1] = { kind = "tips", glyph = GLYPH.tips, label = t[1], text = t[2], keys = chip }
        end
    end
    return out
end

local ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " ",
    lsquo = "‘", rsquo = "’", ldquo = "“", rdquo = "”", ndash = "–", mdash = "—", hellip = "…",
    ntilde = "ñ", aacute = "á", eacute = "é", iacute = "í", oacute = "ó", uacute = "ú", egrave = "è", agrave = "à",
    ccedil = "ç", atilde = "ã", auml = "ä", ouml = "ö", uuml = "ü", euml = "ë", iuml = "ï", ecirc = "ê", ocirc = "ô" }

local function unescape(s)
    s = s:gsub("^%s*<!%[CDATA%[(.-)%]%]>%s*$", "%1")
    s = s:gsub("&#[xX](%x+);", function(h) return utf8.char(tonumber(h, 16)) end)
    s = s:gsub("&#(%d+);", function(d) return utf8.char(tonumber(d)) end)
    s = s:gsub("&(%a+);", function(n) return ENTITIES[n] end)
    return (s:gsub("<[^>]->", ""):gsub("%s+", " "):match("^%s*(.-)%s*$"))
end

local ZONES = { GMT = "+0000", UT = "+0000", UTC = "+0000", EST = "-0500", EDT = "-0400", CST = "-0600",
    CDT = "-0500", MST = "-0700", MDT = "-0600", PST = "-0800", PDT = "-0700" }

local MONTHS = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6, Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11,
    Dec = 12 }

-- Pure: an RFC 822 date ("Tue, 09 Dec 2026 14:05:00 -0500") as a Unix time, or nil.
function M.rfc822(s)
    local d, mon, y, h, mi, sec, zone = (s or ""):match("(%d+) (%a+) (%d+) (%d+):(%d+):?(%d*) ?([%+%-]?%w*)")
    zone = ZONES[zone] or zone
    if not d or not MONTHS[mon] then return nil end
    -- os.time reads the table as local time; take that zone back out
    local t = os.time({ year = tonumber(y), month = MONTHS[mon], day = tonumber(d), hour = tonumber(h),
        min = tonumber(mi), sec = tonumber(sec) or 0 })
    local here = os.time(os.date("!*t", t))
    t = t + (t - here)
    if zone and #zone == 5 then
        local sign = zone:sub(1, 1) == "-" and -1 or 1
        t = t - sign * (tonumber(zone:sub(2, 3)) * 3600 + tonumber(zone:sub(4, 5)) * 60)
    end
    return t
end

-- Pure: an RSS document's items, { title, link, time, about }.
function M.parse_rss(xml)
    local out = {}
    for item in (xml or ""):gmatch("<item[^>]*>(.-)</item>") do
        local title = item:match("<title[^>]*>(.-)</title>")
        local link = item:match("<link[^>]*>(.-)</link>")
        if title then
            out[#out + 1] = { title = unescape(title), link = link and unescape(link) or nil,
                time = M.rfc822(item:match("<pubDate>(.-)</pubDate>")),
                about = unescape(item:match("<description[^>]*>(.-)</description>") or "") }
        end
    end
    return out
end

-- Pure: "just now", "40 min ago", "3 h ago", "2 days ago".
function M.ago(t, now)
    if not t then return nil end
    local s = math.max(0, now - t)
    if s < 120 then return "just now" end
    if s < 3600 then return (s // 60) .. " min ago" end
    if s < 2 * 86400 then return (s // 3600) .. " h ago" end
    return (s // 86400) .. " days ago"
end

local function file_age(path)
    local f = io.popen("stat -c %Y '" .. path .. "' 2>/dev/null")
    local m = f and tonumber(f:read("a"))
    if f then f:close() end
    return m and os.time() - m or nil
end

local function archive_file() return cache_dir() .. "/news-archive.tsv" end

-- Pure: the archive's text as stories, { time, slug, link, title, about }.
function M.parse_archive(text)
    local out = {}
    for line in (text or ""):gmatch("[^\n]+") do
        local time, slug, link, title, about = line:match("^(%d+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$")
        if time then
            out[#out + 1] = { time = tonumber(time), slug = slug, link = link, title = title, about = about }
        end
    end
    return out
end

-- Pure: the archive with the feeds' stories ({ slug, items }) added, newest first,
-- one per link. A story seen again takes the feed's wording; one with no date of
-- its own keeps the time it was first seen.
function M.merge(old, feeds, now)
    local by, out = {}, {}
    for _, s in ipairs(old) do by[s.link] = s end
    for _, f in ipairs(feeds) do
        for _, it in ipairs(f.items) do
            if it.link and it.link ~= "" then
                local had = by[it.link]
                by[it.link] = { time = it.time or had and had.time or now, slug = f.slug, link = it.link,
                    title = it.title, about = it.about or "" }
            end
        end
    end
    for _, s in pairs(by) do
        if now - s.time < NEWS_KEPT then out[#out + 1] = s end
    end
    table.sort(out, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.link < b.link
    end)
    return out
end

local function read(path)
    local f = io.open(path)
    local text = f and f:read("a")
    if f then f:close() end
    return text
end

local function write(path, text)
    local f = assert(io.open(path .. ".part", "w"))
    f:write(text)
    f:close()
    assert(os.rename(path .. ".part", path))
end

-- Every story still kept, the feeds' current ones saved among them.
function M.archive()
    local feeds = {}
    for _, f in ipairs(M.FEEDS) do
        local xml = read(M.news_file(f[1]))
        if xml then feeds[#feeds + 1] = { slug = f[1], items = M.parse_rss(xml) } end
    end
    if #feeds == 0 then return {} end
    local all = M.merge(M.parse_archive(read(archive_file())), feeds, os.time())
    local lines = {}
    for i, s in ipairs(all) do
        lines[i] = table.concat({ math.floor(s.time), s.slug, s.link, s.title, s.about }, "\t") .. "\n"
    end
    write(archive_file(), table.concat(lines))
    return all
end

-- Pure: a story as a rofi row: its age first, where a long headline can't push it
-- off, and the outlet's icon; the outlet's name and the summary are searched but not
-- shown (rofi's `meta`).
function M.row(s, name, logo, now)
    return M.ago(s.time, now) .. "  ·  " .. s.title .. "\0"
        .. (logo and "icon\x1f" .. logo .. "\x1f" or "") .. "meta\x1f" .. name .. " " .. s.about .. "\n"
end

-- Every kept headline in a list that narrows as keywords are typed; picking one
-- opens the story.
function M.search()
    M.refresh_news()
    local names, logos = {}, {}
    for _, f in ipairs(M.FEEDS) do names[f[1]], logos[f[1]] = f[2], M.outlet_logo(f[1]) end
    local rows, links, now = {}, {}, os.time()
    for i, s in ipairs(M.archive()) do
        rows[i] = M.row(s, names[s.slug] or s.slug, logos[s.slug], now)
        links[i] = s.link .. "\n"
    end
    local spawn = require("pinnacle.process").spawn
    if #rows == 0 then
        return spawn({ "notify-send", "-a", "pinnacle", "-u", "low", "News", "No headlines yet, fetching them now" })
    end
    local base = cache_dir() .. "/news-search"
    write(base .. ".rows", table.concat(rows))
    write(base .. ".links", table.concat(links))
    spawn({ "sh", "-c", [[
        i=$(menu --dmenu --index --words --prompt "News " --placeholder "Keywords" --width 90 --lines 12 < "$1.rows") || exit 0
        [ "$i" -ge 0 ] && exec xdg-open "$(sed -n "$((i + 1))p" "$1.links")"]], "sh", base })
end

-- Fetch the stale feeds in the background, one curl each so a dead outlet
-- doesn't hold up the rest.
function M.refresh_news()
    local jobs = {}
    for _, f in ipairs(M.FEEDS) do
        local file = M.news_file(f[1])
        local age = file_age(file)
        if not age or age >= NEWS_STALE then
            jobs[#jobs + 1] = string.format("(curl -fsSL --max-time 15 -A Mozilla/5.0 -o '%s.part' '%s' && mv '%s.part' '%s') &",
                file, f[3], file, file)
        end
    end
    if #jobs == 0 then return end
    -- a fetch replaces the feed, and with it the stories that have left it
    local ok, err = pcall(M.archive)
    if not ok then print("news archive: " .. tostring(err)) end
    require("pinnacle.process").spawn({ "sh", "-c",
        "mkdir -p '" .. cache_dir() .. "' && " .. table.concat(jobs, " ") .. " wait" })
end

-- Pure: { { name, items = parse_rss output } } as one rotation: each outlet's
-- freshest few, newest outlet first, dealt out a story at a time so no outlet
-- runs twice in a row while another has stories left.
function M.interleave(sources, now)
    local lanes = {}
    for _, src in ipairs(sources) do
        local fresh = {}
        for _, it in ipairs(src.items or {}) do
            if not it.time or now - it.time < NEWS_FRESH then fresh[#fresh + 1] = it end
        end
        table.sort(fresh, function(a, b) return (a.time or 0) > (b.time or 0) end)
        if #fresh > 0 then
            lanes[#lanes + 1] = { name = src.name, logo = src.logo, items = { table.unpack(fresh, 1, math.min(#fresh, PER_SOURCE)) } }
        end
    end
    table.sort(lanes, function(a, b) return (a.items[1].time or 0) > (b.items[1].time or 0) end)
    local out = {}
    for i = 1, PER_SOURCE do
        for _, lane in ipairs(lanes) do
            local it = lane.items[i]
            if it then
                local when = M.ago(it.time, now)
                out[#out + 1] = { kind = "news", glyph = GLYPH.news, label = lane.name, text = it.title,
                    sub = when, link = it.link, logo = lane.logo }
            end
        end
    end
    return out
end

function M.news()
    M.refresh_news()
    local sources = {}
    for _, f in ipairs(M.FEEDS) do
        local h = io.open(M.news_file(f[1]))
        if h then
            sources[#sources + 1] = { name = f[2], logo = M.outlet_logo(f[1]), items = M.parse_rss(h:read("a")) }
            h:close()
        end
    end
    local out = M.interleave(sources, os.time())
    if #out == 0 then
        out[1] = { kind = "news", glyph = GLYPH.news, label = "News", text = "No headlines yet", sub = "Fetching…" }
    end
    return out
end

local function exists(path)
    local f = io.open(path)
    if f then f:close() end
    return f ~= nil
end

-- The list for a mode. Tips read the live keybinds.
function M.list(mode)
    if mode == "news" then return M.news() end
    if mode == "silly" then return M.silly() end
    if mode == "tips" then
        local ok, infos = pcall(function() return require("pinnacle.input").bind_infos() end)
        local f = io.open("/sys/class/dmi/id/product_name")
        local product = f and f:read("l") or ""
        if f then f:close() end
        local can = { touch = product:find("^Surface") ~= nil,
            fleet = exists((os.getenv("HOME") or "") .. "/nixos/flake.nix") }
        return M.tips(M.chips(ok and require("panel.keys").groups(infos) or {}), can)
    end
    return M.quotes()
end

return M
