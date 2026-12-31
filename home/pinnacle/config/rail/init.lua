-- One Snowcap rail per output, on the outer edge of each monitor.
-- Needs the local snowcap output patch (overlays/pinnacle.nix); without it the
-- output field is silently dropped and every rail lands on the focused output.
local Output = require("pinnacle.output")
local Tag = require("pinnacle.tag")
local Window = require("pinnacle.window")
local util = require("pinnacle.util")
local Layer = require("snowcap.layer")
local per_output = require("per_output")
local monitors = require("monitors")
local W = require("snowcap.widget")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop
local theme = require("rail.theme")
local view = require("rail.view")
local feed = require("rail.feed")
local modules = require("rail.modules")
local pips = require("rail.pips")
local popover = require("rail.popover")
local toast = require("rail.toast")
local sky = require("rail.sky")
local skyjob = require("rail.skyjob")
local glow = require("rail.glow")

local M = {}
local rails -- per_output registry, set in M.setup
local unfolded = {} -- folder id → true while its icons show; all closed after a reload
M.strengths = {} -- output name → { [module] = 0..1 }: how much of the rail's sky each popover shows

-- Percent (a multiple of 5) of the rail's sky a module's popover shows on this
-- output, or nil for none.
popover.sky_pct = function(name, output_name)
    local s = (M.strengths[output_name] or {})[name]
    local pct = s and math.floor(s * 100 / 5 + 0.5) * 5
    return pct and pct >= 5 and pct or nil
end

-- The popovers' copies of the sky, drawn before one is opened (the weather
-- card's own comes with its feed). skyjob makes each only once.
local function warm_skies(want, output_name)
    if not want then return end
    for name in pairs(M.strengths[output_name] or {}) do
        local pct = name ~= "weather" and popover.sky_pct(name, output_name)
        if pct then require("rail.skyjob").get(sky.card_job(want, pct)) end
    end
end

local CLOCK_ON = "right" -- the clock's side
local TAGS = {}
for i, t in ipairs(require("tags")) do TAGS[i] = t.name end

local colors = theme.colors(nil) -- replaced in M.setup with init.lua's palette
local logo -- the launcher button's picture, set in M.setup; nil (no button) until drmis has one
local flags = {} -- tag id → true: a window there sent a notification you haven't seen

-- Tag:windows() and Tag.get each fetch every window's or tag's properties, so
-- per-tag calls fan out to hundreds of round-trips per refresh. Instead: one
-- batched pass over the windows per refresh, shared by every rail, and one
-- batched name/active lookup per output.
local occupied -- set of tag ids holding a window; recomputed in M.refresh

local function occupied_now()
    local requests = {}
    for i, w in ipairs(Window.get_all()) do
        requests[i] = function() return w:tags() end
    end
    return view.occupied(util.batch(requests))
end

local function tag_model(output)
    local handles = output:tags()
    local requests = {}
    for i, t in ipairs(handles) do
        requests[i] = function() return { id = t.id, name = t:name(), active = t:active(), handle = t } end
    end
    occupied = occupied or occupied_now()
    return view.tag_list(TAGS, util.batch(requests), occupied)
end

local HOME = os.getenv("HOME") or ""
local CACHE = os.getenv("XDG_CACHE_HOME") or HOME .. "/.cache"
local rendering = {} -- face pictures being drawn, by path
local held = {} -- face kind -> the last picture drawn

-- the clock settings (welcome card, settings window, quantum_clock)
local function setting(name)
    local f = io.open(CACHE .. "/quantum_clock/" .. name)
    if not f then return nil end
    local s = f:read("a") or ""
    f:close()
    return (s:gsub("%s+$", ""))
end

-- The picture for a drawn face, or nil (digits) until ImageMagick has made it.
local function face_picture(t)
    local face = require("rail.face")
    local kind = face.kind(setting("face"))
    if kind == "glance" then return nil end
    local palette = {}
    for k, v in pairs(theme.fallback) do palette[k] = v end
    for k, v in pairs(theme.load_palette() or {}) do palette[k] = v end
    local dir = CACHE .. "/pinnacle-rail"
    local path = face.path(dir, kind, t.hour, t.min, palette)
    local ready = require("ui").image_ok(path)
    if not ready and not rendering[path] then
        rendering[path] = true
        loop:wrap(function()
            local ok, err = pcall(function()
                require("panel.net").capture(string.format(
                    "mkdir -p '%s' && magick -size %dx%d xc:none %s -depth 8 png:'%s.tmp' && mv '%s.tmp' '%s' && echo ok",
                    dir, face.SIZE, face.SIZE, face.draw(kind, t.hour, t.min, palette), path, path, path))
                if require("ui").image_ok(path) then M.refresh() end
            end)
            rendering[path] = nil
            if not ok then print("rail face: " .. tostring(err)) end
            -- a face that won't draw shows digits, not a stopped clock
            if not require("ui").image_ok(path) then held[kind] = nil end
        end)
    end
    return face.hold(held, kind, path, ready)
end

local function clock_model()
    local now = os.time()
    local t = os.date("*t", now)
    local ok, picture = pcall(face_picture, t)
    if not ok then print("rail face: " .. tostring(picture)) end
    return {
        face = ok and picture or nil,
        hh = require("rail.face").hour(t.hour, setting("24h") == "1"),
        mm = string.format("%02d", t.min),
        dow = os.date("%a", now),
        day = tostring(t.day),
        open = popover.open ~= nil and popover.open.name == "calendar",
    }
end

-- Only modules feeds.lua runs; without feeds.lua the rail is tags (and clock) only.
-- A rail alone on the desk (the other monitor off for streaming) carries both
-- sides' modules, or volume and network vanish with the left monitor.
local function status_model(side, alone)
    local names = modules.order[side] or {}
    if alone then
        names = {}
        for _, s in ipairs({ "left", "right" }) do
            for _, n in ipairs(modules.order[s]) do names[#names + 1] = n end
        end
    end
    local status = {}
    local hidden = require("look").hidden()
    for _, name in ipairs(names) do
        if not hidden[name] and modules.wanted(name, feed.defs)
            and modules.present(name, feed.latest[name]) then
            status[#status + 1] = {
                name = name,
                icon = modules.icon(name, feed.latest[name]),
                open = popover.open ~= nil and popover.open.name == name,
            }
        end
    end
    return modules.fold(status, unfolded)
end

-- The weather's sky on this rail (rail/sky.lua): the picture's path once made.
-- A missing one is made in the background, then the rails redraw; a failed
-- one waits a minute before the next try.
local function rail_sky(output, status)
    local frame = feed.latest.weather
    local want = type(frame) == "table" and type(frame.mood) == "table" and frame.mood.sky
    local anchor = want and sky.rail_anchor(theme.sizes, status)
    if not anchor then return nil end
    local size = output:logical_size()
    local job = size and sky.rail_job(want, theme.sizes.width - 1, size.height, anchor)
    if not job then return nil end
    return skyjob.get(job, M.refresh)
end

local GLOWS = (os.getenv("HOME") or "") .. "/.cache/pinnacle/glow"

-- The pictures behind each icon, resting and lit; an entry has none until both are made.
local function light(status)
    for _, entry in ipairs(status or {}) do
        local w, h, marks = view.marks(theme.sizes, entry)
        local rest = skyjob.get(glow.job(GLOWS, w, h, marks, colors.glow), M.refresh)
        local lit = skyjob.get(glow.job(GLOWS, w, h, marks, colors.accent, true), M.refresh)
        entry.halo = rest and lit and { rest = rest, lit = lit } or nil
    end
end

local function make(output)
    local side = monitors.side(output) or "left"

    local program = { output = output }
    function program:build()
        local tags = tag_model(self.output)
        for _, t in ipairs(tags) do
            -- you looked, or the window that sent it is gone
            if t.active or not t.occupied then flags[t.id] = nil end
            t.flagged = flags[t.id] == true
        end
        local alone = #Output.get_all_enabled() == 1
        local ok, status = pcall(status_model, side, alone)
        if not ok then print("rail status: " .. tostring(status)); status = nil end
        local lok, err = pcall(light, status)
        if not lok then print("rail glow: " .. tostring(err)) end
        self.model = {
            side = side,
            tags = tags,
            clock = M.clock_on(alone, monitors.side(output)) and clock_model() or nil,
            logo = logo,
            mid = require("tablet").applies(output),
            status = status,
            hot = self.model and self.model.hot,
        }
        local sok, path = pcall(rail_sky, self.output, status)
        if not sok then print("rail sky: " .. tostring(path)) end
        self.model.sky = sok and path or nil
        local want = feed.latest.weather
        want = type(want) == "table" and type(want.mood) == "table" and want.mood.sky
        local stok, strengths = pcall(function() return want and sky.strength(theme.sizes, status) or {} end)
        if not stok then print("rail strengths: " .. tostring(strengths)) end
        M.strengths[output.name] = stok and strengths or {}
        warm_skies(want, output.name)
    end
    function program:update(msg)
        -- hover only repaints: rebuilding for it would be wasted work
        if msg.enter then self.model.hot = msg.enter; return end
        if msg.exit then
            if self.model.hot == msg.exit then self.model.hot = nil end
            return
        end
        if msg.horizon then
            require("horizon").toggle(output)
        elseif msg.calendar then
            popover.toggle("calendar", output.name, side, self.model.mid and "middle" or "top")
            M.refresh()
        elseif msg.tag then
            require("outside").dismiss()
            for _, t in ipairs(self.model.tags) do
                if t.name == msg.tag then t.handle:switch_to() end
            end
        elseif msg.folder then
            unfolded[msg.folder] = not unfolded[msg.folder] or nil
            M.refresh()
        elseif msg.module then
            local key, section = modules.direct(msg.module), modules.panel(msg.module)
            if modules.session(msg.module) then
                popover.close()
                if M.open_session then M.open_session() end
            elseif section then
                if M.open_panel then M.open_panel(section) end
            elseif key then
                local cmd = (feed.defs[msg.module] or {})[key]
                if cmd then feed.run(cmd) end
            else
                popover.toggle(msg.module, output.name, side)
                M.refresh()
            end
        end
        self:build()
    end
    function program:view()
        local ok, def = pcall(view.rail, W, colors, theme.sizes, self.model)
        if ok then return def end
        print("rail view failed: " .. tostring(def))
        return view.broken(W, colors, theme.sizes)
    end

    program:build()
    return {
        program = program,
        anchor = side == "right" and Layer.anchor.RIGHT or Layer.anchor.LEFT,
        exclusive_zone = theme.sizes.width,
        keyboard_interactivity = Layer.keyboard_interactivity.NONE,
        layer = Layer.zlayer.TOP,
    }
end

-- Signals and the layout hook can fire in bursts; coalesce into one redraw.
-- Also re-places rails on replugged monitors (see per_output.lua).
local pending = false
function M.refresh()
    if pending then return end
    pending = true
    loop:wrap(function()
        cqueues.sleep(0.05)
        pending = false
        if not rails then return end
        -- uncaught, an error here would stop the config loop (see place.lua)
        local ok, err = pcall(function()
            occupied = occupied_now()
            rails.sync()
            rails.each(function(handle) handle:send_message({ refresh = true }) end)
        end)
        if not ok then print("rail refresh: " .. tostring(err)) end
    end)
end

local function str(v) return type(v) == "string" and v or "" end

-- note: a cairn item's { app, entry }. Flags the tags of matching windows
-- you can't see, then redraws.
function M.notify(note)
    loop:wrap(function()
        local ok, err = pcall(function()
            local requests = {}
            for i, w in ipairs(Window.get_all()) do
                requests[i] = function()
                    local ids = {}
                    for _, t in ipairs(w:tags()) do ids[#ids + 1] = t.id end
                    return { app_id = w:app_id(), on_active = w:is_on_active_tag(), tag_ids = ids }
                end
            end
            local windows = {}
            for _, w in pairs(util.batch(requests)) do windows[#windows + 1] = w end
            pips.flag(flags, windows, { app = str(note.app), entry = str(note.entry) })
        end)
        if not ok then print("rail notify: " .. tostring(err)) end
        M.refresh()
    end)
end

-- Look → Clock: one (the right rail, or the only one), both, off.
function M.clock_on(alone, side)
    local mode = require("look").get("clock")
    if mode == "off" then return false end
    return mode == "both" or alone or side == CLOCK_ON
end

-- Set by init.lua to the control panel's open_on, for icons and popover buttons
-- that open a panel section.
M.open_panel = nil
-- Set by init.lua to session.toggle, for the power icon.
M.open_session = nil

-- palette: init.lua's theme.load_palette() result, or nil for the fallback.
-- A keybind opening a module's popover, as a click on its icon would: on the
-- rail that carries it, or the only rail when one monitor is off.
function M.toggle(name)
    local enabled = Output.get_all_enabled()
    local target
    for _, o in ipairs(enabled) do
        local side = monitors.side(o) or "left"
        for _, n in ipairs(modules.order[side] or {}) do
            if n == name then target = { o.name, side } end
        end
    end
    if #enabled == 1 then target = { enabled[1].name, monitors.side(enabled[1]) or "left" } end
    if not target then return end
    popover.toggle(name, target[1], target[2])
    M.refresh()
end

function M.setup(palette)
    colors = theme.colors(palette)
    logo = palette and palette.LOGO
    popover.set_colors(colors)
    toast.setup(colors)
    popover.connect()
    popover.on_close = M.refresh
    popover.h24 = function() return setting("24h") == "1" end
    -- sqlch alone sends a frame a second while playing (position in the
    -- tooltip); a rebuild reassigns button ids and can drop a tag click, so only
    -- redraw when the icon itself changed. The popover redraws on its own.
    local shown = {}
    local seen_ids
    feed.on_change(function(name, frame)
        if name == "notification" then
            local notes
            notes, seen_ids = pips.fresh(seen_ids, frame)
            for _, n in ipairs(notes) do M.notify(n) end
            toast.update(frame)
        end
        local icon = modules.icon(name, frame)
        local parts = { tostring(icon.glyph), tostring(icon.value), tostring(icon.role),
            tostring(icon.value_role), tostring(icon.mark), tostring(modules.present(name, frame)) }
        local s = name == "weather" and type(frame.mood) == "table" and frame.mood.sky
        if type(s) == "table" then
            parts[#parts + 1] = table.concat({ tostring(s.family), tostring(s.intensity), tostring(s.colour) }, " ")
        end
        local key = table.concat(parts, "\0")
        if shown[name] == key then return end
        shown[name] = key
        M.refresh()
    end)
    -- a broken feeds.lua must still leave the 2a rail (tags and clock)
    local ok, err = pcall(feed.setup)
    if not ok then print("rail feeds: " .. tostring(err)) end
    rails = per_output(make)
    Tag.connect_signal({ active = function() M.refresh() end })

    loop:wrap(function()
        local shown
        while true do
            local ok, err = pcall(function()
                cqueues.sleep(2)
                -- on the minute, or when a clock setting changes
                local now = os.date("%H%M") .. tostring(setting("face")) .. tostring(setting("24h"))
                if now ~= shown then
                    shown = now
                    M.refresh()
                end
            end)
            if not ok then
                print("rail clock: " .. tostring(err))
                cqueues.sleep(60)
            end
        end
    end)
end

return M
