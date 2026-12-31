-- Horizon: the launcher behind the rail's clock. A half sun (a moon after dark)
-- on the right edge with a track of bubbles round its rim: four apps, More and the
-- parked apps. More or another swipe in from the edge completes the disc, its
-- track cut into sections, and a section fills the track with its apps. Inside
-- the track sits a quote, a headline or a tip (centre.lua). Apps are in apps.lua.
-- Pinnacle and Snowcap are required inside functions so the geometry loads in tests.

local M = { open = nil }

-- Everything is sized from the screen: the disc is SIZE of its shorter side, and the
-- tiles, glow and halo scale with it from the BASE radius they were drawn for.
local SIZE, BASE = 0.30, 280
-- the full disc is smaller than the half: the sun's bigger on the horizon than
-- overhead, and a smaller disc keeps the open launcher from turning into a blob
M.FULL = 0.85
function M.full_radius(r) return math.floor(r * M.FULL) end
local HALF_APPS, PARKED = 4, 4

local function scaled(n, r) return math.floor(n * r / BASE + 0.5) end

-- Opening, More and every change of view turn the rim into place: it starts SWEEP
-- degrees short (counter-clockwise, below on the half) and eases into place over
-- SECONDS, fading in as it comes. The buttons go one by one, STAGGER seconds apart
-- (less when there are many: the last leaves by SPREAD), so each closes up behind the
-- one before. The search halo turns the other way, a gear on the rim. EASE_IN is how
-- gently they set off: 1 at full speed, 2 slowly.
M.SPIN = { seconds = 0.55, sweep = 40, stagger = 0.06, spread = 0.36, ease_in = 1.5, fps = 50 }
-- Opening, the whole launcher also slides out from the edge as it fades in, `from` of the
-- disc's radius away. Nothing shows until its pictures are loaded, so it comes as one.
M.RISE = { seconds = 0.45, from = 0.3 }
-- Closing, it slides back behind the edge, all the way: Snowcap can't fade things out.
M.SET = { seconds = 0.35, ease_in = 2 }
function M.ease(t) return 1 - (1 - t ^ M.SPIN.ease_in) ^ 3 end
-- Pure: how long the i-th of n buttons waits before it sets off
function M.wait(i, n)
    return n > 1 and (i - 1) * math.min(M.SPIN.stagger, M.SPIN.spread / (n - 1)) or 0
end
local function tile_for(r) return scaled(56, r) end
local function glow_for(r) return scaled(16, r) end
-- the plate the words sit on, as a share of the track's inner radius
M.PLATE = 0.9

-- Pure: the disc's radius on a w×h surface. `zoom` is how much bigger the screen's
-- scale makes everything: handheld tablet mode shows the logical screen 1.2× smaller,
-- so the disc grows 1.2× to stay the same size in logical pixels, as the type is.
function M.radius(w, h, zoom)
    return math.floor(math.min(SIZE * math.min(w, h) * (zoom or 1), w / 2 - 16, h / 2 - 16))
end

-- Pure: the track's inner edge, for a disc of radius r.
function M.track(r) return r - tile_for(r) - scaled(18, r) end

-- Pure: where everything goes on a w×h surface. Angles are degrees from east,
-- counter-clockwise. Tiles are { x, y, size } by top-left corner; centre is the
-- box inside the track for the quote.
function M.geometry(w, h, full, apps, parked, cluster, zoom)
    local base = M.radius(w, h, zoom)
    local r = full and M.full_radius(base) or base
    local TILE = tile_for(r)
    local side = r + glow_for(r)
    local cx = full and w - side or w
    local cy = h // 2
    local rho = r - TILE / 2 - scaled(10, r)
    local inner = M.track(r)
    -- a rim button: its content's box at `angle`, and with `span` the segment of
    -- the track it owns, `span` degrees centred there
    local function tile(radius, angle, size, span)
        local a = math.rad(angle)
        return { x = math.floor(cx + radius * math.cos(a) - size / 2),
            y = math.floor(cy - radius * math.sin(a) - size / 2), size = size,
            seg = span and { a0 = angle - span / 2, a1 = angle + span / 2 } or nil }
    end
    local g = { radius = r, base = base, tile = TILE, inner = inner, apps = {}, parked = {}, cx = cx, cy = cy, full = full,
        band = { ri = inner, ro = r },
        disc = { x = cx - side, y = cy - side, w = full and 2 * side or side, h = 2 * side } }
    parked = math.min(parked, PARKED)
    if full then
        -- a few search results sit together at the top, not spread round the whole ring
        local step = 360 / apps
        if cluster then step = math.min(step, math.deg((TILE + 14) / rho)) end
        for i = 1, apps do g.apps[i] = tile(rho, 90 + (i - 1) * step, TILE, step) end
        g.hub = tile(0, 0, TILE)
        local box = math.floor(inner * 1.3)
        g.centre = { x = cx - box // 2, y = cy - box // 2, w = box, h = box }
    else
        for i = 1, math.min(apps, HALF_APPS) do g.apps[i] = tile(rho, 100 + (i - 1) * 20, TILE, 20) end
        g.hub = tile(rho, 180, TILE, 20)
        for i = 1, parked do g.parked[i] = tile(rho, 200 + (i - 1) * 20, TILE - scaled(14, r), 20) end
        -- a half disc is widest along the flat edge: keep the box near it
        local bw, bh = math.floor(inner * 0.76), math.floor(inner * 1.1)
        g.centre = { x = w - bw - 10, y = cy - bh // 2, w = bw, h = bh }
    end
    return g
end

-- Pure: words set to fill a round well, each line as wide as the circle's chord
-- across it (the narrower of its top and bottom edges) less `inset`. A half well
-- is cut by the screen edge, so its lines get half the chord. Lines are `lh`
-- tall and the block is centred on `mid` below the circle's centre (or, given
-- `from`, starts there); `em` is the
-- face's average glyph width as a share of its size. Returns { { text, width, dy } },
-- dy each line's top below the centre, or nil if the words don't fit.
function M.round_lines(text, px, em, R, lh, half, mid, inset, from)
    local words = {}
    for w in (text or ""):gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return {} end
    local per = px * em
    local function chord(dy)
        local c = R * R - dy * dy
        if c <= 0 then return 0 end
        c = math.sqrt(c)
        return (half and c or 2 * c) - (inset or 0)
    end
    local function set(n)
        local lines, i, top = {}, 1, from or (mid or 0) - n * lh / 2
        while i <= #words do
            local dy = top + #lines * lh
            local width = math.min(chord(dy), chord(dy + lh))
            local cap = math.floor(width / per)
            if cap < 1 then return nil end
            local line = words[i]
            i = i + 1
            while i <= #words and utf8.len(line) + 1 + utf8.len(words[i]) <= cap do
                line = line .. " " .. words[i]
                i = i + 1
            end
            if utf8.len(line) > cap then return nil end -- a word wider than its line
            lines[#lines + 1] = { text = line, width = math.floor(width), dy = math.floor(dy) }
        end
        return lines
    end
    -- the block is centred on its line count, which the widths depend on: grow it
    -- until the words fit the lines they're given
    for n = 1, math.floor(2 * R / lh) do
        local lines = set(n)
        if lines and #lines <= n then
            local exact = #lines < n and set(#lines)
            return (exact and #exact == #lines) and exact or lines
        end
    end
    return nil
end

-- The halo of apps near the one you typed: rings of segments outside the disc,
-- each ring thinner than the last (role-mates, kind-mates, the section's chip).
-- Sized from the half sun's radius: the full disc is smaller, its halo isn't.
local function halo_metrics(r)
    return { scaled(50, r), scaled(42, r), scaled(42, r) }, scaled(8, r)
end
M.halo_metrics = halo_metrics

-- Pure: { dir, role = { place... }, kind = ..., chip = place } for how many of each
-- (n = { role, kind, chip }). A place is a segment of its ring: { x, y, size } the
-- square its logo and name sit in, `seg` its angles and `band` its ring's radii
-- (both from the disc's centre, as the rim's), `arc` which ring. Groups that are
-- present take the nearest rings in order, so an empty inner ring leaves no gap.
-- The rings go on the side of the disc with room: left, else above, else below;
-- none if nothing fits.
function M.halo_places(g, w, h, n)
    local side = g.disc.h / 2
    local HALO_SIZES, HALO_GAP = halo_metrics(g.base or g.radius)
    local cx, cy = g.disc.x + g.disc.w / 2, g.disc.y + side
    local names = {}
    for _, name in ipairs({ "role", "kind", "chip" }) do
        if (n[name] or 0) > 0 then names[#names + 1] = name end
    end
    local radii, edge = {}, side
    for k = 1, #names do
        edge = edge + HALO_GAP
        radii[k] = edge + HALO_SIZES[k] / 2
        edge = edge + HALO_SIZES[k]
    end
    local need = edge - side
    local dir
    if g.disc.x >= need then dir = 180
    elseif g.disc.y >= need then dir = 90
    elseif h - (g.disc.y + g.disc.h) >= need then dir = 270
    else return { dir = nil } end
    local out = { dir = dir, role = {}, kind = {} }
    for k, name in ipairs(names) do
        local count, size, radius = n[name], HALO_SIZES[k], radii[k]
        -- a segment as long as its ring is thick, plus the gap to the next
        local pitch = math.deg((size + HALO_GAP) / radius)
        local band = { ri = radius - size / 2, ro = radius + size / 2 }
        local places = {}
        for i = 1, count do
            local deg = dir - (i - (count + 1) / 2) * pitch
            local a = math.rad(deg)
            local x = math.floor(cx + radius * math.cos(a) - size / 2)
            local y = math.floor(cy - radius * math.sin(a) - size / 2)
            -- the segment's corners reach a little past the square
            local m = HALO_GAP
            if x - m >= 0 and y - m >= 0 and x + size + m <= w and y + size + m <= h then
                places[#places + 1] = { x = x, y = y, size = size, arc = k, band = band,
                    seg = { a0 = deg - pitch / 2, a1 = deg + pitch / 2 } }
            end
        end
        out[name] = places
    end
    out.chip = out.chip and out.chip[1] or nil
    return out
end

-- Pure: the glyph for a running app, from the app it was launched as, and that
-- app's desktop id (else the window's own app id) for its logo.
function M.glyph(apps, app_id)
    local id = (app_id or ""):lower()
    for _, a in ipairs(apps) do
        local want = a.id:lower()
        if id == want or id:find(want:match("([^%.]+)$"), 1, true) then return a.icon, a.id end
    end
    return (id:match("([^%.]+)$") or "?"):sub(1, 1):upper(), app_id
end

local function is_day()
    local lat, lon = require("wallpaper").location()
    if lat then return require("sun").mode_at(os.time(), lat, lon) == "light" end
    local hour = os.date("*t").hour
    return hour >= 7 and hour < 19
end

local NIGHTS = 30 -- pictures per lunar month, one a night
local RECIPE = "23" -- bump when the drawing changes, or cached pictures stay
local CONFIG = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") or "") .. "/.config") .. "/pinnacle"
-- NASA SVS CGI Moon Kit (LRO, public domain), projected to the near side
local SURFACE = CONFIG .. "/moon.jpg"

-- Pure: how to paint the lit part of a disc of radius r at phase p. The lit half,
-- then an ellipse for the terminator that cuts it back or fills it out.
function M.mask(p, r)
    local c = math.cos(2 * math.pi * p)
    return { side = p < 0.5 and "right" or "left", ellipse = c > 0 and "black" or "white",
        rx = math.floor(math.abs(c) * r + 0.5) }
end

function M.night(t)
    return math.floor(require("sun").moon(t) * NIGHTS + 0.5) % NIGHTS
end

-- the same colours the rail wears, falling back where it does
local function colour(palette, key)
    local v = palette and palette[key]
    if type(v) ~= "string" or not v:match("^#%x%x%x%x%x%x$") then v = require("rail.theme").fallback[key] end
    return v
end

-- Pictures are drawn at the output's scale, k pixels a logical unit, so they're
-- shown pixel for pixel: one scaled down by a fraction comes out with jagged edges.
local function scale_tag(k) return string.format("x%d", math.floor(k * 100 + 0.5)) end

local function cache_dir()
    return (os.getenv("XDG_CACHE_HOME") or os.getenv("HOME") .. "/.cache") .. "/pinnacle-horizon"
end

-- Today's sun from NASA's Solar Dynamics Observatory (HMI continuum, public
-- domain): fetched once a day, painted like the moon so its sunspots show. Before
-- it arrives (or offline) the sun is the plain gradient.
M.SPOTS_URL = "https://sdo.gsfc.nasa.gov/assets/img/latest/latest_1024_HMIIC.jpg"
local function spots_file(day) return string.format("%s/sunspots-%s.jpg", cache_dir(), day) end

-- Today's picture and its date stamp, if it's here.
function M.spots()
    local stamp = os.date("%Y%m%d")
    local f = io.open(spots_file(stamp))
    if f then f:close(); return spots_file(stamp), stamp end
end

function M.fetch_spots()
    if M.spots() then return end
    local file = spots_file(os.date("%Y%m%d"))
    require("pinnacle.process").spawn({ "sh", "-c", string.format("mkdir -p '%s' && curl -fsSL --max-time 30"
        .. " -o '%s.part' '%s' && magick identify '%s.part' >/dev/null && mv '%s.part' '%s'"
        .. " && find '%s' -name 'sunspots-*.jpg' ! -name '%s' -delete",
        cache_dir(), file, M.SPOTS_URL, file, file, file, cache_dir(), file:match("[^/]+$")) })
end

-- The disc as a picture: iced caps corner radius at half the shorter side, so a
-- half disc can't be a rounded box. Returns its path and, while it doesn't exist,
-- the command that renders it (seconds: too slow to wait for on a tap).
-- The moon on a dark plate of radius rp, as a layer for a d×d picture: the
-- surface from a small copy, cut to flat tones, lit to tonight's phase.
local MOON_RES = 72
-- How strongly the sun and moon are printed: plain enough to see at a glance,
-- faint enough that the words over them still read.
M.PRINT = 0.4

-- The sun on the plate, as moon_print: today's picture (its spots and darker limb),
-- or before it's here a plain disc lit from the middle.
function M.sun_print(spots, rp, d, ink)
    local w = 2 * rp
    local face = spots and string.format("'%s' -colorspace gray -gravity center -crop 94%%x94%%+0+0 +repage"
        .. " -resize %dx%d! -blur 0x%d -level 8%%,80%%", spots, w, w, math.max(1, rp // 60))
        or string.format("-size %dx%d -define gradient:radii=%d,%d radial-gradient:white-'gray(35%%)'", w, w, rp, rp)
    return string.format(" \\( %s \\( -size %dx%d xc:black -fill white -draw 'circle %d,%d %d,0' \\)"
        .. " -compose multiply -composite -evaluate multiply %s -compose over -background black -gravity center"
        .. " -extent %dx%d -gravity northwest"
        .. " \\( -size %dx%d xc:'%s' \\) +swap -alpha off -compose copy_opacity -composite \\) -compose over -composite",
        face, w, w, rp, rp, rp, M.PRINT, d, d, d, d, ink)
end

function M.moon_print(night, rp, d, light)
    local w, m = 2 * rp, M.mask(night / NIGHTS, rp)
    return string.format(" \\( '%s' -colorspace gray -resize %dx%d! -blur 0x0.6 -level 10%%,95%% +dither -posterize 6"
        .. " -resize %dx%d! -blur 0x%d"
        .. " \\( -size %dx%d xc:black -fill white -draw 'rectangle %d,0 %d,%d' -fill %s -draw 'ellipse %d,%d %d,%d 0,360'"
        .. " -blur 0x%d +level 16%%,100%% \\) -compose multiply -composite"
        .. " \\( -size %dx%d xc:black -fill white -draw 'circle %d,%d %d,0' \\) -compose multiply -composite"
        .. " -evaluate multiply " .. M.PRINT .. " -compose over -background black -gravity center -extent %dx%d -gravity northwest"
        .. " \\( -size %dx%d xc:'%s' \\) +swap -alpha off -compose copy_opacity -composite \\) -compose over -composite",
        SURFACE, MOON_RES, MOON_RES, w, w, math.max(1, rp // 60),
        w, w, m.side == "right" and rp or 0, m.side == "right" and w or rp, w, m.ellipse, rp, rp, m.rx, rp,
        math.max(1, rp // 50), w, w, rp, rp, rp, d, d, d, d, light)
end

local disc
function disc(palette, radius, full, day, night, plain, k)
    k = k or 1
    -- worn like the rail: the disc is the rail's colour, its lines and ticks the
    -- alert colour the rail's warnings use; by day today's sunspots are printed
    -- faintly on the plate, by night tonight's moon
    local bar, ink = colour(palette, "PIT"), colour(palette, "FLARE")
    local cache = cache_dir()
    local spots, stamp
    if day and not plain then spots, stamp = M.spots() end
    local function name(shape)
        return string.format("%s/%s-%s-%d-%s-%s-%s-" .. RECIPE .. ".png", cache,
            day and (stamp and "sun-" .. stamp or "sun") or "moon-" .. night, scale_tag(k), radius, bar:sub(2),
            ink:sub(2), shape)
    end
    local path = name(full and "full" or "half")
    local f = io.open(path)
    if f then f:close(); return path end

    local r, c = math.floor(radius * k), math.floor((radius + glow_for(radius)) * k)
    local d = 2 * r
    -- a temp file per shell: a tap can start the render setup is already doing
    local function into(file) return string.format("-depth 8 png:'%s'.$$ && mv '%s'.$$ '%s'", file, file, file) end
    -- the half is cut from the full disc
    if not full then
        local whole, render = disc(palette, radius, true, day, night, plain, k)
        local crop = string.format("magick '%s' -crop %dx%d+0+0 +repage %s", whole, c, 2 * c, into(path))
        return path, render and render .. " && " .. crop or crop
    end
    local ri = math.floor(M.track(radius) * k)
    local rp = math.floor(ri * M.PLATE)
    local line = math.max(1, math.floor(2 * k + 0.5))
    local fade = math.floor(glow_for(radius) * k / 2)
    local ticks, hours = {}, {}
    for i = 0, 59 do
        local a, long = math.rad(i * 6), i % 5 == 0
        local f1, f2 = long and 0.93 or 0.945, long and 0.985 or 0.97
        local into_ = long and hours or ticks
        into_[#into_ + 1] = string.format("line %d,%d %d,%d", math.floor(r + f1 * ri * math.cos(a)),
            math.floor(r - f1 * ri * math.sin(a)), math.floor(r + f2 * ri * math.cos(a)), math.floor(r - f2 * ri * math.sin(a)))
    end
    -- the ring the buttons sit in is a darker well; its lines are the ink held back, so
    -- the buttons and the long ticks are what stands out
    local well = M.mix(bar, colour(palette, "NIGHT"), 0.55)
    local quiet, faint, strong = M.mix(bar, ink, 0.38), M.mix(bar, ink, 0.3), M.mix(bar, ink, 0.75)
    local cmd = {
        string.format("magick -size %dx%d xc:none -fill '%s' -draw 'circle %d,%d %d,0' -fill '%s' -draw 'circle %d,%d %d,%d'",
            d, d, well, r, r, r, bar, r, r, r, r - ri),
        day and M.sun_print(spots, rp, d, ink) or "",
        not day and M.moon_print(night, rp, d, ink) or "",
        -- the plate casts a little shade onto the tick ring; the buttons' ring is flat
        string.format(" \\( -size %dx%d xc:black -fill white -draw 'circle %d,%d %d,%d' -fill black"
            .. " -draw 'circle %d,%d %d,%d' -write mpr:ticks -negate -blur 0x%d mpr:ticks -compose multiply -composite"
            .. " -evaluate multiply 0.6 \\( -size %dx%d xc:'%s' \\) +swap -alpha off -compose copy_opacity -composite \\)"
            .. " -compose over -composite", d, d, r, r, r, r - ri, r, r, r, r - rp, math.max(2, math.floor(4 * k)), d, d,
            colour(palette, "NIGHT")),
        string.format("-fill none -stroke '%s' -strokewidth %d -draw 'circle %d,%d %d,%d' -draw 'circle %d,%d %d,%d'"
            .. " -stroke '%s' -draw '%s' -stroke '%s' -draw '%s'", quiet, line, r, r, r, r - rp, r, r, r, r - ri,
            faint, table.concat(ticks, " "), strong, table.concat(hours, " ")),
        "+stroke " .. string.format("-background none -gravity center -extent %dx%d", 2 * c, 2 * c),
        -- the rim: the same line as the rings inside, and the disc's colour
        -- running a little past it, quickly gone into whatever is behind
        string.format("\\( -size %dx%d xc:none -fill '%s99' -draw 'circle %d,%d %d,%d' -channel RGBA -blur 0x%d +channel \\)"
            .. " +swap -composite -fill none -stroke '%s' -strokewidth %d -draw 'circle %d,%d %d,%d' +stroke",
            2 * c, 2 * c, bar, c, c, c, c - r - fade, math.max(1, fade // 2), quiet, line, c, c, c,
            c - r + (line + 1) // 2),
        into(path),
    }
    return path, "mkdir -p '" .. cache .. "' && " .. table.concat(cmd, " ")
end

local PAD = 8 -- room around a pill for its rim

-- A label that stays on one line inside a bubble: the parenthetical goes, then the
-- tail, so it never wraps across the rim. Sans averages ~0.55 em a glyph.
local function fit(label, size, px)
    local most = math.max(4, math.floor(size * 0.8 / (px * 0.55)))
    local short = label:gsub("%s*%b()", ""):gsub("%s+$", "")
    if short == "" then short = label end
    if utf8.len(short) <= most then return short end
    return short:sub(1, utf8.offset(short, most) - 1):gsub("%s+$", "") .. "…"
end

-- An app's pill: a round button, filled like a rail tag chip. Same contract as disc().
function M.pill(palette, size, k)
    k = k or 1
    local look = M.look(palette)
    local fill, rim = look.top, look.rim_top
    local path = string.format("%s/pill4-%s-%d-%s-%s.png", cache_dir(), scale_tag(k), size, fill:sub(2), rim:sub(2))
    local f = io.open(path)
    if f then f:close(); return path end
    local r, c = math.floor(size * k / 2), math.floor((size / 2 + PAD) * k)
    local edge = math.max(1, math.floor(2 * k + 0.5))
    return path, string.format("mkdir -p '%s' && magick -size %dx%d xc:none -fill '%s' -stroke '%s' -strokewidth %d"
        .. " -draw 'circle %d,%d %d,%d' -depth 8 png:'%s'.$$ && mv '%s'.$$ '%s'", cache_dir(), 2 * c, 2 * c, fill,
        rim, edge, c, c, c, c - r + edge // 2, path, path, path)
end

-- A rim segment: the track's band between its two angles, INSET from the disc's rim
-- and the ring's inner line (their colour can be the button's rim's: touching, they
-- read as one doubled line), GAP in at each side so neighbours stand as far apart, its corners rounded by CORNER (both scale with the disc). Angles are
-- degrees from east, counter-clockwise, as in geometry.
local SEGMENT = "9" -- bump when the drawing changes
local function seg_metrics(radius) return scaled(4, radius), scaled(10, radius) end
-- the band inside its lines (the rim's 2 px lie in it, half of the inner one's), INSET
local function inset(radius) return scaled(6, radius) end
local function walls(band, radius) return band.ri + 1 + inset(radius), band.ro - 2 - inset(radius) end
local ROOM = 2 -- round a button's picture, for its soft edge

-- Pure: a segment's box (logical, from the disc's centre) and, at k pixels a unit,
-- the path that draws it: `shape` is its outline inset by the corner radius, to be
-- stroked that wide again with round joins.
function M.segment_shape(band, seg, radius, k)
    local gap, c = seg_metrics(radius)
    local ri, ro = walls(band, radius)
    local a0, a1 = math.rad(seg.a0), math.rad(seg.a1)
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    local n = math.max(2, math.ceil((seg.a1 - seg.a0) / 3))
    for i = 0, n do
        local a = a0 + (a1 - a0) * i / n
        for _, R in ipairs({ ri, ro }) do
            local x, y = R * math.cos(a), -R * math.sin(a)
            x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x), math.max(y1, y)
        end
    end
    local m = ROOM
    local box = { x = math.floor(x0) - m, y = math.floor(y0) - m }
    box.w, box.h = math.ceil(x1) + m - box.x, math.ceil(y1) + m - box.y
    local function p(R, a)
        return string.format("%.1f,%.1f", (R * math.cos(a) - box.x) * k, (-R * math.sin(a) - box.y) * k)
    end
    -- the straight sides sit `gap + c` in from the segment's edges at every radius
    local Ri, Ro = ri + c, ro - c
    local function ends(R) local d = (gap + c) / R; return a0 + d, a1 - d end
    local o0, o1 = ends(Ro)
    local i0, i1 = ends(Ri)
    if o1 <= o0 or i1 <= i0 then return box, nil end
    local large = (o1 - o0 > math.pi) and 1 or 0
    local outer = string.format("M %s A %.1f,%.1f 0 %d,0 %s", p(Ro, o0), Ro * k, Ro * k, large, p(Ro, o1))
    return box, { stroke = 2 * c * k,
        shape = string.format("%s L %s A %.1f,%.1f 0 %d,1 %s Z", outer, p(Ri, i1), Ri * k, Ri * k, large, p(Ri, i0)) }
end

-- Buttons are found by their outlines: one mouse area covers the whole launcher, and
-- Snowcap reports the pointer only when it goes from one outline to another. An
-- outline is a flat list of x, y pairs, from the disc's centre, y down.
local outlines = {}
local function outline(key, make)
    if not outlines[key] then outlines[key] = make() end
    return outlines[key]
end

-- Pure: add the arc of radius R from angle a to b (radians, counter-clockwise from
-- the right) to an outline.
local function arc(out, R, a, b)
    local n = math.max(2, math.ceil(math.abs(b - a) / math.rad(3)))
    for i = 0, n do
        local t = a + (b - a) * i / n
        out[#out + 1], out[#out + 2] = R * math.cos(t), -R * math.sin(t)
    end
end

-- Pure: a segment's tile: the band inside its lines, GAP in at each side.
function M.segment_outline(band, seg, radius)
    return outline(table.concat({ "seg", band.ri, band.ro, seg.a0, seg.a1, radius }, ","), function()
        local gap = seg_metrics(radius)
        local ri, ro = walls(band, radius)
        local a0, a1 = math.rad(seg.a0), math.rad(seg.a1)
        local out = {}
        arc(out, ro, a0 + math.asin(gap / ro), a1 - math.asin(gap / ro))
        arc(out, ri, a1 - math.asin(gap / ri), a0 + math.asin(gap / ri))
        return out
    end)
end

-- Pure: a circle of radius R round (x, y).
local function circle_outline(x, y, R)
    local out = {}
    arc(out, R, 0, 2 * math.pi)
    for i = 1, #out, 2 do out[i], out[i + 1] = out[i] + x, out[i + 1] + y end
    return out
end

-- Pure: the part of a circle of radius R between two heights and two sides.
local function slice(R, top, bottom, left, right)
    left, right = left or -R, right or R
    -- even steps by angle, so they stay fine where the circle runs flat
    local a, b = math.asin(math.max(-1, top / R)), math.asin(math.min(1, bottom / R))
    local out = {}
    for i = 0, 81 do -- down the left side, back up the right
        local down = i <= 40
        local y = R * math.sin(a + (b - a) * (down and i or 81 - i) / 40)
        local hw = math.sqrt(math.max(0, R * R - y * y))
        local x = down and math.max(left, -hw) or math.min(right, hw)
        out[#out + 1], out[#out + 2] = math.min(math.max(x, left), right), y
    end
    return out
end

-- Pure: whether an outline, moved by (dx, dy), holds (x, y).
function M.inside(points, x, y, dx, dy)
    x, y = x - (dx or 0), y - (dy or 0)
    local hit, n = false, #points
    local px, py = points[n - 1], points[n]
    for i = 1, n, 2 do
        local ax, ay = points[i], points[i + 1]
        if (ay > y) ~= (py > y) and x < (px - ax) * (y - ay) / (py - ay) + ax then hit = not hit end
        px, py = ax, ay
    end
    return hit
end

-- Pure: "#rrggbb" a share t of the way from a to b.
function M.mix(a, b, t)
    local out = {}
    for i = 2, 6, 2 do
        local x, y = tonumber(a:sub(i, i + 1), 16), tonumber(b:sub(i, i + 1), 16)
        out[#out + 1] = string.format("%02x", math.floor(x + (y - x) * t + 0.5))
    end
    return "#" .. table.concat(out)
end

-- A button's states: under the pointer and under a press.
M.STATES = { hover = true, down = true }

-- Every button is filled like a rail tag chip: an idle one is a workspace with
-- windows (chip), one under the pointer or pressed the selected workspace (accent);
-- what Enter launches is ringed in the accent. Pure: its colours.
function M.button_colours(palette, state)
    local chip, accent = colour(palette, "FADE"), colour(palette, require("rail.theme").accent_key())
    return M.STATES[state] and accent or chip, accent
end

-- Each button has a colour of its own, the palette's in turn; what isn't a choice of
-- its own (parked windows, the plate's foot) goes without. Pure: the nth's.
local HUES = { "SUN", "STAR", "MOON", "AURORA", "METEOR", "ECLIPSE", "FLARE" }
function M.hue(palette, n)
    if not n then return nil end
    local list, seen = {}, {}
    for _, key in ipairs(HUES) do
        local v = palette and palette[key] and colour(palette, key)
        if v and not seen[v] then seen[v] = true; list[#list + 1] = v end
    end
    return #list > 0 and list[(n - 1) % #list + 1] or nil
end

-- Pure: a button of colour `hue` in `state`: its fill, lit from above (top and foot),
-- and its rim (the same). The fill is the chip with some of the hue in it, near
-- enough to the chip that the rail's text colour reads on it in every state; the rim
-- is nearly the hue itself, and paler under the pointer.
function M.look(palette, hue, state)
    local chip, light, night = colour(palette, "FADE"), colour(palette, "LIGHT"), colour(palette, "NIGHT")
    local function bright(hex)
        return 0.299 * tonumber(hex:sub(2, 3), 16) + 0.587 * tonumber(hex:sub(4, 5), 16) + 0.114 * tonumber(hex:sub(6, 7), 16)
    end
    local pale, dark = light, night
    if bright(night) > bright(light) then pale, dark = night, light end
    hue = hue or M.mix(chip, light, 0.45)
    local base = M.mix(M.mix(chip, colour(palette, "PIT"), 0.35), hue, state == "hover" and 0.36 or state == "down" and 0.26 or 0.16)
    local rim = state == "hover" and M.mix(hue, pale, 0.4) or M.mix(base, hue, 0.62)
    local top, foot = M.mix(base, pale, 0.1), M.mix(base, dark, 0.28)
    if state == "down" then top, foot = foot, top end
    return { top = top, foot = foot, rim_top = M.mix(rim, pale, 0.22), rim_foot = M.mix(rim, dark, 0.3) }
end

-- Pure: WCAG contrast between two "#rrggbb"s.
function M.contrast(a, b)
    local function lum(hex)
        local out = 0
        for i, w in ipairs({ 0.2126, 0.7152, 0.0722 }) do
            local v = tonumber(hex:sub(2 * i, 2 * i + 1), 16) / 255
            out = out + w * (v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
        end
        return out
    end
    local x, y = lum(a), lum(b)
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05)
end

-- Pure: the nth button's hue as an ink on its own fill: only as much of the text
-- colour mixed in as it takes to reach `least` contrast in `state`.
function M.ink(palette, n, state, least)
    local hue, light = M.hue(palette, n), colour(palette, "LIGHT")
    if not hue then return light end
    local look = M.look(palette, hue, state)
    for t = 0, 0.9, 0.1 do
        local c = M.mix(hue, light, t)
        if math.min(M.contrast(c, look.top), M.contrast(c, look.foot)) >= least then return c end
    end
    return light
end

-- Pure: the room an outline leaves between heights y0 and y1, on the stretch nearest
-- x: its left and right walls there, or nil.
function M.room(points, x, y0, y1)
    local left, right = -math.huge, math.huge
    for i = 0, 4 do
        local y = y0 + (y1 - y0) * i / 4
        local xs, n = {}, #points
        local px, py = points[n - 1], points[n]
        for k = 1, n, 2 do
            local ax, ay = points[k], points[k + 1]
            if (ay > y) ~= (py > y) then xs[#xs + 1] = ax + (px - ax) * (y - ay) / (py - ay) end
            px, py = ax, ay
        end
        table.sort(xs)
        local best, l, rr = math.huge, nil, nil
        for k = 1, #xs - 1, 2 do
            local off = math.max(xs[k] - x, x - xs[k + 1], 0)
            if off < best then best, l, rr = off, xs[k], xs[k + 1] end
        end
        if not l then return nil end
        left, right = math.max(left, l), math.min(right, rr)
    end
    if right <= left then return nil end
    return left, right
end

-- Pure: a name in a segment: the biggest bold type (~0.72 em a letter) from `most`
-- down to `least` px that sets it whole between the walls, MARGIN clear of them, and
-- how far that moves it sideways from x. Its top is at y, and `size` is its box. The
-- icon above, { y0, y1, half } its heights and half its width, moves with it, so where
-- a slanted segment is tight for both they stand as far from its walls as each other.
local MARGIN = 5
function M.place_label(points, label, x, y, size, most, least, icon)
    local il, ir = M.room(points, x, icon.y0, icon.y1)
    local function at(px)
        local left, right = M.room(points, x, y + px * 0.25, y + px * 1.1) -- the letters, not their line
        if not left then return nil end
        local half = utf8.len(fit(label, 1e6, px)) * px * 0.72 / 2
        local fits = right - left >= 2 * (MARGIN + half)
        local lo, hi = left + half, right - half
        if il then lo, hi = math.max(lo, il + icon.half), math.min(hi, ir - icon.half) end
        lo, hi = lo + MARGIN, hi - MARGIN
        return fits, (lo <= hi and math.max(lo, math.min(hi, x)) or (lo + hi) / 2) - x
    end
    for px = most, least, -1 do
        local ok, dx = at(px)
        if ok and fit(label, size, px) == fit(label, 1e6, px) then return px, dx end
    end
    return least, select(2, at(least)) or 0
end

-- The button in the shape `d` gives (see segment_shape), painted as `look` says, its
-- rim the accent and thicker if `selected`. Returns path, render (nil once it exists).
local function paint(palette, path, W, H, d, look, selected)
    local f = io.open(path)
    if f then f:close(); return path end
    local rim_top, rim_foot = look.rim_top, look.rim_foot
    if selected then rim_top = select(2, M.button_colours(palette)); rim_foot = rim_top end
    return path, table.concat({
        string.format("mkdir -p '%s' && magick \\( -size %dx%d xc:none -fill white -stroke white -strokewidth %.1f"
            .. " -draw \"stroke-linejoin round path '%s'\" -alpha extract -write mpr:mask +delete \\)",
            cache_dir(), W, H, d.stroke, d.shape),
        string.format("-size %dx%d gradient:'%s'-'%s' mpr:mask -alpha off -compose copy_opacity -composite", W, H,
            look.top, look.foot),
        string.format("\\( -size %dx%d gradient:'%s'-'%s' \\( mpr:mask -morphology EdgeIn Disk:%.1f \\)"
            .. " -alpha off -compose copy_opacity -composite \\) -compose over -composite", W, H, rim_top, rim_foot,
            (selected and 3.5 or 2) * (d.k or 1)),
        string.format("-depth 8 png:'%s'.$$ && mv '%s'.$$ '%s'", path, path, path),
    }, " ")
end
local function look_tag(look) return (look.top .. look.foot .. look.rim_top):gsub("#", "") end

-- A segment's picture, drawn at k pixels a logical unit (the output's scale, so
-- it's shown pixel for pixel). Returns path, render (nil once it exists) and its box.
function M.segment(palette, band, seg, radius, selected, k, state, n)
    k = k or 1
    local box, d = M.segment_shape(band, seg, radius, k)
    if not d then return nil, nil, box end
    d.k = k
    local look = M.look(palette, M.hue(palette, n), state)
    local path = string.format("%s/seg%s-%s-%d-%d-%d-%d-%d-%s%s.png", cache_dir(), SEGMENT, scale_tag(k), radius,
        band.ri, band.ro, math.floor(seg.a0 * 10 + 0.5), math.floor(seg.a1 * 10 + 0.5), look_tag(look),
        selected and "-on" .. select(2, M.button_colours(palette)):sub(2) or "")
    local _, render = paint(palette, path, math.floor(box.w * k + 0.5), math.floor(box.h * k + 0.5), d, look, selected)
    return path, render, box
end

-- The plate's foot is a button, or two: the slice of the plate below a straight
-- cut at `chord` under the centre (and, in the half, short of the screen edge),
-- its curve INSET from the plate's rim, its corners rounded like a
-- segment's. With a `side` ("prev" or "next") it's that part of the foot, parted at
-- M.PART of the plate's radius: the half's is left of its middle, as the curve
-- leaves that end thin.
M.PART = { half = -0.34, full = 0 }

-- the x a side's button stops at, GAP short of the parting: left end, right end
local function cap_ends(c, radius)
    if not c.side then return nil, nil end
    local part = math.floor(c.rp * (c.half and M.PART.half or M.PART.full))
    local gap = seg_metrics(radius)
    if c.side == "prev" then return nil, part - gap end
    return part + gap, nil
end

-- Pure: the foot's box (logical, from the disc's centre) and paths, as segment_shape.
function M.cap_shape(c, radius, k)
    local _, corner = seg_metrics(radius)
    local R = c.rp - inset(radius)
    if c.chord >= R - 2 * corner then return nil end
    local hw = math.sqrt(R * R - c.chord * c.chord)
    local m = ROOM
    local from, to = cap_ends(c, radius)
    local box = { x = math.floor(from or -hw) - m, y = math.floor(c.chord) - m }
    box.w = (to and to + m or c.half and 0 or math.ceil(hw) + m) - box.x
    box.h = math.ceil(R) + m - box.y
    local function p(x, y) return string.format("%.1f,%.1f", (x - box.x) * k, (y - box.y) * k) end
    -- inset by the corner radius, then stroked that wide with round joins; the
    -- half's flat side runs past the screen edge so the crop leaves it square
    local Rc, y0 = R - corner, c.chord + corner
    local x0 = math.sqrt(Rc * Rc - y0 * y0)
    local xl = from and from + corner or -x0
    local xr = to and to - corner or c.half and corner * 2 or x0
    if xr <= xl then return nil end
    local function low(x) return math.max(y0, math.sqrt(math.max(0, Rc * Rc - x * x))) end
    local arc = string.format("A %.1f,%.1f 0 0,1 %s", Rc * k, Rc * k, p(xl, low(xl)))
    local shape = string.format("M %s L %s L %s %s Z", p(xl, y0), p(xr, y0), p(xr, low(xr)), arc)
    return box, { shape = shape, stroke = 2 * corner * k }
end

function M.cap(palette, c, radius, k, state)
    k = k or 1
    local box, d = M.cap_shape(c, radius, k)
    if not d then return nil end
    d.k = k
    local look = M.look(palette, nil, state)
    local path = string.format("%s/cap%s-%s-%d-%d-%d-%s%s-%s.png", cache_dir(), SEGMENT, scale_tag(k), radius, c.rp,
        c.chord, c.half and "half" or "full", c.side and "-" .. c.side or "", look_tag(look))
    local _, render = paint(palette, path, math.floor(box.w * k + 0.5), math.floor(box.h * k + 0.5), d, look)
    return path, render, box
end

-- Pure: the plate's foot, INSET from its rim (and in the half, left of the screen
-- edge), or its `side` if it has one.
function M.cap_outline(c, radius)
    return outline(table.concat({ "cap", c.rp, c.chord, tostring(c.half), tostring(c.side), radius }, ","), function()
        local R = c.rp - inset(radius)
        local from, to = cap_ends(c, radius)
        return slice(R, c.chord, R, from, c.half and math.min(to or 0, 0) or to)
    end)
end

-- Pure: the middle of a foot button's area, where its arrow goes.
local middles = {}
function M.cap_middle(c, radius)
    local key = table.concat({ c.rp, c.chord, tostring(c.half), tostring(c.side), radius }, ",")
    local hit = middles[key]
    if hit then return hit[1], hit[2] end
    local shape = M.cap_outline(c, radius)
    local sx, sy, n = 0, 0, 0
    for y = math.ceil(c.chord), c.rp, 2 do
        for x = -c.rp, c.half and 0 or c.rp, 2 do
            if M.inside(shape, x, y) then sx, sy, n = sx + x, sy + y, n + 1 end
        end
    end
    if n == 0 then return 0, c.chord end
    middles[key] = { sx / n, sy / n }
    return sx / n, sy / n
end

-- Pure: the words' part of the plate, above the foot's cut.
function M.story_outline(c)
    return outline(table.concat({ "story", c.rp, c.chord, tostring(c.half) }, ","), function()
        return slice(c.rp, -c.rp, c.chord, nil, c.half and 0 or nil)
    end)
end

-- Pure: the button of `targets` holding (x, y) on the surface; a later one is on
-- top, and one with no outline is the background.
function M.target(targets, x, y)
    for i = #targets, 1, -1 do
        local t = targets[i]
        if not t.points or M.inside(t.points, x, y, t.x, t.y) then return t end
    end
end

-- Linux refuses one argument over 128 KiB (and the spawn fails without a word),
-- so a long warm-up goes to as many shells as it needs.
local SHELL_MAX = 100000
local function run_renders(all)
    local batch, size = {}, 0
    local function flush()
        if #batch == 0 then return end
        require("pinnacle.process").spawn({ "sh", "-c", "export MAGICK_THREAD_LIMIT=2; " .. table.concat(batch, "; ") })
        batch, size = {}, 0
    end
    for _, render in ipairs(all) do
        if size + #render > SHELL_MAX then flush() end
        batch[#batch + 1] = render
        size = size + #render + 2
    end
    flush()
end

-- Tonight's picture if it's ready. Otherwise start rendering it and show the last
-- one made, if any.
local function picture(palette, radius, full, day, night, k)
    local path, render = disc(palette, radius, full, day, night, nil, k)
    if not render then return path end
    require("pinnacle.process").spawn({ "sh", "-c", render })
    -- the sun without today's spots meanwhile
    if day then
        local old, missing = disc(palette, radius, full, day, night, true, k)
        if not missing then return old end
    end
    for back = 1, day and 0 or NIGHTS - 1 do
        local old, missing = disc(palette, radius, full, day, (night - back) % NIGHTS, nil, k)
        if not missing then return old end
    end
end

M.disc = disc

-- Pure: does tapping this app open a menu? Only if some of its variants are installed.
local function has_menu(token, app)
    local ids = token.variants and token.variants[app.id]
    if not ids or not token.byid or token.group then return false end
    for _, id in ipairs(ids) do
        if token.byid[id] then return true end
    end
    return false
end
M.has_menu = has_menu

-- Pure: what the open view shows. Its tiles ({ icon, label, msg }), whether the
-- parked apps show, the hub button if any, which disc picture it sits on, and
-- whether the quote shows inside the track (a section has Back there instead).
function M.items(token)
    local tiles = {}
    local function each(list, name, msg)
        for i, a in ipairs(list) do
            tiles[i] = { icon = a.icon, label = a[name], msg = { [msg] = i }, menu = msg == "app" and has_menu(token, a),
                id = msg == "app" and a.id or a.logo and "icon:" .. a.logo or nil }
        end
    end
    if token.group then
        each(token.group.apps, "label", "app")
        return tiles, false, { icon = "\u{F004D}", label = "Back", msg = { back = true } }, "full_image", false
    end
    if token.matches then
        each(token.matches, "label", "app")
        if tiles[1] and not token.suggest then tiles[1].selected = true end -- what Enter launches
        return tiles, false, { icon = "\u{F004D}", label = "Back", msg = { back = true } }, "full_image", false
    end
    if not token.full then
        each(token.half, "label", "app")
        return tiles, true, { icon = "\u{F0141}", label = "More", msg = { more = true } }, "half_image", true
    end
    local section = token.section and token.sections[token.section]
    if section then
        each(section.apps, "label", "app")
        return tiles, false, { icon = "\u{F004D}", label = "Back", msg = { back = true } }, "full_image", false
    end
    each(token.sections, "name", "section")
    return tiles, false, nil, "full_image", true
end

-- Pure: the apps a launch can come from, for the parked apps' glyphs.
function M.everything(token)
    local all = {}
    for _, a in ipairs(token.half) do all[#all + 1] = a end
    for _, s in ipairs(token.sections) do
        for _, a in ipairs(s.apps) do all[#all + 1] = a end
    end
    return all
end


-- Faces for the centre: what they set and how wide a glyph runs on average. No
-- weights on Josefin: it's installed only as a variable font, and Snowcap swaps
-- any weight but the default for another face.
M.FACES = {
    stoic = { family = "EB Garamond", italic = true, em = 0.42, sizes = { 20, 18, 16, 15, 14, 13 } },
    silly = { em = 0.5, sizes = { 22, 20, 18, 17, 16, 15, 14 } },
    news = { family = "Noto Serif", weight = "SEMIBOLD", em = 0.55, sizes = { 18, 17, 16, 15, 14, 13, 12 } },
    tips = { em = 0.5, sizes = { 17, 16, 15, 14, 13 } },
}

-- Pure: where the centre's parts go on the plate in the well of g (all { x, y, w }
-- in surface pixels), set like print: the source at a fixed spot near the top, the
-- words hanging under it, each line as wide as the plate's curve lets its row be,
-- their footnote under them, and the foot with its arrows at a fixed spot near the
-- bottom. In the half every line starts at the curve, left-justified; in the full
-- disc it's all centred. Nothing crosses the plate's rim. nil and the foot's shape if
-- the words fit at no size.
M.SLOT = 0.62 -- the source and foot rows, as a share of the plate's radius from its centre

-- The foot's row mirrors the source's (ly, lh tall, above the centre): its middle,
-- the button's height and the cut above it, all below the centre.
local function foot_row(g, ly, lh)
    local fy = -ly - lh // 2
    local b = g.tile - scaled(14, g.radius)
    return fy, b, math.floor(fy - scaled(4, g.radius))
end

-- Pure: the plate of a full disc showing a section, a search or a menu: its name
-- on the source's row ({ y, h, px, x, w }), the room for a line under it
-- (`middle`, { x, y, w, h }) and Back as the plate's foot (`cap`, as cap_shape).
function M.back_plan(g)
    local ri = math.floor(g.inner * M.PLATE)
    local function z(n) return scaled(n, g.radius) end
    local lh = z(18)
    local ly = math.floor(-M.SLOT * ri - lh / 2)
    local _, _, chord = foot_row(g, ly, lh)
    local pad = math.floor(ri * 0.1)
    local function width(dy, h)
        local c = math.sqrt(math.max(0, ri * ri - math.max(dy * dy, (dy + h) * (dy + h))))
        return math.max(0, math.floor(2 * (c - pad)))
    end
    local tw = width(ly, lh)
    local top, bottom = ly + lh + z(10), chord - z(8)
    local mw = math.min(width(top, 0), width(bottom, 0))
    return { title = { x = g.cx - tw // 2, y = g.cy + ly, w = tw, h = lh, px = z(12) },
        middle = { x = g.cx - mw // 2, y = g.cy + top, w = mw, h = math.max(0, bottom - top) },
        cap = { rp = ri, chord = chord, half = false } }
end

function M.centre_plan(g, item, face)
    local ri, half = math.floor(g.inner * M.PLATE), not g.full
    local edge = half and math.floor(ri * 0.08) or 0  -- off the screen edge
    local pad = math.floor(ri * 0.1)                  -- off the rim
    local inset = half and edge + pad or 2 * pad
    local function z(n) return scaled(n, g.radius) end
    -- a row's free stretch between the rim and the screen edge (or the rim again)
    local function row(dy, h)
        local c = math.sqrt(math.max(0, ri * ri - math.max(dy * dy, (dy + h) * (dy + h))))
        return math.floor(g.cx - c + pad), math.floor(half and g.cx - edge or g.cx + c - pad)
    end
    local plan = {}

    -- the source: logo and name in semibold caps (~0.72 em) on one line, never
    -- wrapped. Its row is the same for every item: the default spot, or lower where
    -- the longest outlet's name (or this label) wouldn't fit across the curve there.
    local lh_label = z(18)
    local longest = utf8.len((item.label or ""):upper()) or 0
    local ok, centre = pcall(require, "centre")
    for _, f in ipairs(ok and centre.FEEDS or {}) do longest = math.max(longest, utf8.len(f[2])) end
    local lpx
    local function need(n) return math.floor(n * lpx * 0.72 + lpx * 1.6 + 8) end
    local ly = math.floor(-M.SLOT * ri - lh_label / 2)
    local function reach() -- how far up the row can sit with the longest name across it
        local across = need(longest) + (half and pad + edge or 2 * pad)
        local c = half and across or across / 2
        return c < ri and -math.floor(math.sqrt(ri * ri - c * c)) or 0
    end
    -- a size down or two before the row comes down
    for _, n in ipairs({ 12, 11, 10 }) do
        lpx = z(n)
        if reach() <= ly then break end
    end
    ly = math.max(ly, reach())
    local left, right = row(ly, lh_label)
    local lw = math.min(right - left, need(utf8.len((item.label or ""):upper()) or 0))
    plan.label = { x = half and left or g.cx - lw // 2, y = g.cy + ly, w = lw, h = lh_label, px = lpx,
        icon = math.floor(lpx * 1.6) }

    -- the foot: a fixed spot near the bottom, on the axis down the middle of the
    -- source's row, so it never moves with the words
    local axis = half and (left + right) // 2 or g.cx
    plan.axis = axis
    local fy, b, chord = foot_row(g, ly, lh_label)
    local fl, fr = row(fy - z(10), z(20))
    local fw = 2 * math.min(axis - fl, fr - axis)
    -- its arrows are the plate below a cut just under the words
    plan.foot = { x = axis - fw // 2, y = g.cy + fy - z(10), w = fw, mid = g.cy + fy, button = b,
        cap = { rp = ri, chord = chord, half = half } }

    -- the words hang from just under the source, each line as wide as its row
    local top, bottom = ly + lh_label + z(12), math.floor(fy - b / 2 - z(8))
    local foot_h = (item.sub or item.keys) and z(26) or 0
    for _, size in ipairs(face.sizes) do
        local px = z(size) -- the type grows with the disc, as the bubbles do
        local lh = math.floor(px * 1.28 + 0.5)
        local lines = M.round_lines(item.text, px, face.em, ri, lh, half, nil, inset, top)
        if lines and #lines > 0 and lines[#lines].dy + lh + foot_h <= bottom then
            plan.px, plan.lh, plan.lines = px, lh, {}
            for i, l in ipairs(lines) do
                plan.lines[i] = { text = l.text, x = half and g.cx - edge - l.width or g.cx - l.width // 2,
                    y = g.cy + l.dy, w = l.width }
            end
            local last = lines[#lines].dy + lh + z(8)
            local sl, sr = row(last, z(20))
            plan.sub = { x = sl, y = g.cy + last, w = sr - sl }
            return plan
        end
    end
    return nil, plan.foot.cap
end

-- The quote, headline or tip as part of the well: lines that follow its curve, a
-- label on its top arc. A press on it opens the story, or moves on if there's none.
-- Returns the plate's foot (see cap_shape), for the arrows.
local function centre_layers(W, ui, token, g, item, at, push, press, state)
    local C = token.colors
    local face = M.FACES[item.kind] or M.FACES.tips
    local plan, bare = M.centre_plan(g, item, face)
    local none = { red = 0, green = 0, blue = 0, alpha = 0 }
    if not plan then return bare end
    press("story", item.link and { read = true } or { step = 1 },
        M.story_outline(plan.foot.cap), g.cx, g.cy)

    -- each line gets room to spare either side: the plan's widths are estimates,
    -- and a line Snowcap wraps runs into the next
    local function z(n) return scaled(n, g.radius) end
    -- `flush`: set from the row's left end (the half's words, against the curve)
    local function line(p, text, style, height, flush)
        local function copy(dx, dy, st)
            push(at(p.x - (flush and 0 or 24) + dx, p.y + dy, W.container({ width = W.length.Fixed(p.w + 48),
                height = W.length.Fixed(height), halign = flush and W.alignment.START or W.alignment.CENTER,
                valign = W.alignment.CENTER,
                child = W.text({ text = text, style = st }) })))
        end
        copy(0, 0, style)
    end
    local function font(family, weight, italic)
        return { family = W.font.family.Name(family), weight = weight and W.font.weight[weight] or nil,
            style = italic and W.font.style.ITALIC or nil }
    end

    -- the rail's words: the headline in its light, the source in its text colour,
    -- the rest dimmed; the lines and ticks keep the alert colour
    -- (a story under the pointer takes the accent: it's a link)
    local ink, dim, mark = item.link and state("story") and C.accent or C.light, C.dim, C.text
    local flush = not g.full

    -- the source: the outlet's own icon (else the kind's glyph) and its name in caps
    local L = plan.label
    local label = (item.label or ""):upper()
    local icon = item.logo
        and W.Image({ handle = { path = item.logo }, width = W.length.Fixed(L.icon), height = W.length.Fixed(L.icon),
            content_fit = W.image.content_fit.CONTAIN })
        or W.text({ text = item.glyph or "", style = { color = mark, pixels = L.px, font = font(ui.MONO) } })
    -- room to spare on the open side, short of the screen edge (a box past the
    -- surface is squeezed, and the name in it wraps)
    local room = flush and math.min(L.w + 48, g.cx - L.x) or L.w + 48
    push(at(flush and L.x or L.x - 24, L.y, W.container({ width = W.length.Fixed(room), height = W.length.Fixed(L.h),
        halign = flush and W.alignment.START or W.alignment.CENTER, valign = W.alignment.CENTER,
        child = W.row({ spacing = 8, item_alignment = W.alignment.CENTER, children = { icon,
            W.text({ text = label, style = { color = mark, pixels = L.px,
                font = font(ui.SANS, "SEMIBOLD") } }) } }) })))

    local body = { color = ink, pixels = plan.px, font = font(face.family or ui.SANS, face.weight, face.italic) }
    for _, l in ipairs(plan.lines) do line(l, l.text, body, plan.lh, flush) end

    if item.keys then
        -- the live keys, as a keycap
        push(at(plan.sub.x, plan.sub.y, W.container({ width = W.length.Fixed(plan.sub.w), height = W.length.Fixed(z(22)),
            halign = flush and W.alignment.START or W.alignment.CENTER, valign = W.alignment.CENTER, child = W.container({
                padding = { top = 2, bottom = 2, left = 8, right = 8 },
                style = { background = { color = none }, text_color = dim, border = { color = dim, width = 1,
                    radius = { top_left = 6, top_right = 6, bottom_right = 6, bottom_left = 6 } } },
                child = W.text({ text = item.keys, style = { color = dim, pixels = z(11), font = font(ui.MONO) } }) }) })))
    elseif item.sub then
        local quote = item.kind == "stoic" or item.kind == "silly"
        local sub = quote and "— " .. item.sub or item.sub
        line(plan.sub, sub, { color = quote and mark or dim, pixels = z(13),
            font = font(item.kind == "stoic" and "EB Garamond" or ui.SANS) }, z(20), flush)
    end

    return plan.foot.cap
end

-- Snowcap (iced) turns an image clockwise for positive degrees; the rim's angles
-- run counter-clockwise.
local CLOCKWISE = -1

local function view(token)
    local W = require("snowcap.widget")
    local C, S = token.colors, require("rail.theme").sizes
    local ui = require("ui")
    local tiles, with_parked, hub, image, quote = M.items(token)
    local parked = with_parked and token.parked or {}
    local g = M.geometry(token.w, token.h, token.full, #tiles, #parked, token.matches ~= nil and not token.group, token.zoom)
    local layers = {}
    local function push(l) layers[#layers + 1] = l end

    local function at(x, y, child)
        return W.container({ width = W.length.Fixed(token.w), height = W.length.Fixed(token.h),
            padding = { left = x, top = y, right = 0, bottom = 0 }, child = child })
    end
    local function empty() return W.column({ children = {} }) end
    -- (a picture's soft edge reaches a few pixels past the screen's: let it, or the half's
    -- end segments would vanish; one turned further out waits behind the edge)
    local past = ROOM + 4
    local function slot(x, y, w, h, child)
        if x >= -past and y >= -past and x + w <= token.w + past and y + h <= token.h + past then push(at(math.max(0, x), math.max(0, y), child)) end
    end
    local function fade(c, a) return { red = c.red, green = c.green, blue = c.blue, alpha = (c.alpha or 1) * a } end
    -- the spin: how far the rings still have to turn, and how much of them shows
    local turn = token.spin and M.SPIN.sweep * (1 - M.ease(token.spin)) or 0
    local shown = token.spin and math.min(1, M.ease(math.min(1, token.spin * 1.6))) or 1
    -- or Snowcap draws it, given how a thing moves: turned about the disc's centre, a
    -- picture (its top left at x, y) with it and words upright, after `wait` seconds
    local function move(x, y, deg, rotate, fade_in, child, wait, seconds)
        if not token.motion then return child end
        return W.animate({ child = child, key = token.motion, duration_ms = (seconds or M.SPIN.seconds) * 1000,
            delay_ms = (wait or 0) * 1000, ease_in = M.SPIN.ease_in,
            turn_degrees = CLOCKWISE * deg, center_x = g.cx - x, center_y = g.cy - y, rotate = rotate, fade = fade_in })
    end
    -- (x, y) from the disc's centre, turned `deg` counter-clockwise round it
    local function orbit(x, y, deg)
        if deg == 0 then return x, y end
        local a = math.rad(deg)
        local c, s = math.cos(a), math.sin(a)
        return x * c + y * s, -x * s + y * c
    end

    -- under the pointer or a press, by the button's key
    local function state(key)
        if not key or token.hot ~= key then return nil end
        return token.down == key and "down" or "hover"
    end
    -- what a press can land on, in the order drawn (update() asks M.target)
    local targets = {}
    token.targets = targets
    local function press(key, msg, points, x, y)
        targets[#targets + 1] = { key = key, msg = msg, points = points, x = x, y = y }
    end

    -- an app's logo where it has one, its glyph until then or without
    local function mark(id, glyph, px, line, opacity)
        local logo = token.logo and token.logo(id)
        if not logo then return line(glyph, px, ui.MONO) end
        local side = math.floor(px * 1.25 + 0.5)
        return W.Image({ handle = { path = logo }, width = W.length.Fixed(side), height = W.length.Fixed(side),
            content_fit = W.image.content_fit.CONTAIN, opacity = opacity < 1 and opacity or nil })
    end
    -- the picture in `state`, the resting one while that renders, and the other
    -- states queued so they're there when the pointer comes; then the resting one if
    -- that's another, to go under it (a lit one takes Snowcap a frame to load)
    local function lit(get, st)
        local picture, box = get(st)
        if st and not picture then picture, box = get(nil) end
        for s in pairs(M.STATES) do if s ~= st then get(s) end end
        local rest = st and get(nil)
        return picture, box, rest ~= picture and rest or nil
    end

    -- a ring button: its segment's picture (lit under the pointer or a
    -- press) turned with the spin, its logo and label riding along upright, and the
    -- squares along the segment that press it. o: { band, radius, turn, opacity, wait }
    local function segment(t, glyph, label, msg, key, o)
        local band, radius = o.band or g.band, o.radius or g.radius
        local st = state(key)
        local picture, box, rest = lit(function(s) return token.segment(band, t.seg, radius, o.selected, s, o.n) end, st)
        local deg, opacity = turn * (o.turn or 1), (o.opacity or 1) * shown
        local sweep = M.SPIN.sweep * (o.turn or 1)
        if picture then
            local x, y = orbit(box.x + box.w / 2, box.y + box.h / 2, deg)
            x, y = math.floor(g.cx + x - box.w / 2 + 0.5), math.floor(g.cy + y - box.h / 2 + 0.5)
            for _, path in ipairs({ rest or picture, rest and picture }) do
                slot(x, y, box.w, box.h, move(x, y, sweep, true, true, W.Image({ handle = { path = path },
                    width = W.length.Fixed(box.w), height = W.length.Fixed(box.h), content_fit = W.image.content_fit.FILL,
                    rotation_degrees = deg ~= 0 and CLOCKWISE * deg or nil, opacity = opacity < 1 and opacity or nil }), o.wait))
            end
        end
        local function line(text, px, family, tint, weight)
            return W.text({ text = text, width = W.length.Fill, halign = W.alignment.CENTER,
                style = { color = fade(tint or C.light, opacity), pixels = px,
                    font = { family = W.font.family.Name(family), weight = weight } } })
        end
        -- the glyph in the segment's own colour, the name in a paler cut of it
        local function tint(least) return token.ink and token.ink(o.n, st, least) or C.light end
        -- (the font's icons overhang their cell on the right: pulled back to the middle)
        local function glyph_line(text, size, family)
            return W.container({ width = W.length.Fill, padding = { top = 0, left = 0, bottom = 0, right = math.floor(size * 0.2 + 0.5) },
                child = line(text, size, family, tint(4.5)) })
        end
        local k = t.size / 70
        local function px(n, least) return math.max(least or 0, math.floor(n * k + 0.5)) end
        -- the logo lifts a little under the pointer and sinks under a press
        local grow = st == "hover" and 1.1 or st == "down" and 0.92 or 1
        -- a glyph is drawn smaller than its type size, a logo isn't
        local big = label and not o.menu and not (token.logo and token.logo(o.id))
        local rest_px = px(big and 36 or not label and 28 or o.menu and 24 or 29)
        local logo = token.logo and token.logo(o.id)
        local tall = rest_px * (logo and 1.25 or 1.3)
        -- its box is as tall as it gets (`room` over and under), whatever its state, so
        -- it grows from its middle and the name under it stays put
        local room = math.ceil(tall * 0.05)
        local box_h = math.ceil(tall) + 2 * room
        local rows = { W.container({ width = W.length.Fill, height = W.length.Fixed(box_h),
            halign = W.alignment.CENTER, valign = W.alignment.CENTER,
            child = mark(o.id, glyph, math.floor(rest_px * grow + 0.5), glyph_line, opacity) }) }
        local top, dx = px(label and (big and 1 or o.menu and 5 or 8) or 14) - room, 0
        local points = M.segment_outline(band, t.seg, radius)
        if label then
            local half = rest_px * (logo and 0.625 or 0.42)
            local y = t.y - g.cy + top
            local size
            size, dx = M.place_label(points, label, t.x + t.size / 2 - g.cx, y + box_h, t.size,
                px(o.menu and 12 or 14, 9), px(10, 9), { y0 = y + box_h / 2 - half, y1 = y + box_h / 2 + half, half = half })
            rows[2] = line(fit(label, t.size, size), size, ui.SANS, tint(7), W.font.weight.BOLD)
        end
        if o.menu then
            -- a quiet three dots: tapping this one opens a menu
            rows[#rows + 1] = W.text({ text = "\u{F01D8}", width = W.length.Fill, halign = W.alignment.CENTER,
                style = { color = fade(C.light, opacity * 0.55), pixels = px(11, 9), font = { family = W.font.family.Name(ui.MONO) } } })
        end
        local x, y = orbit(t.x + t.size / 2 + dx - g.cx, t.y + t.size / 2 - g.cy, deg)
        if st == "down" then top = top + 1 end
        x, y = math.floor(g.cx + x - t.size / 2 + 0.5), math.floor(g.cy + y - t.size / 2 + 0.5)
        slot(x, y, t.size, t.size, move(x, y, sweep, false, true, W.container({ width = W.length.Fixed(t.size), height = W.length.Fixed(t.size),
                padding = { top = math.max(0, top), left = 0, right = 0, bottom = 0 },
                child = W.column({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 0, children = rows }) }), o.wait))
        press(key, msg, points, g.cx, g.cy)
    end
    -- a round button, while there's no segment to draw (tests, or no theme yet)
    local function tile(t, glyph, label, msg, key, selected, id)
        local styles = ui.button_styles(C, S, C.light, C.chip)
        styles.hovered.background, styles.pressed.background = { color = C.accent }, { color = C.accent }
        styles.hovered.text_color, styles.pressed.text_color = C.on_accent, C.on_accent
        local half = t.size / 2
        local round = { top_left = half, top_right = half, bottom_right = half, bottom_left = half }
        for _, st in pairs(styles) do
            st.border.radius, st.border.color = round, C.edge
            if selected then st.border.width, st.border.color = 3, C.accent end
        end
        local function line(text, px, family)
            return W.text({ text = text, width = W.length.Fill, halign = W.alignment.CENTER,
                style = { color = C.light, pixels = px, font = { family = W.font.family.Name(family) } } })
        end
        local rows = { mark(id, glyph, 24, line, 1) }
        if label then rows[2] = line(fit(label, t.size, 10), 10, ui.SANS) end
        push(at(t.x, t.y, W.button({ width = W.length.Fixed(t.size), height = W.length.Fixed(t.size),
            padding = { top = 12, left = 0, right = 0, bottom = 0 }, style = styles,
            child = W.column({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 2, children = rows }) })))
        press(key, msg, circle_outline(half, half, half), t.x, t.y)
    end
    local function add(t, glyph, label, msg, key, o)
        if t.seg and token.segment then return segment(t, glyph, label, msg, key, o) end
        tile(t, glyph, label, msg, key, o.selected, o.id)
    end

    -- the plate's foot as a button (Back, or one of the centre's arrows, a `side` with
    -- no word): its picture, its mark and word, and rows that press it
    local function foot(c, glyph, word, msg, key)
        local st = state(key)
        local picture, box, rest = lit(function(s) return token.cap(g, c, s) end, st)
        if picture then
            for _, path in ipairs({ rest or picture, rest and picture }) do
                slot(g.cx + box.x, g.cy + box.y, box.w, box.h, W.Image({ handle = { path = path },
                    width = W.length.Fixed(box.w), height = W.length.Fixed(box.h), content_fit = W.image.content_fit.FILL }))
            end
        end
        local ink = C.light
        local hw = math.floor(math.sqrt(math.max(0, c.rp * c.rp - c.chord * c.chord)))
        local depth = c.rp - c.chord
        local px = scaled(word and 13 or 18, g.radius)
        local x, y, w, h = -hw, c.chord, c.half and hw or 2 * hw, math.floor(depth * 0.7)
        if c.side then
            -- both arrows on one row, the one the thinner side leaves room for
            local mx = M.cap_middle(c, g.radius)
            local _, my = M.cap_middle({ rp = c.rp, chord = c.chord, half = c.half, side = "prev" }, g.radius)
            w, h = px * 2, px * 2
            x, y = math.floor(mx - px + 0.5), math.floor(my - px + 0.5)
        end
        push(at(g.cx + x, g.cy + y + (st == "down" and 1 or 0), W.container({ width = W.length.Fixed(w),
            height = W.length.Fixed(h), halign = W.alignment.CENTER, valign = W.alignment.CENTER,
            child = W.row({ spacing = 6, item_alignment = W.alignment.CENTER, children = {
                W.text({ text = glyph, style = { color = ink, pixels = px + 2, font = { family = W.font.family.Name(ui.MONO) } } }),
                word and W.text({ text = word, style = { color = ink, pixels = px, font = { family = W.font.family.Name(ui.SANS) } } }) } }) })))
        press(key, msg, M.cap_outline(c, g.radius), g.cx, g.cy)
    end

    push(at(0, 0, empty())) -- the stack takes its first layer's size
    -- a press off the disc closes; one on it between the buttons does nothing
    press("outside", { close = true })
    -- the full disc, unseen under the half: Snowcap drops a picture that isn't drawn,
    -- and loading one again leaves a hole for a few frames
    if image ~= "full_image" and token.full_image then
        push(at(0, 0, W.Image({ handle = { path = token.full_image }, opacity = 0, width = W.length.Fixed(1), height = W.length.Fixed(1) })))
    end
    -- a section, a search or a menu has Back at the plate's foot, not a hub on the rim
    local back = g.full and hub and hub.msg.back and M.back_plan(g)
    -- the rim's buttons in the order they set off: apps, the hub, open windows
    local rim = #g.apps + ((hub and not back) and 1 or 0) + #g.parked
    local picture = token[image]
    if picture then
        -- the full disc turns with its ring; the half
        -- is cut at the screen edge and only its ring turns
        local deg = g.full and turn or 0
        local w, h = g.disc.w, g.disc.h
        press("disc", { nothing = true }, { 0, 0, w, 0, w, h, 0, h }, g.disc.x, g.disc.y)
        push(at(g.disc.x, g.disc.y, move(g.disc.x, g.disc.y, g.full and M.SPIN.sweep or 0, true, false, W.Image({ handle = { path = picture }, width = W.length.Fixed(g.disc.w),
            height = W.length.Fixed(g.disc.h), content_fit = W.image.content_fit.FILL,
            rotation_degrees = deg ~= 0 and CLOCKWISE * deg or nil }), 0, M.SPIN.seconds + M.wait(rim, rim))))
    end
    local item = quote and token.centre and token.centre[token.pick]
    local arrows
    if item then arrows = centre_layers(W, ui, token, g, item, at, push, press, state) end

    -- a section, a search or a menu: its name printed on the plate, Back its foot
    if back then
        local mark_ink = C.text
        local glyph, name = "\u{F0349}", "Search"
        local s = token.section and token.sections[token.section]
        if token.group then glyph, name = token.group.app.icon or "", token.group.app.label
        elseif not token.matches and s then glyph, name = s.icon or "", s.name end
        local T = back.title
        local font = { family = W.font.family.Name(ui.SANS), weight = W.font.weight.SEMIBOLD }
        push(at(T.x, T.y, W.container({ width = W.length.Fixed(T.w), height = W.length.Fixed(T.h),
            halign = W.alignment.CENTER, valign = W.alignment.CENTER,
            child = W.row({ spacing = 8, item_alignment = W.alignment.CENTER, children = {
                W.text({ text = glyph, style = { color = mark_ink, pixels = T.px + 2, font = { family = W.font.family.Name(ui.MONO) } } }),
                W.text({ text = fit(name:upper(), T.w, T.px), style = { color = mark_ink, pixels = T.px, font = font } }) } }) })))
    end
    if token.missing then
        -- on the plate under the search's name; over open windows the words get a base
        local box = back and back.middle or g.centre
        local words = W.text({ text = token.missing, halign = W.alignment.CENTER, width = W.length.Fill,
            style = { color = C.dim, pixels = scaled(14, g.radius),
                font = { family = W.font.family.Name(ui.SANS) } } })
        push(at(box.x, box.y, W.container({ width = W.length.Fixed(box.w), height = W.length.Fixed(math.max(24, box.h)),
            halign = W.alignment.CENTER, valign = W.alignment.CENTER, child = words })))
    end

    if token.matches and token.halo then
        local h = token.halo
        local place = M.halo_places(g, token.w, token.h,
            { role = #h.role, kind = #h.kind, chip = h.chip and 1 or 0 })
        -- rings of their own outside the disc, fainter ring by ring, turning the
        -- other way to the rim as they come
        local strength = { 1, 0.85, 0.7 }
        local function ring(t, glyph, label, msg, key, menu, id, wait)
            add(t, glyph, label, msg, key, { band = t.band, radius = g.base, turn = -0.6,
                opacity = strength[t.arc], menu = menu, id = id, wait = wait })
        end
        for _, name in ipairs({ "role", "kind" }) do
            for i, t in ipairs(place[name] or {}) do
                local a = h[name][i]
                ring(t, a.icon, a.label, { halo = { name, i } }, "halo-" .. name .. i, has_menu(token, a), a.id, M.wait(i, #place[name]))
            end
        end
        if place.chip then
            ring(place.chip, h.chip.icon or "\u{F0493}", h.chip.name, { section = h.chip.index }, "chip", nil, h.chip.id)
        end
    end
    local all = #g.parked > 0 and M.everything(token)
    -- the last to set off is drawn first: on a full ring it starts where the first
    -- lands, and comes out from under it
    for i = #g.parked, 1, -1 do
        local glyph, id = M.glyph(all, parked[i].app_id)
        add(g.parked[i], glyph, nil, { window = parked[i].id }, "parked" .. i,
            { id = id, wait = M.wait(rim - #g.parked + i, rim) })
    end
    if back then foot(back.cap, "\u{F004D}", "Back", hub.msg, "back")
    elseif hub then
        add(g.hub, hub.icon, hub.label, hub.msg, "hub", { n = #tiles + 1, wait = M.wait(#g.apps + 1, rim) })
    end
    for i = #g.apps, 1, -1 do
        local t, tl = g.apps[i], tiles[i]
        add(t, tl.icon, tl.label, tl.msg, "app" .. i,
            { selected = tl.selected, menu = tl.menu, id = tl.id, n = i, wait = M.wait(i, rim) })
    end
    if arrows and #token.centre > 1 then
        for _, a in ipairs({ { "prev", "\u{F004D}", -1 }, { "next", "\u{F0054}", 1 } }) do
            foot({ rp = arrows.rp, chord = arrows.chord, half = arrows.half, side = a[1] }, a[2], nil, { step = a[3] }, a[1])
        end
    end
    -- logos first seen here (a search result): made now, shown from the next redraw
    if token.pending and #token.pending > 0 then
        run_renders(token.pending)
        token.pending = {}
    end
    -- one mouse area over everything: a move says where the pointer is (a finger's
    -- first touch counts), update() works out the button
    local over = token.hot and token.hot ~= "outside" and token.hot ~= "disc"
    local shapes = {}
    for _, t in ipairs(targets) do
        if t.points then shapes[#shapes + 1] = { x = t.x, y = t.y, points = t.points } end
    end
    local scene = W.stack({ children = layers })
    -- Snowcap only turns things into place: a sliver of a turn about a point far below
    -- (or above, to come from the left) is a slide
    local function slide(child, key, seconds, dx, ease_in, fade_in)
        local far = 1e5
        return W.animate({ child = child, key = key, duration_ms = seconds * 1000, ease_in = ease_in,
            turn_degrees = math.deg(math.abs(dx) / far), center_x = token.w / 2,
            center_y = token.h / 2 + (dx < 0 and -far or far), rotate = false, fade = fade_in })
    end
    -- only while opening's own motion runs: More or a section has a new key
    if token.motion and token.motion == token.opening then
        scene = slide(scene, token.opening, M.RISE.seconds, M.RISE.from * g.radius, M.SPIN.ease_in, true)
    end
    if token.leaving then
        local left = token.w
        for _, t in ipairs(targets) do
            for i = 1, #(t.points or {}), 2 do left = math.min(left, (t.x or 0) + t.points[i]) end
        end
        local dx = token.w - math.max(0, left) + glow_for(g.radius)
        -- a motion ends where the layout puts things, and what's laid out past the screen
        -- isn't drawn. So one holds it all off screen (a minute long, it has hardly
        -- begun) and another starts by cancelling that, then lets go
        scene = slide(scene, token.leaving, M.SET.seconds, -dx, M.SET.ease_in)
        scene = slide(scene, token.leaving, 60, dx, 4)
        -- clicks go to what's underneath
        return W.input_region({ add = false, width = W.length.Fixed(token.w), height = W.length.Fixed(token.h), child = scene })
    end
    return W.mouse_area({ move_shapes = shapes, on_move = function(p) return { at = p } end, on_exit = { gone = true },
        on_press = { press = true }, on_release = { release = true },
        interaction = over and W.mouse.interaction.POINTER or nil, child = scene })
end

M.view = view

local leaving -- the launcher on its way out
local function drop()
    local o = leaving
    leaving = nil
    if o then pcall(o.handle.close, o.handle) end
end

-- Slides it out; `now` for when the screen is about to change under it.
function M.close(now)
    local o = M.open
    M.open = nil
    if now or (o and o.handle) then drop() end
    if not (o and o.handle) then return end
    leaving = o
    if now or not require("snowcap.widget").animate then return drop() end
    local ok, err = pcall(function()
        local clock = require("cqueues").monotime()
        o.leaving = math.floor(clock * 1e6)
        o.hot, o.down = nil, nil
        -- Snowcap forgets a motion after a minute and would play it again
        if o.motion and clock - o.motion / 1e6 > 2 then o.motion = nil end
        require("pinnacle.grpc.client").client.loop:wrap(function()
            require("cqueues").sleep(M.SET.seconds + 0.1)
            if leaving == o then drop() end
        end)
        -- the keyboard goes back to the windows at once
        o.handle:update({ keyboard_interactivity = require("snowcap.layer").keyboard_interactivity.NONE })
        o.handle:send_message({ redraw = true })
    end)
    if not ok then print("horizon close: " .. tostring(err)); if leaving == o then drop() end end
end

local launches_n = 0
local function launch(app)
    M.close()
    local ok, err = pcall(require("launches").bump, app.id)
    if not ok then print("horizon launches: " .. tostring(err)) end
    launches_n = launches_n + 1
    require("pinnacle.process").spawn(require("apps").launch_argv(app.id, app.command,
        os.time() .. "-" .. launches_n))
    local shared = require("apps").raises(app.id)
    if shared then
        local rok, rerr = pcall(require("binds").to_window, shared)
        if not rok then print("horizon raise: " .. tostring(rerr)) end
    end
end

local function redraw(o)
    if o.handle then o.handle:send_message({ redraw = true }) end
end

-- Turn the rings into place (M.SPIN), a frame at a time; a newer spin takes over.
-- Frames follow the clock, so a slow redraw skips ahead rather than drags.
local function spin(o)
    o.spins = (o.spins or 0) + 1
    local mine = o.spins
    if require("snowcap.widget").animate then
        -- Snowcap draws the frames; a key it hasn't seen starts it over
        o.motion = math.floor(require("cqueues").monotime() * 1e6)
        redraw(o)
        return
    end
    o.spin = 0
    if not o.handle then return end -- the first frame is drawn when the layer is placed
    local cqueues = require("cqueues")
    require("pinnacle.grpc.client").client.loop:wrap(function()
        local ok, err = pcall(function()
            local start = cqueues.monotime()
            while true do
                cqueues.sleep(1 / M.SPIN.fps)
                if M.open ~= o or o.spins ~= mine then return end
                local t = (cqueues.monotime() - start) / M.SPIN.seconds
                o.spin = t < 1 and t or nil
                redraw(o)
                if not o.spin then return end
            end
        end)
        if not ok then o.spin = nil; print("horizon spin: " .. tostring(err)) end
    end)
end

local function expand()
    local o = M.open
    if not o or o.full then return end
    o.full = true
    o.full_image = o.full_image or picture(o.palette, o.full_radius, true, o.day, o.night, o.k)
    spin(o)
    redraw(o)
end

-- a section's apps on the plain disc, or back to the sections
local function section(o, i)
    o.section = i
    if i and not o.full_image then o.full_image = picture(o.palette, o.full_radius, true, o.day, o.night, o.k) end
    spin(o)
    redraw(o)
end

local HALO_MAX = { role = 4, kind = 3 }

-- What the typed name is near: other installed apps of its role, then its kind,
-- then a chip for its section. An app that isn't installed still has neighbours;
-- `missing` says so, and nothing is ringed.
local function halo(o)
    o.halo, o.missing, o.suggest = nil, nil, false
    local categories = require("categories")
    local cats = categories.load()
    local best = o.matches[1]
    local id
    if best then id = cats.where[best.id] and best.id
    else id = categories.known(cats, o.query) end
    if not id then return end
    local have, byid = {}, {}
    for _, a in ipairs(o.index) do have[a.id] = true; byid[a.id] = a end
    for _, a in ipairs(o.matches) do have[a.id] = nil end
    local tiers = categories.tiers(cats, id, have, o.counts)
    local h = { role = {}, kind = {} }
    for _, name in ipairs({ "role", "kind" }) do
        for i = 1, math.min(#tiers[name], HALO_MAX[name]) do h[name][i] = byid[tiers[name][i]] end
    end
    local at = cats.where[id]
    for i, sec in ipairs(o.sections) do
        if sec.name == at.section then h.chip = { index = i, name = sec.name, icon = sec.icon, id = sec.logo and "icon:" .. sec.logo } end
    end
    o.halo = h
    if not best then
        -- the word of the id the query is (google-chrome, "chro" -> Chrome), not the id
        local short = (id:match("([^%.]+)$") or id):lower()
        local name = short
        for word in short:gmatch("%w+") do
            if word:sub(1, #o.query:lower()) == o.query:lower() then name = word; break end
        end
        o.missing = name:sub(1, 1):upper() .. name:sub(2) .. " isn't installed here"
        -- nothing matched, so the nearest neighbours are the answer: into the circle,
        -- unringed (Enter doesn't launch a guess), the arcs behind them moving up
        if #h.role > 0 then
            o.matches, o.suggest = h.role, true
            h.role, h.kind = h.kind, {}
        elseif #h.kind > 0 then
            o.matches, o.suggest = h.kind, true
            h.kind = {}
        end
    end
end

-- An app with variants (apps.yaml _variants) opens a small menu of them, its own
-- plain launch first, instead of launching.
local function close_group(o)
    if not o.group then return end
    o.group, o.full = nil, o.group_full
    spin(o)
    redraw(o)
end

local function activate(o, app)
    local ids = o.variants[app.id]
    local apps = {}
    for _, vid in ipairs(ids or {}) do
        local v = o.byid[vid]
        if v then apps[#apps + 1] = { id = v.id, command = v.command, icon = app.icon,
            label = v.label:match("%s—%s+(.+)$") or v.label } end
    end
    if #apps == 0 then return launch(app) end
    table.insert(apps, 1, { id = app.id, command = app.command, icon = app.icon, label = app.label })
    o.group, o.group_full, o.full = { app = app, apps = apps }, o.full, true
    o.full_image = o.full_image or picture(o.palette, o.full_radius, true, o.day, o.night, o.k)
    spin(o)
    redraw(o)
end

-- The query is never drawn: the disc turns into the matches as letters arrive.
local function find(o)
    if o.query == "" then
        if o.matches then spin(o) end
        o.matches, o.halo, o.missing, o.suggest = nil, nil, nil, false
        o.full = o.was_full
    else
        if o.matches == nil then o.was_full = o.full; spin(o) end
        o.matches = require("search").rank(o.query, o.index, o.counts)
        o.full = true
        o.section = nil
        o.full_image = o.full_image or picture(o.palette, o.full_radius, true, o.day, o.night, o.k)
        local ok, err = pcall(halo, o)
        if not ok then o.halo = nil; print("horizon halo: " .. tostring(err)) end
    end
    redraw(o)
end

local ESCAPE, RETURN, KP_ENTER, BACKSPACE = 0xff1b, 0xff0d, 0xff8d, 0xff08

local function typed(o, key)
    if o.group then
        if key == ESCAPE or key == BACKSPACE then return close_group(o) end
        close_group(o) -- typing on goes back to the search
    end
    if key == ESCAPE then
        if o.query ~= "" then o.query = ""; return find(o) end
        return M.close()
    elseif key == RETURN or key == KP_ENTER then
        local top = o.matches and o.matches[1]
        if top and not o.suggest then activate(o, top) end
    elseif key == BACKSPACE then
        if o.query ~= "" then o.query = o.query:sub(1, -2); find(o) end
    elseif key >= 0x20 and key < 0x7f then
        -- the Mod+Space that opened Horizon can leave a space behind
        if key == 0x20 and o.query == "" then return end
        if key == 0x2f and o.query == "" and require("account").can("news") then -- "/"
            M.close()
            return require("centre").search()
        end
        o.query = o.query .. string.char(key)
        find(o)
    end
end

local function open(output)
    drop()
    pcall(M.fetch_spots) -- today's sun, for the next open if it isn't here yet
    local theme = require("rail.theme")
    local size = output:logical_size()
    if not size then return end
    pcall(require("rail.popover").close)
    pcall(require("panel").close)

    local palette = theme.load_palette()
    local zoom_ok, zoom = pcall(function() return require("tablet").zoom(output) end)
    local token = { output = output.name, k = output:scale() or 1, zoom = zoom_ok and zoom or 1, w = size.width - theme.sizes.width, h = size.height,
        palette = palette, colors = theme.colors(palette), day = is_day(), night = M.night(os.time()),
        parked = require("tablet").parked() }
    token.half, token.sections = require("apps").resolve()
    token.query = ""
    -- any window on what this output shows: the halo needs to stand out from it
    local seen, busy = pcall(function()
        for _, tag in ipairs(output:active_tags()) do
            if #tag:windows() > 0 then return true end
        end
        return false
    end)
    token.busy = seen and busy
    token.counts = require("launches").load()
    do
        -- sections first: a tile shows an app's own name, the half sun's role names only find it
        local favourites = {}
        for _, s in ipairs(token.sections) do
            for _, a in ipairs(s.apps) do favourites[#favourites + 1] = a end
        end
        for _, a in ipairs(token.half) do favourites[#favourites + 1] = a end
        token.variants = require("categories").load().variants
        local ok2, index = pcall(require("search").index, favourites, token.variants)
        token.index = ok2 and index or favourites
        token.byid = {}
        for _, a in ipairs(token.index) do token.byid[a.id] = a end
        if not ok2 then print("horizon search: " .. tostring(index)) end
    end
    local ok, list = pcall(function() return require("centre").list(require("look").get("centre")) end)
    if ok and #list > 0 then token.centre, token.pick = list, math.random(#list)
    elseif not ok then print("horizon centre: " .. tostring(list)) end
    token.pill = function(size)
        local path, render = M.pill(palette, size, token.k)
        if not render then return path end
    end
    token.pending = {}
    local started = {}
    -- a picture that isn't drawn yet is queued once and shows from the next redraw
    local function ready(path, render, box)
        if render then
            if not started[path] then started[path] = true; token.pending[#token.pending + 1] = render end
            return nil, box
        end
        return path, box
    end
    -- a picture once it's there is remembered, so a frame of the spin doesn't ask
    -- the disk again for every button in every state
    local known = {}
    local function memo(key, make)
        local hit = known[key]
        if hit then return hit[1], hit[2] end
        local path, box = ready(make())
        if path then known[key] = { path, box } end
        return path, box
    end
    token.segment = function(band, seg, radius, selected, state, n)
        return memo(table.concat({ "s", band.ri, band.ro, seg.a0, seg.a1, radius, tostring(selected), tostring(state), tostring(n) }, "/"),
            function() return M.segment(palette, band, seg, radius, selected, token.k, state, n) end)
    end
    local inks = {}
    token.ink = function(n, state, least)
        local key = tostring(n) .. "/" .. tostring(state) .. "/" .. least
        inks[key] = inks[key] or require("rail.theme").rgba(M.ink(palette, n, state, least))
        return inks[key]
    end
    token.cap = function(g, c, state)
        return memo(table.concat({ "c", c.rp, c.chord, tostring(c.half), tostring(c.side), g.radius, tostring(state) }, "/"),
            function() return M.cap(palette, c, g.radius, token.k, state) end)
    end
    token.logo = function(id) return require("logos").get(id, token.pending) end
    token.radius = M.geometry(token.w, token.h, false, 0, 0, nil, token.zoom).radius
    token.full_radius = M.full_radius(token.radius)
    token.half_image = picture(palette, token.radius, false, token.day, token.night, token.k)
    -- the full disc a tap may ask for next, so view() can have it loaded
    token.full_image = picture(palette, token.full_radius, true, token.day, token.night, token.k)
    M.open = token
    spin(token)
    token.opening = token.motion

    local program = {}
    function program:update(msg)
        if type(msg) ~= "table" or M.open ~= token then return end
        -- the pointer: over a button lights it, a press pushes it in, and letting go
        -- over the same button is the click (drag off to cancel)
        local function under()
            local t = token.at and M.target(token.targets or {}, token.at.x or 0, token.at.y or 0)
            return t and t.key, t
        end
        if msg.at then
            token.at = msg.at
            token.hot = under()
            if token.hot ~= token.down then token.down = nil end
            return
        end
        if msg.gone then token.hot, token.down = nil, nil; return end
        if msg.press then
            token.hot = under()
            token.down = token.hot
            return
        end
        if msg.release then
            local key, t = under()
            local mine = key and token.down == key
            token.down = nil
            if not mine then return end
            msg = t.msg
            -- an arrow stays where it is, lit for the next click
            if not msg.step then token.hot = nil end
        end
        local ok, err = pcall(function()
            if msg.close then M.close()
            elseif msg.more then expand()
            elseif msg.section then
                -- from the search halo's chip: leave the search, open that section
                if token.query ~= "" then
                    token.query = ""
                    token.matches, token.halo, token.missing, token.suggest = nil, nil, nil, false
                end
                token.full = true
                section(token, msg.section)
            elseif msg.halo then
                local app = token.halo and token.halo[msg.halo[1]][msg.halo[2]]
                if app then activate(token, app) end
            elseif msg.back then
                if token.group then close_group(token)
                elseif token.matches then token.query = ""; find(token) else section(token, nil) end
            elseif msg.app then
                local s = token.section and token.sections[token.section]
                if token.group then launch(token.group.apps[msg.app]) -- the menu's own tiles launch
                else activate(token, (token.matches or (s and s.apps) or token.half)[msg.app]) end
            elseif msg.window then M.close(); require("tablet").show(msg.window)
            elseif msg.step and token.centre then
                token.pick = (token.pick - 1 + msg.step) % #token.centre + 1
                redraw(token)
            elseif msg.read then
                local item = token.centre and token.centre[token.pick]
                if item and item.link then
                    M.close()
                    require("pinnacle.process").spawn({ "xdg-open", item.link })
                end
            end
        end)
        if not ok then print("horizon click: " .. tostring(err)) end
    end
    function program:view()
        local ok, def = pcall(view, token)
        if ok then return def end
        print("horizon view: " .. tostring(def))
        return require("rail.view").broken(require("snowcap.widget"), token.colors, theme.sizes)
    end

    local Layer = require("snowcap.layer")
    require("place")({
        program = program,
        output = output.name,
        exclusive_zone = "respect",
        keyboard_interactivity = Layer.keyboard_interactivity.EXCLUSIVE,
        layer = Layer.zlayer.OVERLAY,
    }, function(handle)
        if M.open ~= token then
            if handle then handle:close() end
            return
        end
        if not handle then M.open = nil; return end
        token.handle = handle
        if not token.motion then spin(token) end
        handle:on_key_press(function(_, key)
            if M.open ~= token then return end
            local ok3, err3 = pcall(typed, token, key)
            if not ok3 then print("horizon key: " .. tostring(err3)) end
        end)
    end)
end

-- render the sun, tonight's moon, tomorrow's and the pills ahead of the first tap
function M.setup(palette)
    local all, night = {}, M.night(os.time())
    local function add(_, render) all[#all + 1] = render end
    -- the radius each output draws at: the pills first (quick, wanted whatever the disc
    -- shows), then the disc; asking for the half renders the full disc too
    -- one per radius and scale the outputs draw at
    local screens, seen = {}, {}
    pcall(function()
        for _, o in ipairs(require("pinnacle.output").get_all_enabled()) do
            local size, now = o:logical_size(), o:scale() or 1
            if size then
                local looks = { { k = now, zoom = 1 } }
                pcall(function() looks = require("tablet").looks(o) end)
                for _, look in ipairs(looks) do
                    local lw, lh = math.floor(size.width * now / look.k), math.floor(size.height * now / look.k)
                    local w = lw - require("rail.theme").sizes.width
                    local r = M.radius(w, lh, look.zoom)
                    if not seen[r .. "/" .. look.k] then
                        seen[r .. "/" .. look.k] = true
                        screens[#screens + 1] = { w = w, h = lh, zoom = look.zoom, r = r, k = look.k }
                    end
                end
            end
        end
    end)
    if #screens == 0 then screens[1] = { r = BASE, k = 1 } end
    for _, s in ipairs(screens) do
        for _, rr in ipairs({ s.r, M.full_radius(s.r) }) do
            add(M.pill(palette, tile_for(rr), s.k))
        end
        add(disc(palette, s.r, false, true, night, nil, s.k))
        add(disc(palette, s.r, false, false, night, nil, s.k))
        add(disc(palette, s.r, false, false, (night + 1) % NIGHTS, nil, s.k))
        -- a new day's first tap has no spots drawn yet: the plain sun stands in
        if M.spots() then add(disc(palette, s.r, false, true, night, true, s.k)) end
    end
    pcall(function()
        if require("look").get("centre") == "news" then require("centre").refresh_news() end
    end)
    pcall(M.fetch_spots)
    local half, sections = require("apps").resolve()
    -- the half's segments and the section ring's
    for _, s in ipairs(screens) do
        if s.w then
            for _, g in ipairs({ M.geometry(s.w, s.h, false, HALF_APPS, PARKED, nil, s.zoom),
                M.geometry(s.w, s.h, true, #sections, 0, nil, s.zoom) }) do
                for i, t in ipairs({ g.hub, table.unpack(g.apps) }) do
                    local n = i == 1 and #g.apps + 1 or i - 1
                    if t.seg then add(M.segment(palette, g.band, t.seg, g.radius, nil, s.k, nil, n)) end
                end
                for _, t in ipairs(g.parked) do add(M.segment(palette, g.band, t.seg, g.radius, nil, s.k)) end
            end
        end
    end
    -- the dial's logos and its menus', before the slow full discs
    pcall(function()
        local logos = require("logos")
        for _, a in ipairs(half) do logos.get(a.id, all) end
        for _, sec in ipairs(sections) do
            if sec.logo then logos.get("icon:" .. sec.logo, all) end
            for _, a in ipairs(sec.apps) do logos.get(a.id, all) end
        end
        for _, ids in pairs(require("categories").load().variants) do
            for _, id in ipairs(ids) do logos.get(id, all) end
        end
    end)
    -- so the first letter typed finds apps at once
    local warm = pcall(function()
        local favourites = {}
        for _, s in ipairs(sections) do
            for _, a in ipairs(s.apps) do favourites[#favourites + 1] = a end
        end
        for _, a in ipairs(half) do favourites[#favourites + 1] = a end
        require("search").index(favourites, require("categories").load().variants)
    end)
    if not warm then print("horizon search: index failed") end
    for _, s in ipairs(screens) do
        local fr = M.full_radius(s.r)
        for _, n in ipairs({ night, (night + 1) % NIGHTS }) do
            add(disc(palette, fr, true, false, n, nil, s.k))
        end
        add(disc(palette, fr, true, true, night, nil, s.k))
        if M.spots() then add(disc(palette, fr, true, true, night, true, s.k)) end
    end
    run_renders(all)
end

-- the clock; an error must not escape into the rail's update
function M.toggle(output)
    local ok, err = pcall(function()
        if M.open then M.close() else open(output) end
    end)
    if not ok then print("horizon: " .. tostring(err)) end
end

-- A swipe in from the right edge: true if Horizon took it.
function M.pull()
    if not M.open then return false end
    local ok, err = pcall(expand)
    if not ok then print("horizon pull: " .. tostring(err)) end
    return true
end

return M
