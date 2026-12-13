-- Where sqlch-gui windows go and how their positions are remembered.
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

M.DEFAULT_W = 320

-- Panes dock beside the player, never under it: a stack below it runs off the
-- screen and the lower panes become hard to reach. Each new pane takes the
-- side with fewer panes (right on a tie) and stacks down from the player's top.
function M.default_place(name, size, player, open)
    if not player then return nil end
    local width = (size and size[1]) or M.DEFAULT_W
    local pcx = player.x + player.w / 2
    local count = { left = 0, right = 0 }
    local bottom = { left = player.y, right = player.y }
    for _, o in ipairs(open) do
        local side = (o.rect.x + o.rect.w / 2) < pcx and "left" or "right"
        count[side] = count[side] + 1
        bottom[side] = math.max(bottom[side], o.rect.y + o.rect.h)
    end
    if count.right <= count.left then return player.x + player.w, bottom.right end
    return player.x - width, bottom.left
end

-- True when a rect sits below the player and overlaps its columns.
local function under(r, player)
    return player and r.y >= player.y + player.h - 1
        and r.x < player.x + player.w and r.x + r.w > player.x
end

-- Pure: geometry for a new pane, or nil to leave Pinnacle's own placement.
-- The player is never resized (its size is its content), so it gets a position only.
function M.plan(title, saved, outputs, player, open)
    local name = M.name(title)
    if not name then return nil end
    local r = saved[title] and M.clamp(saved[title], outputs)
    if r and name ~= "player" and under(r, player) then r = nil end
    if r then
        if name == "player" then return { x = r.x, y = r.y } end
        return { x = r.x, y = r.y, width = r.w, height = r.h }
    end
    if name == "player" then return nil end
    local size = saved[title] and { saved[title].w, saved[title].h }
    local x, y = M.default_place(name, size, player, open)
    if not x then return nil end
    local fit = M.clamp({ x = x, y = y, w = (size and size[1]) or M.DEFAULT_W, h = (size and size[2]) or 1 }, outputs)
    if fit then x, y = fit.x, fit.y end
    return { x = x, y = y }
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
                M.update(last, title, w:loc(), w:size())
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

    local function outputs()
        local out = {}
        for _, o in ipairs(Output.get_all()) do
            local loc, size = o:loc(), o:logical_size()
            if loc and size then
                out[#out + 1] = { x = loc.x, y = loc.y, w = size.width, h = size.height }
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
