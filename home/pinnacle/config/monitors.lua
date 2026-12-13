-- Which output is the left or right desktop monitor, by EDID serial: a cable on
-- another GPU port renames the connector (DP-3 became DP-1), so names can't be
-- hardcoded. Serials come from lib/monitors.nix via
-- ~/.local/share/pinnacle/monitors.lua; without it (surface) nothing has a side.
local M = {}

local ok, data = pcall(dofile, os.getenv("HOME") .. "/.local/share/pinnacle/monitors.lua")
if not ok or type(data) ~= "table" then data = {} end
local serials = data.serials or {}

-- output name -> "left" | "right" | false; serial() is a round-trip, so once per name.
local sides = {}

-- No serial list: this config is live-linked from the repo, so a Lua edit can
-- run before `nrs` writes the data file. Go by position instead, leftmost is
-- left and the rest right, so both rails still appear. Not cached.
local function by_position(output)
    local Output = require("pinnacle.output")
    local x = output:loc()
    if not x then return nil end
    for _, o in ipairs(Output.get_all_enabled()) do
        local other = o:loc()
        if other and other.x < x.x then return "right" end
    end
    return "left"
end

function M.side(output)
    if next(serials) == nil then return by_position(output) end
    if sides[output.name] == nil then
        local serial = output:serial()
        sides[output.name] = false
        for side, s in pairs(serials) do
            if s == serial then sides[output.name] = side end
        end
    end
    return sides[output.name] or nil
end

-- The desktop writes the serial list; nothing else does.
function M.is_desktop() return next(serials) ~= nil end

-- The handle of the output on that side, or nil if it isn't connected.
function M.find(outputs, side)
    for _, o in ipairs(outputs) do
        if M.side(o) == side then return o end
    end
end

-- Point niri-bridge's crossing edge at the left monitor's connector. kanshi does
-- this under niri; nothing else does under Pinnacle.
function M.set_bridge_edge()
    if data.bridge_edge then
        os.execute(data.bridge_edge .. " left >/dev/null 2>&1 &")
    end
end

return M
