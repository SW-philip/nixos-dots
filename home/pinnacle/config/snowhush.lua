-- Snowhush (pkgs/snowhush) when the day's weather turns to snow or rain: it
-- falls for FALL seconds and stops (SIGUSR1). Snow that settled stays, unmelted,
-- until the day is over; rain's droplets stay RAIN_STAYS seconds, then it quits.
-- Each kind once a day: the weather flickering back and forth doesn't restart it.
--
-- Pinnacle has no IPC Snowhush can read windows from, so this tells it where they
-- are: one JSON report a line over $SNOWHUSH_PINNACLE_SOCKET (pinnacle.patch),
-- once a second while it runs and at once on focus and tag changes.
--
-- The deciding parts are pure (M.kind, M.settings, M.next, M.report) and tested by
-- scripts/tests/test_pinnacle_snowhush.lua.
local M = {}

M.FALL = 180
M.RAIN_STAYS = 20 * 60
-- How much farther than the corner's arc the snow stops short of a window's top
-- ends, in px: more keeps it back from the edges.
M.EDGE = 0
-- Falling rain's opacity, in percent; over 100 makes it stronger than Snowhush
-- draws it (opacity.patch), for rain on a dark terminal or a busy wallpaper.
M.RAIN_OPACITY = 250
-- Windows that draw their own card instead of wearing the leaf (rules.snap_group:
-- sqlch, ui/common.py .popup-window): its margins inside the window and radius.
M.CARD = { top = 2, left = 2, right = 10, bottom = 10, radius = 18 }
M.INTENSITY = { light = 35, medium = 55, heavy = 80 }
local MODE = { snow = 0, rain = 2 } -- Snowhush's saved numbers (core/src/modes.rs SAVED)

-- The weather feed's frame → "snow" | "rain", intensity; storms rain. nil otherwise.
function M.kind(frame)
    local family, intensity = require("rail.sky").read(frame)
    if family == "snow" then return "snow", intensity end
    if family == "rain" or family == "storm" then return "rain", intensity end
    return nil
end

-- ~/.config/snowhush/settings for one run. Settling on windows and the ground,
-- no melting, no wallpaper depth (the wallpaper changes with the sun), and none
-- of the seasonal extras: Halloween and the New Year fir are skipped for the season.
function M.settings(kind, intensity, date)
    local year = date.year
    return table.concat({
        "intensity=" .. (M.INTENSITY[intensity] or M.INTENSITY.medium),
        "settleGround=1", "settlePanel=0", "meltSnow=0", "snowOnWindows=1",
        "behindWindows=0", "showOverFullScreen=0", "showInScreenshots=0", "installedAt=1",
        "halloweenOn=0", "halloweenSkipped=" .. year,
        "newYearOn=0", "newYearSkipped=" .. (date.month == 1 and year - 1 or year),
        "mode=" .. MODE[kind], "mixed=0", "autumn=0", "performance=0",
        "fallingOpacity=" .. (kind == "rain" and M.RAIN_OPACITY or 100),
        "settleWallpaper=0", "wallpaperDepth=0", "fightThrows=3",
    }, "\n") .. "\n"
end

-- state: { day, ran = {kind = true}, run = {kind, pid, started, hushed}? }.
-- What to do now: "start", "hush", "stop" (and maybe "start" after it), or nil.
-- kind: the weather's kind now (nil when it's neither); alive: the run's process is.
function M.next(state, kind, today, now, alive)
    local run = state.run
    if run and not alive then return "forget" end
    if run then
        if run.day ~= today then return "stop" end
        if kind and kind ~= run.kind and not (state.day == today and state.ran[kind]) then return "stop" end
        if not run.hushed and now - run.started >= M.FALL then return "hush" end
        if run.kind == "rain" and now - run.started >= M.FALL + M.RAIN_STAYS then return "stop" end
        return nil
    end
    if kind and not (state.day == today and state.ran[kind]) then return "start" end
    return nil
end

-- outputs: { {name, x, y, w, h, side = "left"|"right"} }, rail: its width;
-- windows: { {id, app_id, x, y, w, h, active, focused, floating, fullscreen, maximized, card} },
-- card: one that draws its own (M.CARD);
-- leaf: { radius = {top_left, top_right, ...}, thickness } (leaf.lua), the border
-- drawn outside the window, so the snow sits on its outer edge.
-- Snowhush's Report (linux/src/source.rs): the work area leaves out the rail;
-- windows front to back as near as Pinnacle tells: focused, floating, the rest.
function M.report(outputs, windows, rail, leaf)
    local r = { screens = {}, windows = {}, elsewhere = {}, moving = false }
    for _, o in ipairs(outputs) do
        local left = o.side == "left" and rail or 0
        local right = o.side == "right" and rail or 0
        r.screens[#r.screens + 1] = { name = o.name, x = o.x, y = o.y, w = o.w, h = o.h,
            ax = o.x + left, ay = o.y, aw = o.w - left - right, ah = o.h }
    end
    local shown = {}
    for _, w in ipairs(windows) do
        if w.active then shown[#shown + 1] = w else r.elsewhere[#r.elsewhere + 1] = tostring(w.id) end
    end
    local function rank(w) return w.focused and 0 or w.floating and 1 or 2 end
    table.sort(shown, function(a, b)
        if rank(a) ~= rank(b) then return rank(a) < rank(b) end
        return a.id < b.id
    end)
    local b = leaf and leaf.thickness or 0
    local corner = leaf and leaf.radius or {}
    local function round(r) return r and r + b + M.EDGE or 0 end
    for _, w in ipairs(shown) do
        local full = w.fullscreen == true
        local e = { id = tostring(w.id), class = w.app_id or "", solid = true, full = full, above = false,
            decorated = false, maximized = w.maximized == true }
        if full then
            e.x, e.y, e.w, e.h, e.radius, e.radius_right = w.x, w.y, w.w, w.h, 0, 0
        elseif w.card then
            local c = M.CARD
            e.x, e.y, e.w, e.h = w.x + c.left, w.y + c.top, w.w - c.left - c.right, w.h - c.top - c.bottom
            e.radius = c.radius + M.EDGE
            e.radius_right = e.radius
        else
            e.x, e.y, e.w, e.h = w.x - b, w.y - b, w.w + 2 * b, w.h + 2 * b
            e.radius, e.radius_right = round(corner.top_left), round(corner.top_right)
        end
        r.windows[#r.windows + 1] = e
    end
    return r
end

-- Everything below talks to Pinnacle and the process.

local HOME = os.getenv("HOME") or ""
local STATE = HOME .. "/.local/state/pinnacle/snowhush"
local SETTINGS = (os.getenv("XDG_CONFIG_HOME") or HOME .. "/.config") .. "/snowhush/settings"
local SOCKET = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/snowhush-pinnacle.sock"

local state = { ran = {} }
local weather -- the latest kind, intensity
local conn, last_sent, json

local function today() return os.date("%Y-%m-%d") end

-- "day ran-kinds|run-kind pid started hushed run-day"
local function load()
    local f = io.open(STATE)
    if not f then return end
    local line = f:read("l") or ""
    f:close()
    local day, ran, kind, pid, started, hushed, rday =
        line:match("^(%S+) (%S*)|(%S*) (%d*) (%d*) (%d*) (%S*)$")
    if not day then return end
    state.day = day
    for k in ran:gmatch("[^,]+") do state.ran[k] = true end
    if kind ~= "" and tonumber(pid) then
        state.run = { kind = kind, pid = tonumber(pid), started = tonumber(started) or 0,
            hushed = hushed == "1", day = rday }
    end
end

local function save()
    os.execute("mkdir -p '" .. STATE:match("^(.*)/") .. "'")
    local ran = {}
    for k in pairs(state.ran) do ran[#ran + 1] = k end
    table.sort(ran)
    local r = state.run
    local f = io.open(STATE, "w")
    if not f then return end
    f:write(string.format("%s %s|%s %s %s %s %s\n", state.day or "-", table.concat(ran, ","),
        r and r.kind or "", r and r.pid or "", r and r.started or "", r and (r.hushed and 1 or 0) or "",
        r and r.day or ""))
    f:close()
end

local function alive(pid)
    local f = pid and io.open("/proc/" .. pid .. "/cmdline", "rb")
    if not f then return false end
    local cmd = f:read("a") or ""
    f:close()
    return cmd:find("snowhush", 1, true) ~= nil
end

local function signal(pid, sig)
    local ok, posix = pcall(require, "posix.signal")
    if ok then posix.kill(pid, posix[sig]) end
end

local function gather()
    local Output = require("pinnacle.output")
    local Window = require("pinnacle.window")
    local util = require("pinnacle.util")
    local monitors, rules = require("monitors"), require("rules")
    local outputs = {}
    for _, o in ipairs(Output.get_all_enabled()) do
        local loc, size = o:loc(), o:logical_size()
        if loc and size then
            outputs[#outputs + 1] = { name = o.name, x = loc.x, y = loc.y, w = size.width, h = size.height,
                side = monitors.side(o) or "left" }
        end
    end
    local requests = {}
    for i, w in ipairs(Window.get_all()) do
        requests[i] = function()
            local active = w:is_on_active_tag()
            if not active then return { id = w.id, active = false } end
            local loc, size = w:loc(), w:size()
            if not (loc and size) then return { id = w.id, active = false } end
            return { id = w.id, app_id = w:app_id(), x = loc.x, y = loc.y, w = size.width, h = size.height,
                active = true, focused = w:focused(), floating = w:floating(), fullscreen = w:fullscreen(),
                maximized = w:maximized(), card = rules.snap_group(w:title()) ~= nil }
        end
    end
    local windows = {}
    for _, w in pairs(util.batch(requests)) do windows[#windows + 1] = w end
    return M.report(outputs, windows, require("rail.theme").sizes.width, require("leaf"))
end

-- Sends the windows if they changed; reconnects as needed (Snowhush may still be binding).
local function tell()
    if not json then
        -- Snowhush reads its lists as arrays: an empty one must be [] (cjson's default is {})
        json = require("cjson").new()
        json.encode_empty_table_as_object(false)
    end
    local line = json.encode(gather()) .. "\n"
    if line == last_sent and conn then return end
    if not conn then
        local ok, s = pcall(require("cqueues.socket").connect, { path = SOCKET })
        if not ok or not s then return end
        conn, last_sent = s, nil
    end
    local ok, err = pcall(function() assert(conn:write(line)); assert(conn:flush()) end)
    if ok then
        last_sent = line
    else
        pcall(conn.close, conn)
        conn = nil
        print("snowhush: " .. tostring(err))
    end
end

local function start(kind, intensity)
    os.execute("mkdir -p '" .. SETTINGS:match("^(.*)/") .. "'")
    local f = io.open(SETTINGS, "w")
    if f then f:write(M.settings(kind, intensity, os.date("*t"))); f:close() end
    local child = require("pinnacle.process").command({
        cmd = { "snowhush" }, envs = { SNOWHUSH_PINNACLE_SOCKET = SOCKET }, unique = true,
    }):spawn()
    if state.day ~= today() then state.day, state.ran = today(), {} end
    state.ran[kind] = true -- tried, even if it didn't spawn: no retry storm
    if child and child.pid then
        state.run = { kind = kind, pid = child.pid, started = os.time(), hushed = false, day = today() }
        if conn then pcall(conn.close, conn) end
        conn, last_sent = nil, nil
    end
    save()
end

local function tick()
    local run = state.run
    local action = M.next(state, weather and weather.kind, today(), os.time(), run and alive(run.pid))
    if action == "forget" then
        state.run = nil; save()
    elseif action == "hush" then
        signal(run.pid, "SIGUSR1"); run.hushed = true; save()
    elseif action == "stop" then
        signal(run.pid, "SIGTERM"); state.run = nil; save()
        if conn then pcall(conn.close, conn) end
        conn = nil
    elseif action == "start" then
        start(weather.kind, weather.intensity)
    end
    if state.run then
        local ok, err = pcall(tell)
        if not ok then print("snowhush: " .. tostring(err)) end
    end
end

local running = false
local function loop_while_running()
    if running then return end
    running = true
    local loop = require("pinnacle.grpc.client").client.loop
    local cqueues = require("cqueues")
    loop:wrap(function()
        while true do
            local ok, err = pcall(tick)
            if not ok then print("snowhush: " .. tostring(err)) end
            if not state.run then break end
            cqueues.sleep(1)
        end
        running = false
    end)
end

function M.setup()
    load()
    require("rail.feed").on_change(function(name, frame)
        if name ~= "weather" then return end
        local kind, intensity = M.kind(frame)
        weather = kind and { kind = kind, intensity = intensity } or nil
        loop_while_running()
    end)
    -- a run that outlived the last config: pick it up again
    if state.run then loop_while_running() end
    local function now() if state.run then pcall(tell) end end
    require("pinnacle.window").connect_signal({ focused = now, created = now, destroyed = now })
    require("pinnacle.tag").connect_signal({ active = now })
end

return M
