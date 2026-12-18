-- The weather map's running state: the pictures fetched, which the popover's still map
-- (map.STILL) and the big map share, and the big map's picked layers and frame on show.
local cjson = require("cjson")
local cqueues = require("cqueues")
local map = require("rail.map")
local spawn = require("rail.spawn")
local feed = require("rail.feed")
local loop = require("pinnacle.grpc.client").client.loop

local PATH = (os.getenv("HOME") or "") .. "/.local/state/pinnacle-map"
local STEP, HOLD = 0.3, 5 -- seconds a frame; steps the latest frame lingers
local LIVE, REST = 15, 300 -- seconds between fetches, with and without something that moves

-- frame: the one the big map shows; past the last means the latest.
local M = { frame = math.huge }
local state            -- map.parse's table
local dir, pics = nil, {} -- the fetched layers, and the location's cache they belong to
local busy, failed = {}, {}
local running, again = false, nil

local function current()
    if not state then
        local f = io.open(PATH)
        state = map.parse(f and f:read("a") or nil)
        if f then f:close() end
    end
    return state
end

-- The radar tab of a weather popover: its index and its radar block, or nil.
function M.tab(pop)
    for i, t in ipairs(type(pop) == "table" and type(pop.tabs) == "table" and pop.tabs or {}) do
        for _, b in ipairs(type(t) == "table" and type(t.blocks) == "table" and t.blocks or {}) do
            if type(b) == "table" and b.type == "radar" and type(b.frames) == "table" then return i, b end
        end
    end
end

local function block()
    local _, b = M.tab((feed.latest.weather or {}).popover)
    return b
end

-- A copy of b with what map.lua needs to draw it: the latest frame under layers, and in
-- the big map (frame given) that frame. A feed from before layers existed gets no more.
local function dressed(b, layers, frame)
    if b.dir ~= dir then dir, pics, failed = b.dir, {}, {} end -- another location
    local out = {}
    for k, v in pairs(b) do out[k] = v end
    out.map = { frame = frame }
    if type(b.layers) == "table" then
        out.map = { frame = frame, state = layers, pics = pics, busy = busy, failed = failed }
    end
    return out
end

-- The radar block ready for the big map, or nil.
function M.block()
    local b = block()
    return b and #b.frames > 0 and dressed(b, current(), M.frame) or nil
end

-- pop with its radar block dressed for the still map (copies; the feed's frame is shared).
function M.dress(pop)
    local i, b = M.tab(pop)
    if not i then return pop end
    local out, tabs, blocks = {}, {}, {}
    for k, v in pairs(pop) do out[k] = v end
    for j, t in ipairs(pop.tabs) do tabs[j] = t end
    for j, e in ipairs(tabs[i].blocks) do blocks[j] = e == b and dressed(b, map.STILL) or e end
    tabs[i] = { name = tabs[i].name, blocks = blocks }
    out.tabs = tabs
    return out
end

-- Brings a state's layers up to date, one redraw per layer as it lands. One fetch at a
-- time; one asked for meanwhile starts when it ends.
function M.fetch(layers, redraw)
    local b = block()
    if not (b and type(b.layers) == "table") then return end
    if running then again = { layers, redraw }; return end
    running = true
    loop:wrap(function()
        local ok, err = pcall(function()
            local ids = map.needs(layers)
            for _, id in ipairs(ids) do busy[id] = true end
            local pid, out = spawn.spawn("exec waybar-weather-radar-cache --layers " .. table.concat(ids, ","))
            if not pid then error(out, 0) end
            for line in out:lines() do
                local read, l = pcall(cjson.decode, line)
                if read and type(l) == "table" and type(l.id) == "string" then
                    busy[l.id], failed[l.id] = nil, l.error and true or nil
                    -- a fetch begun before the location changed is for the old map
                    local here = type(l.big) == "string" and dir and l.big:sub(1, #dir + 1) == dir .. "/"
                    local new = here and (pics[l.id] or {}).big ~= l.big
                    if here then pics[l.id] = l end
                    if new or l.error then redraw() end
                end
            end
            out:close()
            spawn.reap(pid)
        end)
        if not ok then print("radar fetch: " .. tostring(err)) end
        running, busy = false, {}
        local next_one = again
        again = nil
        if next_one then M.fetch(next_one[1], next_one[2]) end
    end)
end

-- msg.map: "pick" switches layer msg.id in the big map.
function M.press(msg, redraw)
    local picked = msg.map == "pick" and map.pick(current(), msg.id)
    if not picked then return end
    state = picked
    failed[msg.id] = nil
    local f, err = io.open(PATH, "w")
    if f then f:write(map.serialize(state), "\n"); f:close() else print("radar: " .. tostring(err)) end
    redraw() -- a toggle or an already-cached layer fetches nothing new, so nothing else would redraw
    M.fetch(state, redraw)
end

-- Keeps the still map's layers fresh until showing() is nil; false: another tab is open.
function M.still(showing, redraw)
    loop:wrap(function()
        local ok, err = pcall(function()
            local due = 0
            while true do
                local on = showing()
                if on == nil then return end
                local now = cqueues.monotime()
                if on and now >= due then due = now + REST; M.fetch(map.STILL, redraw) end
                cqueues.sleep(STEP)
            end
        end)
        if not ok then print("radar: " .. tostring(err)) end
    end)
end

-- Plays the frames and keeps the picked layers fresh while showing(). Only a change redraws.
function M.run(showing, redraw)
    loop:wrap(function()
        local ok, err = pcall(function()
            local hold, due = 0, 0
            while showing() do
                local b, now = block(), cqueues.monotime()
                if now >= due then
                    due = now + (map.live(current()) and LIVE or REST)
                    M.fetch(current(), redraw)
                end
                local n = b and #b.frames or 0
                if n == 0 or (type(b.layers) == "table" and not current().on.rain) then
                    if M.frame ~= math.huge then M.frame = math.huge; redraw() end
                elseif M.frame >= n and hold < HOLD then
                    hold = hold + 1
                else
                    hold = 0
                    M.frame = M.frame >= n and 1 or M.frame + 1
                    redraw()
                end
                cqueues.sleep(STEP)
            end
        end)
        if not ok then print("radar: " .. tostring(err)) end
    end)
end

return M
