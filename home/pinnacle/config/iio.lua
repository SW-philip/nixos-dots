-- Rotates the Surface's screen with the device, only while the Type Cover is off.

local M = {}

local OUTPUT = "eDP-1"
-- monitor-sensor names the edge that is up
local TRANSFORMS = { normal = "normal", ["left-up"] = "90", ["bottom-up"] = "180", ["right-up"] = "270" }

local runtime = os.getenv("XDG_RUNTIME_DIR")
local LOCK = runtime and runtime .. "/rotation-lock"

function M.parse(line)
    local o = line:match("orientation changed: ([%a-]+)") or line:match("%(orientation: ([%a-]+)")
    return TRANSFORMS[o] and o or nil
end

-- `apply(transform)` is called only when the screen should actually turn.
function M.rotator(apply)
    local covered, orientation, applied
    local locked = false
    local function settle()
        local want
        if covered then
            want = "normal"
        elseif covered == false and not locked then
            want = TRANSFORMS[orientation]
        end
        if want and want ~= applied then
            applied = want
            apply(want)
        end
    end
    return {
        orientation = function(o) orientation = o; settle() end,
        cover = function(on) covered = on; settle() end,
        lock = function(on) locked = on; settle() end,
        locked = function() return locked end,
    }
end

local rotator -- set once setup finds a sensor and a screen to turn

-- nil where nothing rotates, so the panel shows no switch
function M.locked()
    if rotator then return rotator.locked() end
end

function M.set_lock(on)
    if not rotator then return end
    if LOCK then
        if on then
            local f = io.open(LOCK, "w")
            if f then f:close() end
        else
            os.remove(LOCK)
        end
    end
    rotator.lock(on)
end

function M.setup()
    local Output = require("pinnacle.output")
    if not Output.get_by_name(OUTPUT) or not os.execute("command -v monitor-sensor >/dev/null") then return end

    local spawn = require("rail.spawn")

    rotator = M.rotator(function(transform)
        require("horizon").close(true) -- laid out for the shape it opened in
        local o = Output.get_by_name(OUTPUT)
        if o then o:set_transform(transform) end
    end)
    local f = LOCK and io.open(LOCK)
    if f then f:close(); rotator.lock(true) end

    require("tablet").on_change(function(tablet) rotator.cover(not tablet) end)

    -- Restarted on exit: a timed-out accelerometer claim ends monitor-sensor.
    spawn.follow("iio-sensor", "exec monitor-sensor --accel", function(line)
        local o = M.parse(line)
        if o then rotator.orientation(o) end
    end)
end

return M
