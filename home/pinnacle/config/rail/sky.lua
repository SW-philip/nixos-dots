-- Weather popover mood: the sky family recolours the card's content box (the
-- tray under the tabs); the card around it stays the plain theme. Storm mixes the
-- box's colours; cloud, fog, rain and snow leave them alone and are drawn over
-- the box as a picture (weather_mood.overlay_png, rail/view.lua).
-- Pure, like rail/theme.lua: unit-tested by scripts/tests/test_pinnacle_rail.lua.
local M = {}

M.storm_dark = 0.30 -- a storm sky dims toward NIGHT so the flashes read

-- Card backgrounds a lightning flash lights up; text keeps its colour.
local LIT = { "rail", "well", "chip", "hairline" }

local function mix(a, b, t)
    -- non-colours (C.palette) ride along untouched
    if not (a and b) or a.red == nil or a.alpha == 0 then return a end
    return {
        red = a.red + (b.red - a.red) * t,
        green = a.green + (b.green - a.green) * t,
        blue = a.blue + (b.blue - a.blue) * t,
        alpha = a.alpha,
    }
end
M.mix = mix

-- "weather cloud cloud-heavy" → "cloud", "heavy". Any other frame → nil.
function M.read(frame)
    local c = type(frame) == "table" and frame.class or nil
    if type(c) == "table" then c = table.concat(c, " ") end
    if type(c) ~= "string" then return nil end
    local family, intensity = c:match("(%a+)%-(%a+)")
    return family, intensity
end

-- The feed's mood names palette keys (weather_mood.py); resolve them into
-- extra roles. Runs before colors(), so a storm dims the accent too.
function M.dress(C, mood)
    if type(mood) ~= "table" then return C end
    local pal = C.palette or {}
    local function key(k)
        local c = type(k) == "string" and pal[k] or nil
        return c and c.red and c or nil
    end
    local out = {}
    for k, v in pairs(C) do out[k] = v end
    local accent = key(mood.accent)
    out.mood_accent = accent
    out.mood_rule = accent and { red = accent.red, green = accent.green, blue = accent.blue, alpha = 0.35 }
    out.mood_heat = key(mood.heat)
    local frame = key(mood.frame)
    out.frame = frame and { red = frame.red, green = frame.green, blue = frame.blue, alpha = 0.5 }
    return out
end

-- The box's base colours: its well made opaque over the card, so the sky
-- doesn't mix with a see-through tray.
function M.box(C)
    local out = {}
    for k, v in pairs(C) do out[k] = v end
    local w, r = C.well, C.rail
    if w and r and w.alpha and w.alpha < 1 then
        out.well = mix(r, w, w.alpha)
        out.well = { red = out.well.red, green = out.well.green, blue = out.well.blue, alpha = 1 }
    end
    return out
end

-- C: theme.colors(); flash: 0 (none) .. 1 (full white-out of the backgrounds).
function M.colors(C, family, flash)
    local out = {}
    for k, v in pairs(C) do out[k] = v end
    if family == "storm" then
        for k, v in pairs(C) do
            if k ~= "light" and k ~= "text" then out[k] = mix(v, C.on_accent, M.storm_dark) end
        end
        if flash and flash > 0 then
            for _, k in ipairs(LIT) do out[k] = mix(out[k], C.light, flash) end
            out.well = out.well and { red = out.well.red, green = out.well.green, blue = out.well.blue,
                alpha = out.well.alpha + (1 - out.well.alpha) * flash } -- the tray mustn't stay dark
        end
    end
    return out
end

-- One lightning strike as {level, seconds} steps, ending dark: a bright
-- flash, a gap, a weaker restrike. rand(): math.random-like, for tests.
function M.strike(rand)
    rand = rand or math.random
    local steps = { { 0.55 + 0.25 * rand(), 0.06 }, { 0, 0.07 + 0.05 * rand() } }
    if rand() < 0.7 then steps[#steps + 1] = { 0.30 + 0.2 * rand(), 0.09 } end
    if rand() < 0.3 then
        steps[#steps + 1] = { 0, 0.05 }
        steps[#steps + 1] = { 0.2, 0.05 }
    end
    steps[#steps + 1] = { 0, 0 }
    return steps
end

-- Seconds of calm before the next strike.
function M.gap(rand)
    rand = rand or math.random
    return 4 + 8 * rand()
end

-- The rail's own sky, drawn under its icons: strongest around the weather icon,
-- thinning out both ways (weather_mood.rail_png). Each rail asks for a
-- picture its own size; this works out which.

-- Mirrors weather_mood.py RAIL_REACH / RAIL_CURVE (a test keeps them equal).
M.reach = 260
M.curve = 1.6

-- Modules that carry less of the rail's sky than their spot gets (1 when absent).
M.weight = { notification = 0.4, mug = 0, battery = 0, power = 0 }

function M.fade(distance)
    return math.max(0, 1 - math.abs(distance) / M.reach) ^ M.curve
end

-- px from the rail's bottom to the middle of each status icon, rounded to 8 px
-- so a font's rounding doesn't make a new picture. Estimated from rail/view.lua's
-- status_icon and rail (6 px padding, 1 px between glyph and value, 4 px
-- spacing, 10 px bottom). status runs top to bottom.
function M.centres(S, status)
    local out, up = {}, 10
    for i = #(status or {}), 1, -1 do
        local e = status[i]
        local h = 12 + math.ceil(S.glyph * 1.25)
        if type(e.icon) == "table" and e.icon.value then h = h + 1 + math.ceil(S.value * 1.25) end
        if e.folder then h = S.folder end
        out[e.name] = math.floor((up + h / 2) / 8 + 0.5) * 8
        up = up + h + 4
    end
    return out
end

-- px from the rail's bottom to the middle of the weather icon, or nil when this
-- rail doesn't carry it.
function M.rail_anchor(S, status)
    return M.centres(S, status).weather
end

-- How much of the rail's sky each module sits in, 0..1; empty when this rail
-- has no weather icon (a rail without the sky gives its popovers none).
function M.strength(S, status)
    local at = M.centres(S, status)
    local anchor = at.weather
    local out = {}
    if not anchor then return out end
    for name, c in pairs(at) do
        out[name] = M.fade(c - anchor) * (M.weight[name] or 1)
    end
    return out
end

local function word(v) return type(v) == "string" and v:match("^[%w-]+$") end
local function ok_path(v) return type(v) == "string" and v ~= "" and not v:find("'", 1, true) end

-- sky: the weather frame's mood.sky ({family, intensity, colour, dir, python, script}).
-- { out, cmd } running weather_mood.py's rail command, or nil if sky is unusable.
function M.rail_job(sky, width, height, anchor)
    if type(sky) ~= "table" then return nil end
    local family, intensity = word(sky.family), word(sky.intensity)
    local colour = type(sky.colour) == "string" and sky.colour:match("^#%x%x%x%x%x%x$")
    local dir, python, script = sky.dir, sky.python, sky.script
    if not (ok_path(dir) and ok_path(python) and ok_path(script)) then return nil end
    if not (family and intensity and colour) or not (width and height and anchor) or width < 1 or height < 1 then
        return nil
    end
    width, height = math.floor(width), math.floor(height)
    local out = string.format("%s/rail/%s-%s-%s-%dx%d-%d.png", dir, family, intensity, colour:sub(2),
        width, height, anchor)
    local cmd = string.format("'%s' '%s' rail %s %s '%s' %d %d %d '%s'", python, script, family, intensity,
        colour, width, height, anchor, out)
    return { out = out, cmd = cmd }
end

-- { out, cmd } running weather_mood.py's card command at pct (a multiple of 5,
-- 5..100), or nil. Shares sky's fields with rail_job.
function M.card_job(sky, pct)
    if type(sky) ~= "table" or type(pct) ~= "number" or pct < 1 then return nil end
    local family, intensity = word(sky.family), word(sky.intensity)
    local colour = type(sky.colour) == "string" and sky.colour:match("^#%x%x%x%x%x%x$")
    local dir, python, script = sky.dir, sky.python, sky.script
    if not (ok_path(dir) and ok_path(python) and ok_path(script)) then return nil end
    if not (family and intensity and colour) then return nil end
    pct = math.min(100, math.floor(pct))
    local out = string.format("%s/card3/%s-%s-%s-%d.png", dir, family, intensity, colour:sub(2), pct)
    local cmd = string.format("'%s' '%s' card %s %s '%s' %d '%s'", python, script, family, intensity,
        colour, pct, out)
    return { out = out, cmd = cmd }
end

return M
