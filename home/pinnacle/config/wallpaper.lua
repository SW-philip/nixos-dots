-- Background layer per output. Look → Wallpaper (look.lua) picks what it shows:
--   sun:   a picture from the theme's set (drmis caches it in ~/.local/state/wallpaper-set,
--          darkest first), chosen by the sun at the weather module's location (sun.lua)
--   theme: drmis's current wallpaper, or a split pair (wallpaper-<slug>-{left,right}.png,
--          cached as wallpaper-cache-{left,right}.png) across exactly two outputs
--   solid: the palette's PIT
-- A change fades (or zooms, or cuts) in on a second layer above the old one, which closes
-- when it's done: Snowcap has no stack widget to layer two images in one surface.
-- Spec: docs/superpowers/specs/2026-12-04-pinnacle-look-design.md
local Layer = require("snowcap.layer")
local W = require("snowcap.widget")
local Output = require("pinnacle.output")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop
local place = require("place")
local monitors = require("monitors")
local look = require("look")
local sun = require("sun")
local theme = require("rail.theme")

local HOME = os.getenv("HOME") or ""
local STATE = HOME .. "/.local/state/"
local SET = STATE .. "wallpaper-set/"
local LOCATION = HOME .. "/.config/waybar/weather_location.json"
local FRAMES, DURATION, ZOOM = 30, 1.5, 0.06
local STAGGER = 4 -- seconds between the left and right monitor changing

local M = { now = os.time, status = {} }
local pit = theme.colors(nil).rail

-- Snowcap panics (taking the compositor with it) on an image it can't load, and a fresh
-- home (ghost) can name a wallpaper that isn't written yet.
local function readable(path)
    if not path or path == "" then return nil end
    local img = io.open(path, "rb")
    if not img then return nil end
    img:close()
    return path
end

local function slurp(path)
    local f = io.open(path)
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function theme_wallpaper()
    local s = slurp(STATE .. "wallpaper")
    return readable(s and s:match("^[^\n]*"))
end

-- The set, darkest first; pictures that went missing are left out.
function M.set()
    local ok, index = pcall(dofile, SET .. "index.lua")
    local out = {}
    if not ok or type(index) ~= "table" then return out end
    for _, e in ipairs(index) do
        if type(e) == "table" and type(e.file) == "string" and readable(SET .. e.file) then
            out[#out + 1] = { file = e.file, path = SET .. e.file, luma = e.luma }
        end
    end
    return out
end

function M.location() return sun.location(slurp(LOCATION)) end

-- enabled outputs, leftmost first, with their x
local function by_position(outputs)
    local list = {}
    for _, o in ipairs(outputs) do
        local loc = o:loc()
        list[#list + 1] = { output = o, x = loc and loc.x or 0 }
    end
    table.sort(list, function(a, b) return a.x < b.x end)
    return list
end

-- output name → { key, path? , solid? }, and M.status for the Look page.
function M.targets(outputs)
    local wanted = look.get("wallpaper")
    local status = { wanted = wanted, mode = wanted, shown = {} }
    local ordered = by_position(outputs)
    local out = {}
    local function put(name, path, file)
        out[name] = { key = path, path = path }
        status.shown[name] = file or path:match("[^/]+$")
    end

    if wanted == "sun" then
        local set = M.set()
        local lat, lon, place_name = M.location()
        status.set, status.place = set, place_name
        status.lat, status.lon = lat, lon
        if #set == 0 then
            status.mode, status.reason = "theme", "No wallpaper set yet: switch theme once to build it"
        elseif not lat then
            status.mode, status.reason = "theme", "No weather location chosen"
        else
            local f, rising = sun.fraction(M.now(), lat, lon)
            local p = sun.picks(f, rising, #set)
            status.fraction, status.rising, status.picks = f, rising, p
            if #ordered == 1 then
                local i = monitors.is_desktop() and p.lone or p.left
                put(ordered[1].output.name, set[i].path, set[i].file)
            else
                for k, e in ipairs(ordered) do
                    -- left, right, then on round the set
                    local i = k == 1 and p.left or k == 2 and p.right or ((p.left + k - 2) % #set) + 1
                    put(e.output.name, set[i].path, set[i].file)
                end
            end
            return out, status
        end
    end
    if status.mode == "solid" then
        for _, e in ipairs(ordered) do
            out[e.output.name] = { key = "solid", solid = true }
            status.shown[e.output.name] = "solid"
        end
        return out, status
    end
    local main = theme_wallpaper()
    local pair = #ordered == 2 and readable(STATE .. "wallpaper-cache-left.png")
        and readable(STATE .. "wallpaper-cache-right.png")
    for k, e in ipairs(ordered) do
        local path = pair and (STATE .. "wallpaper-cache-" .. (k == 1 and "left" or "right") .. ".png") or main
        if path then put(e.output.name, path) end
    end
    if not main and not pair and not status.reason then status.reason = "No theme wallpaper found" end
    return out, status
end

local function ease(t) return t * t * (3 - 2 * t) end

local function program(target, style)
    local p = { t = style == "cut" and 1 or 0 }
    function p:update(msg)
        if type(msg) == "table" and type(msg.t) == "number" then self.t = msg.t end
    end
    function p:view()
        local a = ease(self.t)
        if target.solid then
            return W.container({ width = W.length.Fill, height = W.length.Fill,
                style = { background = { color = { red = pit.red, green = pit.green, blue = pit.blue, alpha = a } } },
                child = W.column({ children = {} }) })
        end
        return W.container({
            width = W.length.Fill,
            height = W.length.Fill,
            child = W.Image({
                handle = { path = target.path },
                width = W.length.Fill,
                height = W.length.Fill,
                content_fit = W.image.content_fit.COVER,
                opacity = a,
                scale = style == "zoom" and (1 + ZOOM * (1 - a)) or nil,
            }),
        })
    end
    return p
end

-- name → { key, handle, stale = {handles to close once the next one is in}, gen }
local layers = {}

local function drop(name)
    local o = layers[name]
    layers[name] = nil
    if not o then return end
    for _, h in ipairs(o.stale) do pcall(h.close, h) end
    if o.handle then pcall(o.handle.close, o.handle) end
end

local function show(name, target, animate)
    local o = layers[name]
    if not o then
        o = { stale = {}, gen = 0 }
        layers[name] = o
    end
    if o.key == target.key then return end
    if target.path and not readable(target.path) then return end
    o.key, o.gen = target.key, o.gen + 1
    local gen = o.gen
    local style = (animate and o.handle) and look.get("transition") or "cut"
    place({
        program = program(target, style),
        output = name,
        anchor = Layer.anchor.TOP_LEFT,
        exclusive_zone = "ignore",
        keyboard_interactivity = Layer.keyboard_interactivity.NONE,
        layer = Layer.zlayer.BACKGROUND,
    }, function(handle)
        if layers[name] ~= o or o.gen ~= gen then
            if handle then handle:close() end -- superseded or unplugged while placing
            return
        end
        if not handle then o.key = nil; return end
        if o.handle then o.stale[#o.stale + 1] = o.handle end
        o.handle = handle
        local function settle()
            if o.handle ~= handle then return end -- a newer one owns the stale list now
            for _, h in ipairs(o.stale) do pcall(h.close, h) end
            o.stale = {}
        end
        if style == "cut" then return settle() end
        loop:wrap(function()
            for i = 1, FRAMES do
                cqueues.sleep(DURATION / FRAMES)
                if o.handle ~= handle then return end
                pcall(handle.send_message, handle, { t = i / FRAMES })
            end
            settle()
        end)
    end)
end

local seen = "" -- enabled output names, to notice one switched off or on between ticks

-- Re-pick and show. animate: transition what changed (else cut, as at startup).
function M.sync(animate)
    local ok, err = pcall(function()
        local outputs = Output.get_all_enabled()
        local names = {}
        for _, o in ipairs(outputs) do names[#names + 1] = o.name end
        table.sort(names)
        local now = table.concat(names, " ")
        -- a layer on an output switched off is gone without a signal
        for name in pairs(layers) do
            if not (" " .. now .. " "):find(" " .. name .. " ", 1, true) then drop(name) end
        end
        seen = now
        local targets, status = M.targets(outputs)
        M.status = status
        local ordered = by_position(outputs)
        for k, e in ipairs(ordered) do
            local name, target = e.output.name, targets[e.output.name]
            if target then
                local fresh = layers[name] == nil
                if k == 2 and animate and not fresh then
                    loop:wrap(function()
                        cqueues.sleep(STAGGER)
                        pcall(show, name, target, true)
                    end)
                else
                    show(name, target, animate and not fresh)
                end
            end
        end
    end)
    if not ok then print("wallpaper: " .. tostring(err)) end
end

-- Today's windows for the first monitor's picture, for the Look page.
function M.schedule()
    local set, lat, lon = M.set(), M.location()
    if #set == 0 or not lat then return nil end
    local d = os.date("*t", M.now())
    local midnight = os.time({ year = d.year, month = d.month, day = d.day, hour = 0, min = 0, sec = 0 })
    return sun.schedule(midnight, lat, lon, #set), set
end

function M.setup(palette)
    pit = theme.colors(palette).rail
    M.sync(false)
    Output.connect_signal({
        disconnect = function(output) drop(output.name) end,
        focused = function() M.sync(true) end,
        move = function() M.sync(true) end,
    })
    -- the sun once a minute; a monitor switched on or off within ten seconds
    loop:wrap(function()
        local beat = 0
        while true do
            cqueues.sleep(10)
            beat = beat + 1
            local ok, err = pcall(function()
                local names = {}
                for _, o in ipairs(Output.get_all_enabled()) do names[#names + 1] = o.name end
                table.sort(names)
                if beat % 6 == 0 or table.concat(names, " ") ~= seen then M.sync(true) end
            end)
            if not ok then print("wallpaper tick: " .. tostring(err)) end
        end
    end)
end

return M
