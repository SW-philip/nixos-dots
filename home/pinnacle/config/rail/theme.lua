-- Palette → Snowcap colours and sizes for the rail. Colours are plain
-- {red, green, blue, alpha} tables (Snowcap's color shape), so this module
-- loads without Pinnacle and is unit-tested by scripts/tests/test_pinnacle_rail.lua.
local M = {}

-- moss-violet-dark; only used when palette.lua is missing or a key is bad.
M.fallback = {
    PIT = "#122116", FADE = "#264d26", LIGHT = "#e8e7e6", DAWN = "#c7c3be",
    HORIZON = "#647550", SUN = "#fadca3", NIGHT = "#0a120c",
    METEOR = "#a2d9e6", FLARE = "#f1a8fb", MOON = "#f1a8fb", STAR = "#9fafe9",
}

M.sizes = {
    width = 52,
    chip = 30,
    active = 40,
    occupied = 28,
    empty = 24,
    radius = { top_left = 9, top_right = 2, bottom_right = 9, bottom_left = 2 },
    icon = 40,          -- status button width
    glyph = 18,         -- status glyph px
    value = 10,         -- number under a glyph
    folder = 36,        -- folder button height, the same open or shut
    popover_width = 320,
    face = 34,          -- a drawn clock face
    time = 46,          -- the clock's time, two lines of digits or a face
    leaf = { top_left = 13, top_right = 3, bottom_right = 13, bottom_left = 3 }, -- house leaf
    pill = { top_left = 14, top_right = 14, bottom_right = 14, bottom_left = 14 },
    tray_pad = 10,
    button = { top_left = 8, top_right = 8, bottom_right = 8, bottom_left = 8 },
}

-- Look → Rail density; init.lua calls this before any rail is placed.
M.COMPACT = { width = 44, chip = 26, active = 34, occupied = 24, empty = 20, icon = 34, glyph = 16, value = 9, folder = 34 }
function M.set_density(d)
    if d ~= "compact" then return end
    for k, v in pairs(M.COMPACT) do M.sizes[k] = v end
end

function M.rgba(hex, alpha)
    if type(hex) ~= "string" then return nil end
    local r, g, b = hex:match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return {
        red = tonumber(r, 16) / 255,
        green = tonumber(g, 16) / 255,
        blue = tonumber(b, 16) / 255,
        alpha = alpha or 1.0,
    }
end

-- Look → Accent (look.lua), set by init.lua before anything asks for colours.
-- If the accent is METEOR, live takes SUN, so the accent never also means "live";
-- alert is always FLARE, which isn't an accent choice.
M.accent = "SUN"
local ACCENTS = { SUN = true, MOON = true, STAR = true, METEOR = true }
-- the palette key of the accent in use, for pictures that are tinted with it
function M.accent_key() return ACCENTS[M.accent] and M.accent or "SUN" end

function M.colors(palette)
    palette = palette or {}
    local acc = ACCENTS[M.accent] and M.accent or "SUN"
    local live = acc == "METEOR" and "SUN" or "METEOR"
    local alert = "FLARE"
    local function pick(key, alpha)
        return M.rgba(palette[key], alpha) or M.rgba(M.fallback[key], alpha)
    end
    -- every palette key as a colour, for feeds that name keys (weather mood)
    local keys = {}
    for k, v in pairs(palette) do keys[k] = M.rgba(v) end
    return {
        rail = pick("PIT"),
        plate = pick("PIT", 0.55), -- behind a rail icon, so the weather picture doesn't swallow it
        hairline = pick("LIGHT", 0.12),
        edge = pick("LIGHT", 0.22), -- a popup's outer border, so it reads against the windows behind
        rim = pick("LIGHT", 0.08), -- a tray's border: where its content has to stop
        chip = pick("FADE"),
        hover = pick("LIGHT", 0.18),
        light = pick("LIGHT"),
        text = pick("DAWN"),
        dim = pick("DAWN", 0.66), -- secondary words; HORIZON vanishes into dark grounds
        accent = pick(acc),
        on_accent = pick("NIGHT"),
        live = pick(live),
        alert = pick(alert),
        well = pick("NIGHT", 0.6), -- sunken tray behind a popover's buttons
        none = { red = 0, green = 0, blue = 0, alpha = 0 },
        palette = keys,
    }
end

-- drmis writes palette.lua per theme outside ~/.config/pinnacle (a repo
-- symlink, which drmis must never write into).
function M.load_palette()
    local path = os.getenv("HOME") .. "/.local/share/pinnacle-theme/palette.lua"
    local f = io.open(path)
    if not f then return nil end
    f:close()
    local chunk, err = loadfile(path)
    local ok, p = false, err
    if chunk then ok, p = pcall(chunk) end
    if not ok then
        print("theme: palette.lua: " .. tostring(p))
        return nil
    end
    return type(p) == "table" and p or nil
end

return M
