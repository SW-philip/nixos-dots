-- One open popover at a time, beside the rail at the bottom of its output.
local Layer = require("snowcap.layer")
local Output = require("pinnacle.output")
local W = require("snowcap.widget")
local cairn = require("rail.cairn")
local picker = require("rail.picker")
local net = require("panel.net")
local sections = require("panel.sections")
local Process = require("pinnacle.process")
local place = require("place")
local feed = require("rail.feed")
local markup = require("rail.markup")
local modules = require("rail.modules")
local view = require("rail.view")
local theme = require("rail.theme")
local sky = require("rail.sky")
local skyjob = require("rail.skyjob")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop

local ESCAPE = 0xff1b
-- open: { name, output, handle? }; on_close: set by rail/init.lua to redraw the rails.
-- tab: last tab shown per module, kept across opens.
-- cairn: the center's ui state; the filter lasts as long as the config runs.
-- flash: the weather card's lightning level (rail/sky.lua), 0 between strikes.
-- radar: the Radar tab's frame; past the last means the latest.
local M = { open = nil, on_close = nil, tab = {}, cairn = { filter = nil, expanded = {}, max_height = 480 },
    flash = 0, radar = math.huge }
local RADAR_STEP, RADAR_HOLD = 0.3, 5 -- seconds a frame; steps the latest frame lingers
local colors = theme.colors(nil)

function M.set_colors(c) colors = c end

-- Set by init.lua: opens a control-panel section (a button's panel field).
M.open_panel = nil

-- feeds.lua `open` / `closed`: commands run as this module's popover opens and
-- closes (cairn uses them to know the center is showing).
-- The weather popover's Radar tab: its index and frame count, or nil.
local function radar_tab(pop)
    for i, t in ipairs(type(pop) == "table" and type(pop.tabs) == "table" and pop.tabs or {}) do
        for _, b in ipairs(type(t) == "table" and type(t.blocks) == "table" and t.blocks or {}) do
            if type(b) == "table" and b.type == "radar" and type(b.frames) == "table" then return i, #b.frames end
        end
    end
end

-- pop with its radar block showing frame n (copies; the feed's frame is shared).
local function radar_at(pop, n)
    local i = radar_tab(pop)
    if not i then return pop end
    local out, tabs = {}, {}
    for k, v in pairs(pop) do out[k] = v end
    for j, t in ipairs(pop.tabs) do tabs[j] = t end
    local blocks = {}
    for j, b in ipairs(pop.tabs[i].blocks) do
        if type(b) == "table" and b.type == "radar" then
            local c = {}
            for k, v in pairs(b) do c[k] = v end
            c.frame = n
            b = c
        end
        blocks[j] = b
    end
    tabs[i] = { name = pop.tabs[i].name, blocks = blocks }
    out.tabs = tabs
    return out
end

local function hook(name, key)
    local cmd = (feed.defs[name] or {})[key]
    if not cmd then return end
    local ok, err = pcall(feed.run, cmd)
    if not ok then print("popover " .. name .. " " .. key .. ": " .. tostring(err)) end
end

local function redraw(token)
    if M.open == token and token.handle then pcall(token.handle.send_message, token.handle, { refresh = true }) end
end

-- A picker's state is read fresh; a read that a newer one overtook is dropped.
local function pick_read(token)
    token.seq = (token.seq or 0) + 1
    local seq = token.seq
    loop:wrap(function()
        local st = { errors = {} }
        local ok, err = pcall(net[token.name], st, {})
        if not ok then
            print("popover " .. token.name .. ": " .. tostring(err))
            st.errors[token.name] = "Couldn't read this: see the pinnacle log"
        end
        if seq ~= token.seq then return end
        token.st = st
        redraw(token)
    end)
end

local function pick_press(token, msg)
    local ui = token.ui
    local act = sections.press(msg, token.st or {}, ui)
    if not (act and act.sh) then return end
    if msg.act == "bt_connect" or msg.act == "bt_disconnect" then ui.busy = msg.mac end
    local child = Process.spawn({ "sh", "-c", act.sh })
    if not child then
        ui.joining, ui.rescanning, ui.busy, ui.failed = nil, nil, nil, "Couldn't start that"
        return
    end
    loop:wrap(function()
        local ok, ret = pcall(child.wait, child)
        local code = ok and type(ret) == "table" and ret.exit_code
        ui.joining, ui.rescanning, ui.busy = nil, nil, nil
        if code and code ~= 0 then ui.failed = "That didn't work (exit " .. tostring(code) .. ")" end
        pick_read(token)
    end)
end

-- Snowcap calls update for button presses (under pcall) and for send_message
-- (not under pcall), so this must not throw on a message it doesn't know.
local function program_for(name)
    local p = {}
    function p:update(msg)
        if type(msg) == "table" and type(msg.tab) == "number" then
            M.tab[name] = msg.tab
            if name == "weather" then M.radar = math.huge end -- the Radar tab opens on now
            return
        end
        if picker.names[name] and type(msg) == "table" and msg.act then
            local ok, err = pcall(function() if M.open then pick_press(M.open, msg) end end)
            if not ok then print("popover " .. name .. ": " .. tostring(err)) end
            return
        end
        if name == "notification" and type(msg) == "table" then
            if msg.filter ~= nil then M.cairn.filter = msg.filter or nil; return end
            if msg.expand then M.cairn.expanded[msg.expand] = true; return end
            if msg.cairn then
                local ok, err = pcall(function()
                    local args = cairn.command(msg, feed.latest.notification or {})
                    local cli = (feed.defs.notification or {}).cli
                    if args and cli then feed.run(cli .. " " .. args) end
                end)
                if not ok then print("popover cairn: " .. tostring(err)) end
                return
            end
        end
        if type(msg) ~= "table" or type(msg.action) ~= "number" then return end
        local ok, err = pcall(function()
            local b = modules.buttons(name, feed.defs[name])[msg.action]
            if b and b.panel then
                if M.open_panel then M.open_panel(b.panel) end
            elseif b then
                feed.run(b.cmd, function() feed.poke(name) end)
            end
        end)
        if not ok then print("popover " .. name .. ": " .. tostring(err)) end
    end
    function p:view()
        local ok, def = pcall(function()
            local overlay = nil
            if name ~= "weather" then
                local tok = M.open
                local want = type(feed.latest.weather) == "table" and type(feed.latest.weather.mood) == "table"
                    and feed.latest.weather.mood.sky
                local pct = tok and M.sky_pct and M.sky_pct(name, tok.output)
                overlay = want and pct and skyjob.get(sky.card_job(want, pct), function() redraw(tok) end) or nil
            end
            if name == "notification" then
                return cairn.center(W, colors, theme.sizes, feed.latest[name] or {}, M.cairn, os.time(), overlay)
            end
            if picker.names[name] then
                local o = M.open or {}
                return picker.view(W, colors, theme.sizes, name, o.st, o.ui or {}, M.tab[name], { action = 1 },
                    modules.head(name, feed.latest[name]), overlay)
            end
            local frame = feed.latest[name] or {}
            local C, B = colors, nil
            local pop = frame.popover
            if name == "weather" then
                pop = radar_at(pop, M.radar)
                local family = sky.read(frame)
                C = sky.dress(colors, frame.mood)
                B = sky.colors(sky.box(C), family, M.flash)
                overlay = type(frame.mood) == "table" and frame.mood.overlay or nil
            end
            if type(pop) == "table" then
                return view.panel(W, C, theme.sizes, pop, M.tab[name] or 1,
                    modules.buttons(name, feed.defs[name]), B, overlay, modules.head(name, frame))
            end
            local tooltip = type(frame.tooltip) == "string" and frame.tooltip or ""
            return view.popover(W, C, theme.sizes, markup.parse(tooltip),
                modules.buttons(name, feed.defs[name]), modules.head(name, frame), overlay)
        end)
        if ok then return def end
        print("popover view: " .. tostring(def))
        return view.broken(W, colors, theme.sizes)
    end
    return p
end

-- Lightning while a storm's weather card is open: one coroutine per open,
-- ending when that popover closes (token no longer current).
local function storm(token)
    loop:wrap(function()
        local ok, err = pcall(function()
            local function live() return M.open == token end
            local first = true
            while live() do
                cqueues.sleep(first and 1.5 or sky.gap()) -- a storm shows itself soon after opening
                first = false
                if not live() then break end
                if sky.read(feed.latest.weather) == "storm" and token.handle then
                    for _, step in ipairs(sky.strike()) do
                        if not live() then break end
                        M.flash = step[1]
                        token.handle:send_message({ refresh = true })
                        if step[2] > 0 then cqueues.sleep(step[2]) end
                    end
                end
            end
        end)
        if not ok then print("popover storm: " .. tostring(err)) end
    end)
end

-- The radar loop, while the weather card is open on its Radar tab: one
-- coroutine per open, like storm. Only a frame change redraws.
local function radar(token)
    loop:wrap(function()
        local ok, err = pcall(function()
            local hold = 0
            while M.open == token do
                cqueues.sleep(RADAR_STEP)
                if M.open ~= token then break end
                local tab, n = radar_tab((feed.latest.weather or {}).popover)
                if tab and M.tab.weather == tab and token.handle then
                    if M.radar >= n and hold < RADAR_HOLD then
                        hold = hold + 1
                    else
                        hold = 0
                        M.radar = M.radar >= n and 1 or M.radar + 1
                        token.handle:send_message({ refresh = true })
                    end
                end
            end
        end)
        if not ok then print("popover radar: " .. tostring(err)) end
    end)
end

function M.close()
    local o = M.open
    M.open = nil
    M.flash = 0
    M.radar = math.huge
    if o then hook(o.name, "closed") end
    if o and o.handle then
        local ok, err = pcall(o.handle.close, o.handle)
        if not ok then print("popover close: " .. tostring(err)) end
    end
    if o and M.on_close then M.on_close() end
end

-- side: "left" | "right" (the rail's side), output: output name.
function M.toggle(name, output, side)
    local was = M.open and M.open.name
    M.close()
    if was == name then return end
    local token = { name = name, output = output, ui = {} }
    M.open = token
    hook(name, "open")
    if picker.names[name] then pick_read(token) end
    if name == "notification" then
        M.cairn.expanded = {}
        local ok, size = pcall(function() return Output.get_by_name(output):logical_size() end)
        -- 60% of the output, less the card's own chrome (chips, bottom row, padding)
        M.cairn.max_height = ok and size and math.floor(size.height * 0.6) - 120 or 480
    end
    place({
        program = program_for(name),
        output = output,
        anchor = side == "right" and Layer.anchor.BOTTOM_RIGHT or Layer.anchor.BOTTOM_LEFT,
        exclusive_zone = "respect",
        keyboard_interactivity = Layer.keyboard_interactivity.ON_DEMAND,
        layer = Layer.zlayer.TOP,
    }, function(handle)
        if M.open ~= token then
            if handle then handle:close() end
            return
        end
        if not handle then
            hook(name, "closed")
            M.open = nil
            if M.on_close then M.on_close() end
            return
        end
        token.handle = handle
        redraw(token) -- a picker's read may have landed before there was a handle
        if name == "weather" then storm(token); radar(token) end
        handle:on_key_press(function(_, key)
            if key ~= ESCAPE or M.open ~= token then return end
            local ok, err = pcall(M.close)
            if not ok then print("popover escape: " .. tostring(err)) end
        end)
    end)
end

-- Pinnacle closes the layer itself when its output goes; just forget it.
-- Called from rail's setup, not at load: connecting a signal for the first time yields, and a
-- yield inside require is a C-call boundary (it crashed the config on a fresh home).
function M.connect()
    Output.connect_signal({
        disconnect = function(output)
            if not M.open or M.open.output ~= output.name then return end
            hook(M.open.name, "closed")
            M.open = nil
            if M.on_close then
                local ok, err = pcall(M.on_close)
                if not ok then print("popover disconnect: " .. tostring(err)) end
            end
        end,
    })
end

-- Live redraw while open.
feed.on_change(function(name)
    local o = M.open
    if not (o and o.handle and o.name == name) then return end
    if picker.names[name] then pick_read(o) else o.handle:send_message({ refresh = true }) end
end)

return M
