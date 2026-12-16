-- The rail's clock faces: the same choices as the Clock face setting
-- (welcome card, settings window). Pure: returns ImageMagick drawing arguments.
local M = {}

M.SIZE = 160 -- pixels square; drawn at 40 units on a 2x screen
local C = M.SIZE // 2
local ORDER = { "SPOT", "MOON", "SUN", "HAZE", "HORIZON", "LIGHT" }

function M.kind(s)
    if s == "rings" or s == "hands" or s == "binary" then return s end
    return "glance" -- digits, drawn as text
end

function M.hour(h, h24)
    if h24 then return string.format("%02d", h) end
    return tostring((h - 1) % 12 + 1)
end

local function at(turns, r)
    local a = turns * 2 * math.pi
    return math.floor(C + r * math.sin(a) + 0.5), math.floor(C - r * math.cos(a) + 0.5)
end

local function line(turns, r0, r1, color, width)
    local x0, y0 = at(turns, r0)
    local x1, y1 = at(turns, r1)
    return string.format("-stroke '%s' -strokewidth %d -draw 'line %d,%d %d,%d'", color, width, x0, y0, x1, y1)
end

local faces = {}

function faces.hands(h, m, p)
    local out = { string.format("-fill none -stroke '%s' -strokewidth 6 -draw 'circle %d,%d %d,8'",
        p.HORIZON, C, C, C) }
    for i = 0, 3 do out[#out + 1] = line(i / 4, 58, 68, p.HAZE, 6) end
    out[#out + 1] = "-draw 'stroke-linecap round'"
    out[#out + 1] = line(((h % 12) + m / 60) / 12, 0, 40, p.SPOT, 12)
    out[#out + 1] = line(m / 60, 0, 62, p.MOON, 8)
    out[#out + 1] = string.format("-stroke none -fill '%s' -draw 'circle %d,%d %d,%d'", p.LIGHT, C, C, C, C - 7)
    return out
end

-- minutes outside, hours inside, filling clockwise from 12
function faces.rings(h, m, p)
    local out = { "-fill none" }
    for _, ring in ipairs({ { 70, m / 60, p.SPOT }, { 46, ((h % 12) + m / 60) / 12, p.SUN } }) do
        local r, frac, color = ring[1], ring[2], ring[3]
        out[#out + 1] = string.format("-stroke '%s' -strokewidth 14 -draw 'ellipse %d,%d %d,%d 0,360'",
            p.HORIZON, C, C, r, r)
        if frac > 0 then
            out[#out + 1] = string.format("-stroke '%s' -draw 'ellipse %d,%d %d,%d -90,%.1f'",
                color, C, C, r, r, frac * 360 - 90)
        end
    end
    return out
end

-- BCD lamps for HH MM: a column per digit, 8 on top
function faces.binary(h, m, p)
    local out = {}
    local digits = { h // 10, h % 10, m // 10, m % 10 }
    for col, x in ipairs({ 4, 40, 88, 124 }) do
        for row, bit in ipairs({ 8, 4, 2, 1 }) do
            local y = 4 + (row - 1) * 40
            local on = digits[col] // bit % 2 == 1
            out[#out + 1] = string.format("-fill '%s' -stroke '%s' -strokewidth 4 -draw 'roundrectangle %d,%d %d,%d 6,6'",
                on and p.SPOT or "none", on and p.SPOT or p.HORIZON, x + 2, y + 2, x + 30, y + 30)
        end
    end
    return out
end

function M.draw(kind, h, m, p)
    local f = faces[kind]
    return f and table.concat(f(h, m, p), " ") or nil
end

-- The picture to show while path may still be drawing: the last one of that face,
-- so a new minute never falls back to digits.
function M.hold(held, kind, path, ready)
    if ready then held[kind] = path end
    return held[kind]
end

function M.path(dir, kind, h, m, p)
    local sum = 0
    for _, key in ipairs(ORDER) do
        for c in tostring(p[key]):gmatch(".") do sum = (sum * 31 + c:byte()) % 0x1000000 end
    end
    return string.format("%s/clock-%s-%02d%02d-%x.png", dir, kind, h, m, sum)
end

return M
