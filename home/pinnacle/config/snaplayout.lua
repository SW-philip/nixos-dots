-- Where sqlch-gui windows go, and what is remembered of them: the player's
-- position and each pane's size.
-- Panes can't position themselves under Wayland, and Pinnacle has no session
-- restore, so the config does both. Pure helpers first, compositor glue below.
local M = {}

M.PREFIX = "sqlch-gui "
M.ORDER = { "player", "radio", "playlist", "visualizer", "accounts" }

function M.name(title)
    if type(title) == "string" then return title:match("^sqlch%-gui (.+)$") end
end

function M.encode(map)
    local keys = {}
    for k in pairs(map) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do
        local r = map[k]
        out[#out + 1] = string.format("%s\t%d %d %d %d", k, r.x, r.y, r.w, r.h)
    end
    return table.concat(out, "\n") .. (#out > 0 and "\n" or "")
end

function M.decode(text)
    local map = {}
    for line in tostring(text or ""):gmatch("[^\n]+") do
        local title, x, y, w, h = line:match("^(sqlch%-gui [^\t]+)\t(-?%d+) (-?%d+) (-?%d+) (-?%d+)$")
        if title then map[title] = { x = tonumber(x), y = tonumber(y), w = tonumber(w), h = tonumber(h) } end
    end
    return map
end

function M.clamp(r, outputs)
    local cx, cy = r.x + r.w / 2, r.y + r.h / 2
    for _, o in ipairs(outputs) do
        if cx >= o.x and cx < o.x + o.w and cy >= o.y and cy < o.y + o.h then
            local x = math.max(o.x, math.min(r.x, o.x + o.w - r.w))
            local y = math.max(o.y, math.min(r.y, o.y + o.h - r.h))
            return { x = x, y = y, w = r.w, h = r.h }
        end
    end
end

M.DEFAULT_W, M.DEFAULT_H = 320, 520
local TOUCH = 4 -- px between edges that still count as docked

-- The first free spot in the columns running out from the player on one side,
-- and how many panes are docked there. A column stacks down from the player's
-- top while there is room, then the next one starts beyond it.
local function free_spot(side, w, h, player, open, area)
    local dir = side == "right" and 1 or -1
    local function near(r) return dir == 1 and r.x or r.x + r.w end
    local function far(r) return dir == 1 and r.x + r.w or r.x end
    local edge, docked = far(player), 0
    while true do
        local bottom, out = player.y, edge
        for _, o in ipairs(open) do
            local r = o.rect
            if math.abs(near(r) - edge) <= TOUCH then
                docked = docked + 1
                bottom = math.max(bottom, r.y + r.h)
                if (far(r) - out) * dir > 0 then out = far(r) end
            end
        end
        local x = dir == 1 and edge or edge - w
        if area and (x < area.x or x + w > area.x + area.w) then return nil, nil, docked end
        if out == edge or not area or bottom + h <= area.y + area.h then return x, bottom, docked end
        edge = out
    end
end

-- Panes dock beside the player, never under it: a stack below it runs off the
-- screen and the lower panes become hard to reach. Each new pane takes the
-- side with fewer panes (right on a tie), or the other when that one is full.
function M.default_place(size, player, open, area)
    if not player then return nil end
    local w, h = (size and size[1]) or M.DEFAULT_W, (size and size[2]) or M.DEFAULT_H
    local rx, ry, right = free_spot("right", w, h, player, open, area)
    local lx, ly, left = free_spot("left", w, h, player, open, area)
    if rx and (right <= left or not lx) then return rx, ry end
    if lx then return lx, ly end
    return player.x + player.w, player.y -- no room at all; the caller clamps
end

-- The output holding the centre of r, or nil.
local function output_of(r, outputs)
    local cx, cy = r.x + r.w / 2, r.y + r.h / 2
    for _, o in ipairs(outputs) do
        if cx >= o.x and cx < o.x + o.w and cy >= o.y and cy < o.y + o.h then return o end
    end
end

-- A pane that was maximized is remembered filling its output; reopened as a
-- plain float at that size there would be nothing to restore it to.
local function fills(r, outputs)
    for _, o in ipairs(outputs) do
        if r.w >= o.w * 0.9 and r.h >= o.h * 0.9 then return true end
    end
end

-- Pure: geometry for a new window, or nil to leave Pinnacle's own placement.
-- The player reopens where it was, but is never resized (its size is its
-- content). Panes keep their size and always dock to the player.
function M.plan(title, saved, outputs, player, open)
    local name = M.name(title)
    if not name then return nil end
    local r = saved[title]
    if name == "player" then
        r = r and M.clamp(r, outputs)
        return r and { x = r.x, y = r.y }
    end
    if r and fills(r, outputs) then r = nil end
    local size = { r and r.w or M.DEFAULT_W, r and r.h or player and player.h or M.DEFAULT_H }
    local x, y = M.default_place(size, player, open, player and output_of(player, outputs))
    if not x then return nil end
    local fit = M.clamp({ x = x, y = y, w = size[1], h = size[2] }, outputs)
    if fit then x, y = fit.x, fit.y end
    return { x = x, y = y, width = r and r.w, height = r and r.h }
end

-- Pure: record a live window's rect in last; true if it is a sqlch pane with geometry.
function M.update(last, title, loc, size)
    if not (M.name(title) and loc and size) then return false end
    last[title] = { x = loc.x, y = loc.y, w = size.width, h = size.height }
    return true
end

-- Pure: the text to write, or nil when it matches what was last written.
function M.changed(last, written)
    local text = M.encode(last)
    if text ~= written then return text end
end

function M.setup()
    local Window = require("pinnacle.window")
    local Output = require("pinnacle.output")
    local cqueues = require("cqueues")
    local loop = require("pinnacle.grpc.client").client.loop
    local rules, monitors, theme = require("rules"), require("monitors"), require("rail.theme")

    local state = os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state")
    local dir = state .. "/sqlch"
    local path = dir .. "/layout.txt"

    local written
    do
        local f = io.open(path)
        written = f and f:read("a") or ""
        if f then f:close() end
    end
    -- Seeded from the file so a hidden pane's entry survives every rewrite.
    -- destroyed fires after the window's geometry is gone, so the sampler keeps
    -- this cache current and the close handler only flushes it.
    local last = M.decode(written)

    local function flush()
        local text = M.changed(last, written)
        if not text then return end
        local ok, stat = pcall(require, "posix.sys.stat")
        if ok then
            stat.mkdir(state, 448) -- EEXIST is fine
            stat.mkdir(dir, 448)
        end
        local f, err = io.open(path .. ".tmp", "w")
        if not f then return print("snaplayout: " .. tostring(err)) end
        f:write(text)
        f:close()
        local moved, merr = os.rename(path .. ".tmp", path)
        if not moved then return print("snaplayout: " .. tostring(merr)) end
        written = text
    end

    -- Returns how many sqlch windows exist; a pane on a hidden tag may have no
    -- geometry but still keeps the sampler alive.
    local function sample()
        local n = 0
        for _, w in ipairs(Window.get_all()) do
            local title = w:title()
            if M.name(title) then
                n = n + 1
                if not (w:maximized() or w:fullscreen()) then
                    M.update(last, title, w:loc(), w:size())
                end
            end
        end
        return n
    end

    -- One sampler at most; an error escaping a loop:wrap coroutine stops the
    -- whole config loop, so every tick is pcall'd and failure ends the sampler.
    local sampling = false
    local function start_sampler()
        if sampling then return end
        sampling = true
        loop:wrap(function()
            while true do
                cqueues.sleep(2)
                local ok, n = pcall(function()
                    local n = sample()
                    flush()
                    return n
                end)
                if not ok then print("snaplayout: " .. tostring(n)) end
                if not ok or n == 0 then break end
            end
            sampling = false
        end)
    end

    -- Less the rail, so a pane never docks underneath it.
    local function outputs()
        local out = {}
        for _, o in ipairs(Output.get_all()) do
            local loc, size = o:loc(), o:logical_size()
            if loc and size then
                local a = rules.usable(loc, size, monitors.side(o) or "left", theme.sizes.width, 0)
                out[#out + 1] = { x = a.x, y = a.y, w = a.width, h = a.height }
            end
        end
        return out
    end

    local function place(w)
        local title = w:title()
        if not M.name(title) then return end
        local player, open = nil, {}
        for _, o in ipairs(Window.get_all()) do
            local t = o.id ~= w.id and o:title()
            local name = t and M.name(t)
            local loc, size = name and o:loc(), name and o:size()
            if loc and size then
                local rect = { x = loc.x, y = loc.y, w = size.width, h = size.height }
                if name == "player" then player = rect else open[#open + 1] = { name = name, rect = rect } end
            end
        end
        local geo = M.plan(title, last, outputs(), player, open)
        if geo then w:set_geometry(geo) end
        start_sampler()
    end

    Window.add_window_rule(function(w)
        local ok, err = pcall(place, w)
        if not ok then print("snaplayout: " .. tostring(err)) end
    end)
    Window.connect_signal({ destroyed = function(_, title)
        if not M.name(title) then return end
        local ok, err = pcall(flush)
        if not ok then print("snaplayout: " .. tostring(err)) end
    end })
    -- After a config reload sqlch may already be open.
    start_sampler()
end

return M
