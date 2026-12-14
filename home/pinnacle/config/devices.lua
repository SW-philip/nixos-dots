-- The Input page's settings: ~/.local/state/pinnacle-input.lua, one table, applied
-- to the keyboard and to every touchpad and mouse, now and as they plug in.
-- Unknown keys and values not in CHOICES are dropped, so a hand edit can't wedge the config.
-- Defaults are what Pinnacle and libinput do untouched (state.rs add_keyboard: 500 ms, 25/s).
local M = {}

M.PATH = (os.getenv("HOME") or "") .. "/.local/state/pinnacle-input.lua"
local SPEEDS = { "-0.6", "-0.3", "0", "0.3", "0.6" } -- libinput accel speed, -1..1
M.CHOICES = {
    delay = { "200", "250", "300", "400", "500", "600", "800" }, -- ms held before a key repeats
    rate = { "15", "20", "25", "30", "40", "50" }, -- repeats a second
    caps = { "caps", "ctrl", "escape" },
    tap = { "off", "on" },
    natural = { "off", "on" },
    dwt = { "off", "on" },
    click = { "areas", "fingers" },
    pad_speed = SPEEDS,
    mouse_speed = SPEEDS,
    accel = { "adaptive", "flat" },
    mouse_natural = { "off", "on" },
    left_handed = { "off", "on" },
}
M.DEFAULTS = { delay = "500", rate = "25", caps = "caps", tap = "off", natural = "off", dwt = "on",
    click = "areas", pad_speed = "0", mouse_speed = "0", accel = "adaptive", mouse_natural = "off", left_handed = "off" }
M.XKB_OPTIONS = { caps = "", ctrl = "ctrl:nocaps", escape = "caps:escape" }
M.SPEED_LABELS = { ["-0.6"] = "Slowest", ["-0.3"] = "Slower", ["0"] = "Normal", ["0.3"] = "Faster", ["0.6"] = "Fastest" }

function M.valid(key, value)
    for _, v in ipairs(M.CHOICES[key] or {}) do
        if v == value then return true end
    end
    return false
end

function M.clean(t)
    local out = {}
    for key, default in pairs(M.DEFAULTS) do
        local v = type(t) == "table" and t[key] or nil
        out[key] = M.valid(key, v) and v or default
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
function M.reset() current = nil end

function M.all()
    if not current then
        local ok, t = pcall(dofile, M.PATH)
        current = M.clean(ok and t or nil)
    end
    return current
end

function M.get(key) return M.all()[key] end

-- The value next to cur in an ordered choice, or nil at either end.
function M.step(key, cur, dir)
    local list = M.CHOICES[key] or {}
    for i, v in ipairs(list) do
        if v == cur then return list[i + dir] end
    end
    return nil
end

-- false for a key or value it doesn't know
function M.set(key, value)
    if not M.valid(key, value) then return false end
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

-- Everything below talks to the compositor.

local kinds = {} -- sysname -> device_type(), which costs a round trip
local function kind(dev)
    if not kinds[dev.sysname] then kinds[dev.sysname] = dev:device_type() end
    return kinds[dev.sysname]
end
-- trackballs and trackpoints take the mouse's settings
local POINTER = { mouse = true, trackball = true, trackpoint = true }

local function apply_keyboard()
    local Input = require("pinnacle.input")
    local t = M.all()
    Input.set_repeat_rate(tonumber(t.rate), tonumber(t.delay))
    Input.set_xkb_config({ options = M.XKB_OPTIONS[t.caps] })
end

local function apply_device(dev)
    local t, k = M.all(), kind(dev)
    if k == "touchpad" then
        dev:set_tap(t.tap == "on")
        dev:set_natural_scroll(t.natural == "on")
        dev:set_disable_while_typing(t.dwt == "on")
        dev:set_click_method(t.click == "fingers" and "click_finger" or "button_areas")
        dev:set_accel_speed(tonumber(t.pad_speed))
    elseif POINTER[k] then
        dev:set_accel_profile(t.accel)
        dev:set_accel_speed(tonumber(t.mouse_speed))
        dev:set_natural_scroll(t.mouse_natural == "on")
        dev:set_left_handed(t.left_handed == "on")
    end
end

local function each(dev)
    local ok, err = pcall(apply_device, dev)
    if not ok then print("devices " .. tostring(dev.sysname) .. ": " .. tostring(err)) end
end

function M.setup()
    apply_keyboard()
    require("pinnacle.input.libinput").for_each_device(each)
end

-- After a change: what's plugged in now (setup's signal catches what comes later).
function M.apply()
    apply_keyboard()
    for _, dev in ipairs(require("pinnacle.input.libinput").get_devices()) do each(dev) end
end

-- { touchpad = bool, mouse = bool }: which sections the page shows
function M.present()
    local has = {}
    for _, dev in ipairs(require("pinnacle.input.libinput").get_devices()) do
        local ok, k = pcall(kind, dev)
        if ok and k == "touchpad" then has.touchpad = true end
        if ok and POINTER[k] then has.mouse = true end
    end
    return has
end

return M
