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
-- degrees short (counter-clockwise, below on the half) and eases out over SECONDS,
-- fading in as it comes. The search halo turns the other way, a gear on the rim.
M.SPIN = { seconds = 0.5, sweep = 75, fps = 50 }
function M.ease(t) return 1 - (1 - t) ^ 3 end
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
        for i = 1, parked do g.parked[i] = tile(rho, 205 + (i - 1) * 19, TILE - scaled(14, r), 19) end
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
local RECIPE = "21" -- bump when the drawing changes, or cached pictures stay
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
-- the command that renders it (seconds: too slow to wait for on a tap). With
-- slices, the full disc carries that many spokes at its rim between sections.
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
function disc(palette, radius, full, day, night, slices, plain, k)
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
    local path = name(full and (slices and "full" .. slices or "full") or "half")
    local f = io.open(path)
    if f then f:close(); return path end

    local r, c = math.floor(radius * k), math.floor((radius + glow_for(radius)) * k)
    local d = 2 * r
    -- a temp file per shell: a tap can start the render setup is already doing
    local function into(file) return string.format("-depth 8 png:'%s'.$$ && mv '%s'.$$ '%s'", file, file, file) end
    -- the half is cut from the full disc
    if not full then
        local whole, render = disc(palette, radius, true, day, night, nil, plain, k)
        local crop = string.format("magick '%s' -crop %dx%d+0+0 +repage %s", whole, c, 2 * c, into(path))
        return path, render and render .. " && " .. crop or crop
    end
    local ri = math.floor(M.track(radius) * k)
    local rp = math.floor(ri * M.PLATE)
    local line = math.max(1, math.floor(2 * k + 0.5))
    local fade = math.floor(glow_for(radius) * k / 2)
    local ticks = {}
    for i = 0, 59 do
        local a, long = math.rad(i * 6), i % 5 == 0
        local f1, f2 = long and 0.93 or 0.945, long and 0.985 or 0.97
        ticks[#ticks + 1] = string.format("line %d,%d %d,%d", math.floor(r + f1 * ri * math.cos(a)),
            math.floor(r - f1 * ri * math.sin(a)), math.floor(r + f2 * ri * math.cos(a)), math.floor(r - f2 * ri * math.sin(a)))
    end
    local spokes = {}
    for i = 0, (slices or 0) - 1 do
        local a = math.rad(90 + 180 / slices + i * 360 / slices)
        local function at(t) return math.floor(r + t * r * math.cos(a)), math.floor(r - t * r * math.sin(a)) end
        local x1, y1 = at(ri / r)
        local x2, y2 = at(0.97)
        spokes[#spokes + 1] = string.format("line %d,%d %d,%d", x1, y1, x2, y2)
    end
    local cmd = {
        string.format("magick -size %dx%d xc:none -fill '%s' -draw 'circle %d,%d %d,0'", d, d, bar, r, r, r),
        day and M.sun_print(spots, rp, d, ink) or "",
        not day and M.moon_print(night, rp, d, ink) or "",
        -- the ring the buttons sit in is a groove: shade inside its walls and along
        -- the spokes, so the buttons read as tiles sliding round in it; the plate
        -- casts a little shade onto the tick ring
        string.format(" \\( -size %dx%d xc:black -fill white -draw 'circle %d,%d %d,0' -fill black"
            .. " -draw 'circle %d,%d %d,%d' %s -write mpr:band -negate -blur 0x%d mpr:band -compose multiply -composite"
            .. " -evaluate multiply 0.75 \\( -size %dx%d xc:'%s' \\) +swap -alpha off -compose copy_opacity -composite \\)"
            .. " -compose over -composite", d, d, r, r, r, r, r, r, r - ri,
            #spokes > 0 and string.format("-stroke black -strokewidth %d -draw '%s' +stroke", line,
                table.concat(spokes, " ")) or "",
            math.max(2, math.floor(7 * k)), d, d, colour(palette, "NIGHT")),
        string.format(" \\( -size %dx%d xc:black -fill white -draw 'circle %d,%d %d,%d' -fill black"
            .. " -draw 'circle %d,%d %d,%d' -write mpr:ticks -negate -blur 0x%d mpr:ticks -compose multiply -composite"
            .. " -evaluate multiply 0.6 \\( -size %dx%d xc:'%s' \\) +swap -alpha off -compose copy_opacity -composite \\)"
            .. " -compose over -composite", d, d, r, r, r, r - ri, r, r, r, r - rp, math.max(2, math.floor(4 * k)), d, d,
            colour(palette, "NIGHT")),
        string.format("-fill none -stroke '%s' -strokewidth %d -draw 'circle %d,%d %d,%d' -draw 'circle %d,%d %d,%d'"
            .. " -draw '%s'", ink, line, r, r, r, r - rp, r, r, r, r - ri, table.concat(ticks, " ")),
        #spokes > 0 and string.format("-strokewidth %d -draw '%s'", line, table.concat(spokes, " ")) or "",
        "+stroke " .. string.format("-background none -gravity center -extent %dx%d", 2 * c, 2 * c),
        -- the rim: the same line as the rings inside, and the disc's colour
        -- running a little past it, quickly gone into whatever is behind
        string.format("\\( -size %dx%d xc:none -fill '%s99' -draw 'circle %d,%d %d,%d' -channel RGBA -blur 0x%d +channel \\)"
            .. " +swap -composite -fill none -stroke '%s' -strokewidth %d -draw 'circle %d,%d %d,%d' +stroke",
            2 * c, 2 * c, bar, c, c, c, c - r - fade, math.max(1, fade // 2), ink, line, c, c, c,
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
    local fill = M.button_colours(palette)
    local path = string.format("%s/pill2-%s-%d-%s.png", cache_dir(), scale_tag(k), size, fill:sub(2))
    local f = io.open(path)
    if f then f:close(); return path end
    local r, c = math.floor(size * k / 2), math.floor((size / 2 + PAD) * k)
    local edge = math.max(1, math.floor(1.5 * k + 0.5))
    return path, string.format("mkdir -p '%s' && magick -size %dx%d xc:none -fill '%s' -stroke '%s38' -strokewidth %d"
        .. " -draw 'circle %d,%d %d,%d' -depth 8 png:'%s'.$$ && mv '%s'.$$ '%s'", cache_dir(), 2 * c, 2 * c, fill,
        colour(palette, "LIGHT"), edge, c, c, c, c - r + edge // 2, path, path, path)
end

-- A rim segment: the track's band between its two angles, cut back by GAP all
-- round so neighbours stand apart, its corners rounded by CORNER (both scale with
-- the disc). Angles are degrees from east, counter-clockwise, as in geometry.
local SEGMENT = "4" -- bump when the drawing changes
local function seg_metrics(radius) return scaled(3, radius), scaled(10, radius) end
-- room round a button's picture for the shadow it casts on the disc
local function shadow_room(radius) return scaled(6, radius) end

-- Pure: a segment's box (logical, from the disc's centre) and, at k pixels a unit,
-- the paths that draw it: `shape` is its outline inset by the corner radius, to be
-- stroked that wide again with round joins; `outer` and `inner` are its two arcs.
function M.segment_shape(band, seg, radius, k)
    local gap, c = seg_metrics(radius)
    local ri, ro = band.ri + gap, band.ro - gap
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
    local m = shadow_room(radius) + 1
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
    local inner = string.format("M %s A %.1f,%.1f 0 %d,1 %s", p(Ri, i1), Ri * k, Ri * k, large, p(Ri, i0))
    return box, { outer = outer, inner = inner, stroke = 2 * c * k, width = (ro - ri) * k,
        shape = string.format("%s L %s A %.1f,%.1f 0 %d,1 %s Z", outer, p(Ri, i1), Ri * k, Ri * k, large, p(Ri, i0)) }
end

-- Hit boxes (Snowcap's buttons are boxes) are strips HIT px tall, one under the
-- next with no seam, each as wide as the shape is along it: every pixel of a
-- button presses it, short of a sliver at a slanted edge. A strip within SLACK px
-- of the first row of the one above it at both ends is merged into it (narrowed to fit), so a
-- ring takes tens of boxes, not hundreds. (Strips run whichever way needs fewer.)
M.HIT = 6
M.SLACK = 2

-- Pure: boxes { x, y, w, h } tiling where inside(x, y) holds, within x0..x1, y0..y1.
-- A column of a strip counts only if all four of its corners are inside.
local function raster(inside, x0, y0, x1, y1)
    local out, above = {}, {}
    for y = y0, y1 - 1, M.HIT do
        local h = math.min(M.HIT, y1 - y)
        local here, start = {}, nil
        local function ok(x) return inside(x, y) and inside(x, y + h) end
        local prev = ok(x0)
        for x = x0, x1 do
            local next_ = x < x1 and ok(x + 1)
            local fits = x < x1 and prev and next_
            if fits and not start then start = x end
            if not fits and start then
                local box
                for _, b in ipairs(above) do
                    if b.y + b.h == y and math.abs(b.x0 - start) <= M.SLACK and math.abs(b.x1 - x) <= M.SLACK then
                        box = b
                        break
                    end
                end
                if box then
                    local r = math.min(box.x + box.w, x)
                    box.x = math.max(box.x, start)
                    box.w, box.h = r - box.x, box.h + h
                else
                    box = { x = start, y = y, w = x - start, h = h, x0 = start, x1 = x }
                    out[#out + 1] = box
                end
                here[#here + 1] = box
                start = nil
            end
            prev = next_
        end
        above = here
    end
    for _, b in ipairs(out) do b.x0, b.x1 = nil, nil end
    return out
end

local hit_cache = {}

-- Pure: the boxes that together are a segment's button, inside its tile (the band
-- between its angles, GAP in from every side).
function M.segment_hits(band, seg, radius)
    local key = table.concat({ "seg", band.ri, band.ro, seg.a0, seg.a1, radius }, ",")
    if hit_cache[key] then return hit_cache[key] end
    local gap = seg_metrics(radius)
    local ri, ro = band.ri + gap, band.ro - gap
    local a0, a1 = math.rad(seg.a0), math.rad(seg.a1)
    local function inside(x, y)
        local px, py = x, -y
        local R = math.sqrt(px * px + py * py)
        if R < ri or R > ro then return false end
        local a = a0 + (math.atan(py, px) - a0) % (2 * math.pi)
        if a > a1 then return false end
        return R * math.sin(math.min(a - a0, math.pi / 2)) >= gap and R * math.sin(math.min(a1 - a, math.pi / 2)) >= gap
    end
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    local n = math.max(2, math.ceil((seg.a1 - seg.a0) / 3))
    for i = 0, n do
        local a = a0 + (a1 - a0) * i / n
        for _, R in ipairs({ ri, ro }) do
            local x, y = R * math.cos(a), -R * math.sin(a)
            x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x), math.max(y1, y)
        end
    end
    x0, y0, x1, y1 = math.floor(x0), math.floor(y0), math.ceil(x1), math.ceil(y1)
    -- strips across, or (for a segment whose edges run across) strips down: fewer wins
    local across = raster(inside, x0, y0, x1, y1)
    local down = raster(function(u, v) return inside(v, u) end, y0, x0, y1, x1)
    local out = across
    if #down < #across then
        out = {}
        for i, b in ipairs(down) do out[i] = { x = b.y, y = b.x, w = b.h, h = b.w } end
    end
    hit_cache[key] = out
    return out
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

-- How a button looks under the pointer and under a press: lit, its sheen up and
-- its rim bright; pushed in, deeper, the shade on top and the sheen underneath.
M.STATES = { hover = true, down = true }
local function state_tag(state) return M.STATES[state] and "-" .. state or "" end

-- Every button is filled like a rail tag chip: an idle one is a workspace with
-- windows (chip), one under the pointer or pressed the selected workspace (accent);
-- what Enter launches is ringed in the accent. Pure: its colours.
function M.button_colours(palette, state)
    local chip, accent = colour(palette, "FADE"), colour(palette, require("rail.theme").accent_key())
    return M.STATES[state] and accent or chip, accent
end

-- Pure: of `choices` ({red, green, blue} colours), the one that reads best on
-- `bg`, by WCAG contrast ratio.
function M.readable(bg, choices)
    local function lum(c)
        local function ch(v) return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
        return 0.2126 * ch(c.red) + 0.7152 * ch(c.green) + 0.0722 * ch(c.blue)
    end
    local lb, best, most = lum(bg), nil, -1
    for _, c in ipairs(choices) do
        local l = lum(c)
        local ratio = (math.max(l, lb) + 0.05) / (math.min(l, lb) + 0.05)
        if ratio > most then best, most = c, ratio end
    end
    return best
end

-- The button in the shape `d` gives (see segment_shape), in `state`: nil, "hover"
-- or "down". A tile sitting in the ring: a soft shadow on the disc under it, a
-- faint light along its outer edge and shade along its inner one, and the rail's
-- popup edge round it. Pressed, it sits down: less shadow, the light and shade
-- swapped. Returns path, render (nil once it exists).
local function lens(palette, path, W, H, d, selected, state)
    local f = io.open(path)
    if f then f:close(); return path end
    local fill, accent = M.button_colours(palette, state)
    local light, night = colour(palette, "LIGHT"), colour(palette, "NIGHT")
    local k = d.k or 1
    local edge = math.max(1, math.floor(1.5 * k + 0.5))
    local down = state == "down"
    local room = (d.room or 4) * k
    local blur, drop = math.max(1, math.floor(room / 2)), math.floor(room / (down and 4 or 2.5))
    local sheen, shade = d.sheen, d.shade
    if down then sheen, shade = shade, sheen end
    local function mask(alpha, colour_, ...)
        return string.format("\\( mpr:lens -alpha extract %s -evaluate multiply %s"
            .. " \\( -size %dx%d xc:'%s' \\) +swap -alpha off -compose copy_opacity -composite \\) -compose over -composite",
            table.concat({ ... }, " "), alpha, W, H, colour_)
    end
    local function along(colour_, alpha, width, which)
        if not which then return "" end
        return string.format("\\( -size %dx%d xc:none -fill none -stroke '%s' -strokewidth %d -draw \"path '%s'\""
            .. " -channel A -evaluate multiply %s -blur 0x%d +channel mpr:lens -compose dst-in -composite \\)"
            .. " -compose over -composite", W, H, colour_, math.max(1, width), which, alpha, math.max(1, width // 2))
    end
    local w = d.width or 10 * k
    return path, table.concat({
        string.format("mkdir -p '%s' && magick", cache_dir()),
        string.format("\\( -size %dx%d xc:none -fill white -stroke white -strokewidth %.1f"
            .. " -draw \"stroke-linejoin round path '%s'\" -write mpr:lens +delete \\)", W, H, d.stroke, d.shape),
        string.format("-size %dx%d xc:none", W, H),
        mask(down and "0.35" or "0.6", night, string.format("-blur 0x%d -roll +0+%d", blur, drop)),
        string.format("\\( mpr:lens -fill '%s' -colorize 100 \\) -compose over -composite", fill),
        along(light, down and "0.10" or "0.18", math.floor(w * 0.22), sheen),
        along(night, down and "0.45" or "0.30", math.floor(w * 0.16), shade),
        mask("0.32", light, string.format("-morphology EdgeIn Disk:%d", edge)),
        selected and mask("1", accent, "-morphology EdgeIn Disk:3.5") or "",
        string.format("-depth 8 png:'%s'.$$ && mv '%s'.$$ '%s'", path, path, path),
    }, " ")
end

-- A segment's picture, drawn at k pixels a logical unit (the output's scale, so
-- it's shown pixel for pixel). Returns path, render (nil once it exists) and its box.
function M.segment(palette, band, seg, radius, selected, k, state)
    k = k or 1
    local box, d = M.segment_shape(band, seg, radius, k)
    if not d then return nil, nil, box end
    d.k, d.room = k, shadow_room(radius)
    d.sheen, d.shade = d.outer, d.inner
    local fill, accent = M.button_colours(palette, state)
    local path = string.format("%s/seg%s-%s-%d-%d-%d-%d-%d-%s-%s%s.png", cache_dir(), SEGMENT, scale_tag(k), radius,
        band.ri, band.ro, math.floor(seg.a0 * 10 + 0.5), math.floor(seg.a1 * 10 + 0.5), fill:sub(2), accent:sub(2),
        selected and "-on" or "")
    local _, render = lens(palette, path, math.floor(box.w * k + 0.5), math.floor(box.h * k + 0.5), d, selected, state)
    return path, render, box
end

-- The plate's foot is a button, or two: the slice of the plate below a straight
-- cut at `chord` under the centre (and, in the half, short of the screen edge),
-- its curve kept a hair in from the plate's rim, its corners rounded like a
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
    local gap, corner = seg_metrics(radius)
    gap = math.max(1, gap // 2)
    local R = c.rp - gap
    if c.chord >= R - 2 * corner then return nil end
    local hw = math.sqrt(R * R - c.chord * c.chord)
    local m = shadow_room(radius) + 1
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
    local shade = string.format("M %s %s", p(xr, low(xr)), arc)
    return box, { shape = shape, sheen = string.format("M %s L %s", p(xl, y0), p(xr, y0)),
        shade = shade, stroke = 2 * corner * k, width = (R - c.chord) * k * 0.6 }
end

function M.cap(palette, c, radius, k, state)
    k = k or 1
    local box, d = M.cap_shape(c, radius, k)
    if not d then return nil end
    d.k, d.room = k, shadow_room(radius)
    local fill = M.button_colours(palette, state)
    local path = string.format("%s/cap%s-%s-%d-%d-%d-%s%s-%s.png", cache_dir(), SEGMENT, scale_tag(k), radius, c.rp,
        c.chord, c.half and "half" or "full", c.side and "-" .. c.side or "", fill:sub(2))
    local _, render = lens(palette, path, math.floor(box.w * k + 0.5), math.floor(box.h * k + 0.5), d, nil, state)
    return path, render, box
end

-- Pure: the boxes that together are the foot's button: the plate below the cut,
-- a hair in from its rim (and in the half, left of the screen edge), its `side` if
-- it has one.
function M.cap_hits(c, radius)
    local key = table.concat({ "cap", c.rp, c.chord, tostring(c.half), tostring(c.side), radius }, ",")
    if hit_cache[key] then return hit_cache[key] end
    local gap = seg_metrics(radius)
    local R = c.rp - math.max(1, gap // 2)
    local from, to = cap_ends(c, radius)
    local function inside(x, y)
        return y >= c.chord and x * x + y * y <= R * R and not (c.half and x > 0)
            and x >= (from or x) and x <= (to or x)
    end
    local out = raster(inside, math.floor(-R), math.ceil(c.chord), c.half and 0 or math.ceil(R), math.ceil(R))
    hit_cache[key] = out
    return out
end

-- Pure: the middle of a foot button's area, where its arrow goes.
function M.cap_middle(c, radius)
    local sx, sy, area = 0, 0, 0
    for _, b in ipairs(M.cap_hits(c, radius)) do
        local a = b.w * b.h
        sx, sy, area = sx + a * (b.x + b.w / 2), sy + a * (b.y + b.h / 2), area + a
    end
    if area == 0 then return 0, c.chord end
    return sx / area, sy / area
end

-- Pure: the boxes that press the words: the plate above the foot's cut.
function M.story_hits(c, radius)
    local key = table.concat({ "story", c.rp, c.chord, tostring(c.half), radius }, ",")
    if hit_cache[key] then return hit_cache[key] end
    local function inside(x, y) return y <= c.chord and x * x + y * y <= c.rp * c.rp and not (c.half and x > 0) end
    local out = raster(inside, -c.rp, -c.rp, c.half and 0 or c.rp, c.chord)
    hit_cache[key] = out
    return out
end

local function run_renders(all)
    if #all > 0 then
        require("pinnacle.process").spawn({ "sh", "-c", "export MAGICK_THREAD_LIMIT=2; " .. table.concat(all, "; ") })
    end
end

-- Tonight's picture if it's ready. Otherwise start rendering it and show the last
-- one made, if any.
local function picture(palette, radius, full, day, night, slices, k)
    local path, render = disc(palette, radius, full, day, night, slices, nil, k)
    if not render then return path end
    require("pinnacle.process").spawn({ "sh", "-c", render })
    -- the sun without today's spots meanwhile
    if day then
        local old, missing = disc(palette, radius, full, day, night, slices, true, k)
        if not missing then return old end
    end
    for back = 1, day and 0 or NIGHTS - 1 do
        local old, missing = disc(palette, radius, full, day, (night - back) % NIGHTS, slices, nil, k)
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
                id = msg == "app" and a.id or nil }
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
    return tiles, false, nil, "slices_image", true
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
    for _, b in ipairs(M.story_hits(plan.foot.cap, g.radius)) do
        press(g.cx + b.x, g.cy + b.y, b.w, b.h, "story", item.link and { read = true } or { step = 1 })
    end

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
                style = { background_color = none, text_color = dim, border = { color = dim, width = 1,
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

-- The centre is padded to this many layers, so a story with more lines than the last
-- doesn't shift the arrows' hover areas (see slot) while they're being clicked.
local CENTRE_LAYERS = 64

local function view(token)
    local W = require("snowcap.widget")
    local C, S = token.colors, require("rail.theme").sizes
    local ui = require("ui")
    local tiles, with_parked, hub, image, quote = M.items(token)
    local parked = with_parked and token.parked or {}
    local g = M.geometry(token.w, token.h, token.full, #tiles, #parked, token.matches ~= nil and not token.group, token.zoom)
    local none = { red = 0, green = 0, blue = 0, alpha = 0 }
    local clear = { background_color = none, border = { width = 0 } }
    local blank = { active = clear, hovered = clear, pressed = clear }
    local layers = {}
    local function push(l) layers[#layers + 1] = l end

    local function at(x, y, child)
        return W.container({ width = W.length.Fixed(token.w), height = W.length.Fixed(token.h),
            padding = { left = x, top = y, right = 0, bottom = 0 }, child = child })
    end
    local function empty() return W.column({ children = {} }) end
    -- every slot pushes exactly one layer, a blank one when there's nothing to show,
    -- so the stack keeps its shape from frame to frame and iced keeps each hover
    -- area's state (a shifted stack re-enters them all)
    -- (the half's end segments reach a pixel or two past the screen edge: let them,
    -- or one would vanish; one turned further out waits behind the edge)
    local function slot(x, y, w, h, child)
        if child and x >= -2 and y >= -2 and x + w <= token.w + 2 and y + h <= token.h + 2 then push(at(math.max(0, x), math.max(0, y), child))
        else push(at(0, 0, empty())) end
    end
    local function fade(c, a) return { red = c.red, green = c.green, blue = c.blue, alpha = (c.alpha or 1) * a } end
    -- a button's words: the lines' colour at rest; lit, grey or black, whichever
    -- reads better on the accent
    local lit_ink = M.readable(C.accent, { C.text, { red = 0, green = 0, blue = 0, alpha = 1 } })
    local function words(st, picture) return (st and picture) and lit_ink or C.alert end

    -- the spin: how far the rings still have to turn, and how much of them shows
    local turn = token.spin and M.SPIN.sweep * (1 - M.ease(token.spin)) or 0
    local shown = token.spin and math.min(1, M.ease(math.min(1, token.spin * 1.6))) or 1
    -- (x, y) from the disc's centre, turned `deg` counter-clockwise round it
    local function orbit(x, y, deg)
        if deg == 0 then return x, y end
        local a = math.rad(deg)
        local c, s = math.cos(a), math.sin(a)
        return x * c + y * s, -x * s + y * c
    end

    -- under the pointer or a press: keyed by button, each of its areas its own id
    local function state(key)
        if not key then return nil end
        local over = token.hot and token.hot:match("^(.*)#") == key
        -- a touch presses with no pointer over it; a drag off lets the press go
        if token.down == key and (over or not (token.hot or token.left)) then return "down" end
        if over then return "hover" end
    end
    local parts = 0
    local function press(x, y, w, h, key, msg)
        parts = parts + 1
        local id = key .. "#" .. parts
        push(at(x, y, W.mouse_area({ on_enter = { hot = id }, on_exit = { cold = id }, on_press = { down = key },
            on_release = { up = key, act = msg }, interaction = W.mouse.interaction.POINTER,
            child = W.container({ width = W.length.Fixed(w), height = W.length.Fixed(h), child = empty() }) })))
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
    -- states queued so they're there when the pointer comes
    local function lit(get, st)
        local picture, box = get(st)
        if st and not picture then picture, box = get(nil) end
        for s in pairs(M.STATES) do if s ~= st then get(s) end end
        return picture, box
    end

    -- a ring button: its segment's picture (lit under the pointer, pushed in under a
    -- press) turned with the spin, its logo and label riding along upright, and the
    -- squares along the segment that press it. o: { band, radius, turn, opacity }
    local function segment(t, glyph, label, msg, key, o)
        local band, radius = o.band or g.band, o.radius or g.radius
        local st = state(key)
        local picture, box = lit(function(s) return token.segment(band, t.seg, radius, o.selected, s) end, st)
        local deg, opacity = o.turn or turn, (o.opacity or 1) * shown
        if picture then
            local x, y = orbit(box.x + box.w / 2, box.y + box.h / 2, deg)
            slot(math.floor(g.cx + x - box.w / 2 + 0.5), math.floor(g.cy + y - box.h / 2 + 0.5), box.w, box.h,
                W.Image({ handle = { path = picture }, width = W.length.Fixed(box.w), height = W.length.Fixed(box.h),
                    content_fit = W.image.content_fit.FILL, rotation_degrees = deg ~= 0 and CLOCKWISE * deg or nil,
                    opacity = opacity < 1 and opacity or nil }))
        else
            slot(-1, -1, 0, 0)
        end
        local ink = fade(words(st, picture), opacity)
        local function line(text, px, family)
            return W.text({ text = text, width = W.length.Fill, halign = W.alignment.CENTER,
                style = { color = ink, pixels = px, font = { family = W.font.family.Name(family) } } })
        end
        local k = t.size / 70
        local function px(n, least) return math.max(least or 0, math.floor(n * k + 0.5)) end
        -- the logo lifts a little under the pointer and sinks under a press
        local grow = st == "hover" and 1.1 or st == "down" and 0.92 or 1
        local rows = { mark(o.id, glyph, math.floor((label and px(24) or px(28)) * grow + 0.5), line, opacity) }
        if label then rows[2] = line(fit(label, t.size, px(10, 9)), px(10, 9), ui.SANS) end
        if o.menu then
            -- a quiet three dots: tapping this one opens a menu
            rows[#rows + 1] = W.text({ text = "\u{F01D8}", width = W.length.Fill, halign = W.alignment.CENTER,
                style = { color = fade(ink, 0.55), pixels = px(11, 9), font = { family = W.font.family.Name(ui.MONO) } } })
        end
        local x, y = orbit(t.x + t.size / 2 - g.cx, t.y + t.size / 2 - g.cy, deg)
        local top = px(label and (o.menu and 6 or 12) or 14) + (st == "down" and 1 or 0)
        slot(math.floor(g.cx + x - t.size / 2 + 0.5), math.floor(g.cy + y - t.size / 2 + 0.5), t.size, t.size,
            W.container({ width = W.length.Fixed(t.size), height = W.length.Fixed(t.size),
                padding = { top = top, left = 0, right = 0, bottom = 0 },
                child = W.column({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 2, children = rows }) }))
        for _, b in ipairs(M.segment_hits(band, t.seg, radius)) do press(g.cx + b.x, g.cy + b.y, b.w, b.h, key, msg) end
    end
    -- a round button, while there's no segment to draw (tests, or no theme yet)
    local function tile(t, glyph, label, msg, selected, id)
        local styles = ui.button_styles(C, S, C.light, C.chip)
        styles.hovered.background_color, styles.pressed.background_color = C.accent, C.accent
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
            padding = { top = 12, left = 0, right = 0, bottom = 0 }, on_press = msg, style = styles,
            child = W.column({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 2, children = rows }) })))
    end
    local function add(t, glyph, label, msg, key, o)
        if t.seg and token.segment then return segment(t, glyph, label, msg, key, o) end
        tile(t, glyph, label, msg, o.selected, o.id)
    end

    -- the plate's foot as a button (Back, or one of the centre's arrows, a `side` with
    -- no word): its picture, its mark and word, and rows that press it
    local function foot(c, glyph, word, msg, key)
        local st = state(key)
        local picture, box = lit(function(s) return token.cap(g, c, s) end, st)
        if picture then
            slot(g.cx + box.x, g.cy + box.y, box.w, box.h, W.Image({ handle = { path = picture },
                width = W.length.Fixed(box.w), height = W.length.Fixed(box.h), content_fit = W.image.content_fit.FILL }))
        else
            slot(-1, -1, 0, 0)
        end
        local ink = words(st, picture)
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
        for _, b in ipairs(M.cap_hits(c, g.radius)) do press(g.cx + b.x, g.cy + b.y, b.w, b.h, key, msg) end
    end

    push(W.button({ width = W.length.Fixed(token.w), height = W.length.Fixed(token.h), padding = { top = 0, left = 0, right = 0, bottom = 0 },
        on_press = { close = true }, style = blank, child = empty() }))
    local picture = token[image]
    if picture then
        -- the full disc turns with its ring (its spokes part the sections); the half
        -- is cut at the screen edge and only its ring turns
        local deg = g.full and turn or 0
        push(at(g.disc.x, g.disc.y, W.button({
            width = W.length.Fixed(g.disc.w), height = W.length.Fixed(g.disc.h),
            padding = { top = 0, left = 0, right = 0, bottom = 0 }, on_press = { nothing = true }, style = blank,
            child = W.Image({ handle = { path = picture }, width = W.length.Fill, height = W.length.Fill,
                content_fit = W.image.content_fit.FILL, rotation_degrees = deg ~= 0 and CLOCKWISE * deg or nil }) })))
    end
    local item = quote and token.centre and token.centre[token.pick]
    local arrows
    if item then
        local room = #layers + CENTRE_LAYERS
        arrows = centre_layers(W, ui, token, g, item, at, push, press, state)
        while #layers < room do push(at(0, 0, empty())) end
    end

    -- a section, a search or a menu: its name printed on the plate, Back its foot
    local back = g.full and hub and hub.msg.back and M.back_plan(g)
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

    for i, t in ipairs(g.apps) do
        local tl = tiles[i]
        add(t, tl.icon, tl.label, tl.msg, "app" .. i, { selected = tl.selected, menu = tl.menu, id = tl.id })
    end
    if token.matches and token.halo then
        local h = token.halo
        local place = M.halo_places(g, token.w, token.h,
            { role = #h.role, kind = #h.kind, chip = h.chip and 1 or 0 })
        -- rings of their own outside the disc, fainter ring by ring, turning the
        -- other way to the rim as they come
        local strength = { 1, 0.85, 0.7 }
        local function ring(t, glyph, label, msg, key, menu, id)
            add(t, glyph, label, msg, key, { band = t.band, radius = g.base, turn = -0.6 * turn,
                opacity = strength[t.arc], menu = menu, id = id })
        end
        for _, name in ipairs({ "role", "kind" }) do
            for i, t in ipairs(place[name] or {}) do
                local a = h[name][i]
                ring(t, a.icon, a.label, { halo = { name, i } }, "halo-" .. name .. i, has_menu(token, a), a.id)
            end
        end
        if place.chip then
            ring(place.chip, h.chip.icon or "\u{F0493}", h.chip.name, { section = h.chip.index }, "chip")
        end
    end
    local all = #g.parked > 0 and M.everything(token)
    for i, t in ipairs(g.parked) do
        local glyph, id = M.glyph(all, parked[i].app_id)
        add(t, glyph, nil, { window = parked[i].id }, "parked" .. i, { id = id })
    end
    if back then foot(back.cap, "\u{F004D}", "Back", hub.msg, "back")
    elseif hub then add(g.hub, hub.icon, hub.label, hub.msg, "hub", {}) end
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
    return W.stack({ children = layers })
end

M.view = view

function M.close()
    local o = M.open
    M.open = nil
    if o and o.handle then pcall(o.handle.close, o.handle) end
end

local launches_n = 0
local function launch(app)
    M.close()
    local ok, err = pcall(require("launches").bump, app.id)
    if not ok then print("horizon launches: " .. tostring(err)) end
    launches_n = launches_n + 1
    require("pinnacle.process").spawn(require("apps").launch_argv(app.id, app.command,
        os.time() .. "-" .. launches_n))
end

local function redraw(o)
    if o.handle then o.handle:send_message({ redraw = true }) end
end

-- Turn the rings into place (M.SPIN), a frame at a time; a newer spin takes over.
-- Frames follow the clock, so a slow redraw skips ahead rather than drags.
local function spin(o)
    o.spins = (o.spins or 0) + 1
    local mine = o.spins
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
    o.slices_image = picture(o.palette, o.full_radius, true, o.day, o.night, #o.sections, o.k)
    spin(o)
    redraw(o)
end

-- a section's apps on the plain disc, or back to the sections
local function section(o, i)
    o.section = i
    if i and not o.full_image then o.full_image = picture(o.palette, o.full_radius, true, o.day, o.night, nil, o.k) end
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
        if sec.name == at.section then h.chip = { index = i, name = sec.name, icon = sec.icon } end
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
    o.full_image = o.full_image or picture(o.palette, o.full_radius, true, o.day, o.night, nil, o.k)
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
        o.full_image = o.full_image or picture(o.palette, o.full_radius, true, o.day, o.night, nil, o.k)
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
    token.segment = function(band, seg, radius, selected, state)
        return memo(table.concat({ "s", band.ri, band.ro, seg.a0, seg.a1, radius, tostring(selected), tostring(state) }, "/"),
            function() return M.segment(palette, band, seg, radius, selected, token.k, state) end)
    end
    token.cap = function(g, c, state)
        return memo(table.concat({ "c", c.rp, c.chord, tostring(c.half), tostring(c.side), g.radius, tostring(state) }, "/"),
            function() return M.cap(palette, c, g.radius, token.k, state) end)
    end
    token.logo = function(id) return require("logos").get(id, token.pending) end
    token.radius = M.geometry(token.w, token.h, false, 0, 0, nil, token.zoom).radius
    token.full_radius = M.full_radius(token.radius)
    token.half_image = picture(palette, token.radius, false, token.day, token.night, nil, token.k)
    M.open = token
    spin(token)

    local program = {}
    function program:update(msg)
        if type(msg) ~= "table" or M.open ~= token then return end
        -- the pointer: over a button lights it, a press pushes it in, and letting go
        -- over the same button is the click (drag off to cancel)
        -- (a button's areas are its key and #n: going from one to the next of the
        -- same button keeps it pressed, whichever of exit and enter comes first)
        local function key(id) return id and id:match("^(.*)#") end
        if msg.hot then
            if token.down and token.down ~= key(msg.hot) then token.down = nil end
            token.hot, token.left = msg.hot, nil
            return
        end
        if msg.cold then
            if token.hot == msg.cold then token.hot, token.left = nil, msg.cold end
            return
        end
        if msg.down then token.down, token.left = msg.down, nil; return end
        if msg.up then
            local mine = token.down == msg.up
            token.down = nil
            if not mine then return end
            msg = msg.act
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
        spin(token)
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
            local size = o:logical_size()
            if size then
                local zoom = 1
                pcall(function() zoom = require("tablet").zoom(o) end)
                local w = size.width - require("rail.theme").sizes.width
                local r, k = M.radius(w, size.height, zoom), o:scale() or 1
                if not seen[r .. "/" .. k] then
                    seen[r .. "/" .. k] = true
                    screens[#screens + 1] = { w = w, h = size.height, zoom = zoom, r = r, k = k }
                end
            end
        end
    end)
    if #screens == 0 then screens[1] = { r = BASE, k = 1 } end
    for _, s in ipairs(screens) do
        for _, rr in ipairs({ s.r, M.full_radius(s.r) }) do
            add(M.pill(palette, tile_for(rr), s.k))
        end
        add(disc(palette, s.r, false, true, night, nil, nil, s.k))
        add(disc(palette, s.r, false, false, night, nil, nil, s.k))
        add(disc(palette, s.r, false, false, (night + 1) % NIGHTS, nil, nil, s.k))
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
                for _, t in ipairs({ g.hub, table.unpack(g.apps) }) do
                    if t.seg then add(M.segment(palette, g.band, t.seg, g.radius, nil, s.k)) end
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
            add(disc(palette, fr, true, false, n, #sections, nil, s.k))
        end
        add(disc(palette, fr, true, true, night, #sections, nil, s.k))
        -- the plain one a search, a section or a menu sits on
        add(disc(palette, fr, true, is_day(), night, nil, nil, s.k))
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
