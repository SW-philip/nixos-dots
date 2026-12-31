-- The light on a rail icon, made once per icon and colour with ImageMagick. Pure;
-- skyjob.get runs the command.
local M = {}

-- "neon": a halo in each glyph's own shape. "pool": light lying under the icon.
M.STYLE = "pool"
M.LIFT = 5 -- px of air between a glyph and its pool
M.RISE = 2 -- px a lit glyph climbs off it
local RECIPE = 2 -- bump when a drawing changes, or the cached one stays

local SCALE = 4 -- drawn this much larger than shown, so fractional outputs stay sharp
local FONT = "JetBrainsMono Nerd Font"

local function byte(v) return math.floor(v * 255 + 0.5) end

local function neon(w, h, marks, hex)
    local draw = {}
    for _, m in ipairs(marks) do
        -- % and \ are escapes to -annotate, ' would end the quoting
        if m.glyph:find("[%%\\']") then return nil end
        draw[#draw + 1] = string.format("-pointsize %d -annotate %+d%+d '%s'", m.size * SCALE, m.x * SCALE,
            m.y * SCALE, m.glyph)
    end
    -- sigma and how hard the faded alpha is pushed back up: a wide soft halo, a tight bright one
    local function halo(sigma, level)
        return string.format("\\( -clone 0 -channel RGBA -blur 0x%d -channel A -level 0,%d%% +channel \\)",
            sigma * SCALE, level)
    end
    return string.format("magick -size %dx%d xc:none -font \"$(fc-match -f '%%{file}' '%s')\" -fill '%s'"
        .. " -gravity center %s %s %s -delete 0 -composite", w * SCALE, h * SCALE, FONT, hex,
        table.concat(draw, " "), halo(3, 55), halo(1, 100))
end

-- up: under the pointer the pool draws in, as if the icon rose off it.
local function pool(w, h, marks, hex, up)
    local low = 0 -- the lowest glyph's foot
    for _, m in ipairs(marks) do low = math.max(low, m.y + m.size // 2) end
    local wide, tall = w - (up and 10 or 2), up and 8 or 10
    return string.format("magick -size %dx%d xc:none \\( -size 96x96 radial-gradient:'%sb0-%s00' -resize '%dx%d!' \\)"
        .. " -gravity center -geometry +0%+d -composite", w * SCALE, h * SCALE, hex, hex, wide * SCALE, tall * SCALE,
        math.min(low + M.LIFT, h // 2 - 5) * SCALE)
end

-- w × h: the button. marks: {glyph, x, y (from its centre), size}. Returns
-- { out, cmd } or nil.
function M.job(dir, w, h, marks, colour, up)
    if not (dir and colour and marks[1]) or dir:find("'", 1, true) then return nil end
    local hex = string.format("#%02x%02x%02x", byte(colour.red), byte(colour.green), byte(colour.blue))
    local name = { M.STYLE .. RECIPE, up and "up" or "rest", hex:sub(2), w, h }
    for _, m in ipairs(marks) do
        name[#name + 1] = string.format("%x.%d.%d.%d", utf8.codepoint(m.glyph), m.x, m.y, m.size)
    end
    local out = dir .. "/" .. table.concat(name, "-") .. ".png"
    local make = (M.STYLE == "pool" and pool or neon)(w, h, marks, hex, up)
    if not make then return nil end
    return { out = out, cmd = string.format("mkdir -p '%s' && %s PNG32:'%s'.$$ && mv '%s'.$$ '%s'", dir, make,
        out, out, out) }
end

return M
