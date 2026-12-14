-- E-reader mode: warm the screen only while KOReader has focus. Surface-only
-- (gamma is per output; on the desktop it would tint both monitors). The
-- gammastep itself is the reader-warmth-glow user unit (home/reader-warmth).
local Output = require("pinnacle.output")
local Process = require("pinnacle.process")
local Window = require("pinnacle.window")

local M = {}
local runtime = os.getenv("XDG_RUNTIME_DIR")
local OFF = runtime and runtime .. "/reader-warmth-off" -- outlives a config reload, not a logout
local ready, off = false, false

local function glow(on)
    Process.spawn("systemctl", "--user", on and not off and "start" or "stop", "reader-warmth-glow.service")
end

-- KOReader's app_id is its LuaJIT runtime ("luajit-2.1.<build>"), so the title is the stable tell.
local function reader(app_id, title)
    return (title or ""):find("KOReader", 1, true) ~= nil
        or (app_id or ""):lower():find("koreader", 1, true) ~= nil
end

-- a reload may land mid-read, or after the last reader closed
local function sync()
    local w = Window.get_focused()
    glow(w ~= nil and reader(w:app_id(), w:title()))
end

-- nil where there is no warmth to switch, so the panel shows no switch
function M.enabled()
    if ready then return not off end
end

function M.set_enabled(on)
    off = not on
    if OFF then
        if off then
            local f = io.open(OFF, "w")
            if f then f:close() end
        else
            os.remove(OFF)
        end
    end
    sync()
end

function M.setup()
    if not Output.get_by_name("eDP-1") then return end
    local f = OFF and io.open(OFF)
    if f then f:close() end
    off, ready = f ~= nil, true
    sync()
    Window.connect_signal({
        focused = function(f) glow(reader(f:app_id(), f:title())) end,
        title_changed = function(f, title)
            if f:focused() then glow(reader(f:app_id(), title)) end
        end,
        destroyed = function(_, title, app_id) if reader(app_id, title) then glow(false) end end,
    })
end

return M
