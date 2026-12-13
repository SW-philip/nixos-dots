-- Look → Auto dark/light: dark from sunset to sunrise at the weather module's location.
-- It acts only when the wanted mode changes from the last one it applied (kept in
-- ~/.local/state/pinnacle-automode), so a manual flip holds until the next sunrise or
-- sunset, and the config reload drmis triggers doesn't flip it straight back.
local Process = require("pinnacle.process")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop
local look = require("look")
local sun = require("sun")

local M = { now = os.time }
M.STATE = (os.getenv("HOME") or "") .. "/.local/state/pinnacle-automode"

local function last()
    local f = io.open(M.STATE)
    if not f then return nil end
    local s = f:read("l")
    f:close()
    return s
end

local function remember(mode)
    local f = io.open(M.STATE, "w")
    if f then f:write(mode, "\n"); f:close() end
end

-- Forget the last applied mode, so the next check applies the sun's (turning it on).
function M.reset() os.remove(M.STATE) end

function M.check()
    if look.get("automode") ~= "sun" then return end
    local lat, lon = require("wallpaper").location()
    if not lat then return end
    local want = sun.mode_at(M.now(), lat, lon)
    if want == last() then return end
    -- remembered first: a theme with no pair in that mode fails, and must not retry each minute
    remember(want)
    Process.spawn({ "drmis", "mode", want })
end

function M.setup()
    loop:wrap(function()
        while true do
            local ok, err = pcall(M.check)
            if not ok then print("automode: " .. tostring(err)) end
            cqueues.sleep(60)
        end
    end)
end

return M
