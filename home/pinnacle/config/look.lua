-- The Look page's settings: ~/.local/state/pinnacle-look.lua, one table. Unknown keys
-- and values not in CHOICES are dropped, so a hand edit can't wedge the config.
local M = {}

M.PATH = (os.getenv("HOME") or "") .. "/.local/state/pinnacle-look.lua"
M.CHOICES = {
    wallpaper = { "sun", "theme", "solid" },
    transition = { "fade", "zoom", "cut" },
    accent = { "SUN", "MOON", "STAR", "METEOR" }, -- palette key for highlights and the focus border
    automode = { "off", "sun" }, -- dark between sunset and sunrise
    corners = { "leaf", "flipped", "round", "square" }, -- leaf.lua SHAPES
    border = { "0", "1", "2", "3", "4", "5", "6" }, -- focus border px
    unfocused = { "NIGHT", "FADE", "none" }, -- an unfocused window's border
    gaps = { "0", "4", "8", "12", "16", "24" },
    density = { "normal", "compact" }, -- rail sizes (rail/theme.lua)
    tags = { "numbers", "dots" },
    clock = { "one", "both", "off" }, -- one: the right rail, or the only one
    centre = { "stoic", "silly", "news", "tips" }, -- inside Horizon's track (centre.lua)
}
-- hidden: rail icons left off, a comma list of ICONS
M.ICONS = { "fleet", "sqlch", "music", "network", "bluetooth", "volume", "eggclock", "weather", "notification", "mug", "battery",
    "power" }
M.DEFAULTS = { wallpaper = "sun", transition = "fade", accent = "SUN", automode = "off",
    corners = "leaf", border = "4", unfocused = "NIGHT", gaps = "8",
    density = "normal", tags = "numbers", clock = "one", hidden = "", centre = "stoic" }

-- An account can turn a centre off (account.lua: stoic = false); the first left is its default.
function M.allow(can)
    local centres = {}
    for _, v in ipairs(M.CHOICES.centre) do if can(v) then centres[#centres + 1] = v end end
    M.CHOICES.centre, M.DEFAULTS.centre = centres, centres[1] or "tips"
end
M.allow(require("account").can)

-- hidden as a set
function M.hidden()
    local set = {}
    for name in (M.get("hidden") or ""):gmatch("[^,]+") do set[name] = true end
    return set
end

-- hidden with name flipped, as a hidden value (ICONS order)
function M.toggle_hidden(name)
    local set = M.hidden()
    set[name] = not set[name] or nil
    local out = {}
    for _, n in ipairs(M.ICONS) do if set[n] then out[#out + 1] = n end end
    return table.concat(out, ",")
end

-- The value next to the current one in an ordered (numeric) choice, or nil at the end.
function M.step(key, dir)
    local list, cur = M.CHOICES[key] or {}, nil
    for i, v in ipairs(list) do if v == M.get(key) then cur = i end end
    return cur and list[cur + dir] or nil
end

local function is_icon(name)
    for _, n in ipairs(M.ICONS) do if n == name then return true end end
    return false
end

local function valid(key, value)
    if key == "hidden" then
        if type(value) ~= "string" then return false end
        for name in value:gmatch("[^,]+") do
            if not is_icon(name) then return false end
        end
        return true
    end
    for _, v in ipairs(M.CHOICES[key] or {}) do
        if v == value then return true end
    end
    return false
end

function M.clean(t)
    local out = {}
    for key, default in pairs(M.DEFAULTS) do
        local v = type(t) == "table" and t[key] or nil
        out[key] = valid(key, v) and v or default
    end
    return out
end

function M.serialize(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    local lines = { "return {" }
    for _, k in ipairs(keys) do lines[#lines + 1] = string.format("    %s = %q,", k, t[k]) end
    lines[#lines + 1] = "}"
    return table.concat(lines, "\n") .. "\n"
end

local current
function M.all()
    if not current then
        local ok, t = pcall(dofile, M.PATH)
        current = M.clean(ok and t or nil)
    end
    return current
end

function M.get(key) return M.all()[key] end

-- false for a key or value it doesn't know
function M.set(key, value)
    if not valid(key, value) then return false end
    local t = M.all()
    t[key] = value
    local tmp = M.PATH .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return false end
    f:write(M.serialize(t))
    f:close()
    os.rename(tmp, M.PATH)
    return true
end

return M
