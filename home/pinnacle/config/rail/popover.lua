-- One open popover at a time, beside the rail at the bottom of its output.
local Layer = require("snowcap.layer")
local Output = require("pinnacle.output")
local W = require("snowcap.widget")
local cairn = require("rail.cairn")
local calendar = require("rail.calendar")
local picker = require("rail.picker")
local net = require("panel.net")
local sections = require("panel.sections")
local Process = require("pinnacle.process")
local place = require("place")
local outside = require("outside")
local feed = require("rail.feed")
local markup = require("rail.markup")
local modules = require("rail.modules")
local view = require("rail.view")
local songs = require("rail.songs")
local theme = require("rail.theme")
local sky = require("rail.sky")
local skyjob = require("rail.skyjob")
local radar = require("rail.radar")
local bigmap = require("rail.bigmap")
local cqueues = require("cqueues")
local loop = require("pinnacle.grpc.client").client.loop

local ESCAPE = 0xff1b
-- open: { name, output, handle? }; on_close: set by rail/init.lua to redraw the rails.
-- tab: last tab shown per module, kept across opens.
-- cairn: the center's ui state; the filter lasts as long as the config runs.
-- flash: the weather card's lightning level (rail/sky.lua), 0 between strikes.
local M = { open = nil, on_close = nil, tab = {}, cairn = { filter = nil, expanded = {}, max_height = 480 },
    flash = 0 }
local colors = theme.colors(nil)

function M.set_colors(c) colors = c; bigmap.set_colors(c) end

-- Set by rail/init.lua: whether the clock runs on 24 hours.
M.h24 = nil
-- Set by init.lua: opens a control-panel section (a button's panel field).
M.open_panel = nil

-- feeds.lua `open` / `closed`: commands run as this module's popover opens and
-- closes (cairn uses them to know the center is showing).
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
            return
        end
        if name == "calendar" then
            if type(msg) ~= "table" or not msg.cal or not M.open then return end
            local ok, err = pcall(calendar.press, M.open.ui, msg.cal)
            if not ok then print("popover calendar: " .. tostring(err)) end
            return
        end
        if name == "weather" and type(msg) == "table" and msg.map == "big" then
            local token = M.open
            local ok, err = pcall(function()
                local output = token and token.output
                M.close()
                if output then bigmap.open(output) end
            end)
            if not ok then print("popover map: " .. tostring(err)) end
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
                    local frame = feed.latest.notification or {}
                    require("rail.raise")(msg, frame)
                    local args = cairn.command(msg, frame)
                    local cli = (feed.defs.notification or {}).cli
                    if args and cli then feed.run(cli .. " " .. args) end
                end)
                if not ok then print("popover cairn: " .. tostring(err)) end
                return
            end
        end
        if name == "music" and type(msg) == "table" and msg.play then
            local ok, err = pcall(function()
                local cmd = songs.command(msg, feed.defs.music)
                if cmd then feed.run(cmd, function() feed.poke(name) end) end
            end)
            if not ok then print("popover songs: " .. tostring(err)) end
            return
        end
        if type(msg) ~= "table" or type(msg.action) ~= "number" then return end
        local ok, err = pcall(function()
            local b = modules.buttons(name, feed.defs[name], feed.latest[name])[msg.action]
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
            if name == "calendar" then
                local ui = M.open and M.open.ui
                if not (ui and ui.day) then ui = calendar.open() end
                return calendar.view(W, colors, theme.sizes, ui, os.date("%Y-%m-%d"), M.h24 and M.h24())
            end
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
                pop = radar.dress(pop)
                local family = sky.read(frame)
                C = sky.dress(colors, frame.mood)
                B = sky.colors(sky.box(C), family, M.flash)
                overlay = type(frame.mood) == "table" and frame.mood.overlay or nil
            end
            if name == "music" and type(frame.lists) == "table" and frame.lists[1] then
                return view.songs(W, C, theme.sizes, frame, M.tab[name], modules.buttons(name, feed.defs[name], frame),
                    modules.head(name, frame), overlay)
            end
            if type(pop) == "table" then
                return view.panel(W, C, theme.sizes, pop, M.tab[name] or 1,
                    modules.buttons(name, feed.defs[name]), B, overlay, modules.head(name, frame))
            end
            local tooltip = type(frame.tooltip) == "string" and frame.tooltip or ""
            return view.popover(W, C, theme.sizes, markup.parse(tooltip),
                modules.buttons(name, feed.defs[name], frame), modules.head(name, frame), overlay)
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

function M.close()
    local o = M.open
    M.open = nil
    M.flash = 0
    if o then hook(o.name, "closed") end
    if o and o.drop then o.drop() end
    if o and o.handle then
        local ok, err = pcall(o.handle.close, o.handle)
        if not ok then print("popover close: " .. tostring(err)) end
    end
    if o and M.on_close then M.on_close() end
end

local function anchor(side, at)
    local a, right = Layer.anchor, side == "right"
    if at == "top" then return right and a.TOP_RIGHT or a.TOP_LEFT end
    if at == "middle" then return right and a.RIGHT or a.LEFT end
    return right and a.BOTTOM_RIGHT or a.BOTTOM_LEFT
end

-- side: "left" | "right" (the rail's side), output: output name,
-- at: "top" | "middle", else the bottom.
function M.toggle(name, output, side, at)
    local was = M.open and M.open.name
    M.close()
    if was == name then return end
    local token = { name = name, output = output, ui = name == "calendar" and calendar.open() or {} }
    M.open = token
    hook(name, "open")
    if picker.names[name] then pick_read(token) end
    if name == "notification" then
        M.cairn.expanded = {}
        local ok, size = pcall(function() return Output.get_by_name(output):logical_size() end)
        -- 60% of the output, less the card's own chrome (chips, bottom row, padding)
        M.cairn.max_height = ok and size and math.floor(size.height * 0.6) - 120 or 480
    end
    local drop = outside.guard(output, Layer.zlayer.TOP, function()
        if M.open == token then M.close() end
    end, function()
        if M.open ~= token then return end
        place({
            program = program_for(name),
            output = output,
            anchor = anchor(side, at),
            exclusive_zone = "respect",
            -- the calendar takes typing as soon as it's up
            keyboard_interactivity = name == "calendar" and Layer.keyboard_interactivity.EXCLUSIVE
                or Layer.keyboard_interactivity.ON_DEMAND,
            layer = Layer.zlayer.TOP,
        }, function(handle)
            if M.open ~= token then
                if handle then handle:close() end
                return
            end
            if not handle then
                hook(name, "closed")
                if token.drop then token.drop() end
                M.open = nil
                if M.on_close then M.on_close() end
                return
            end
            token.handle = handle
            redraw(token) -- a picker's read may have landed before there was a handle
            if name == "weather" then
                storm(token)
                radar.still(function()
                    if M.open ~= token then return nil end
                    return radar.tab((feed.latest.weather or {}).popover) == M.tab.weather
                end, function() redraw(token) end)
            end
            handle:on_key_press(function(_, key)
                if M.open ~= token then return end
                if name == "calendar" then
                    local ok, did = pcall(calendar.key, token.ui, key)
                    if not ok then print("popover calendar: " .. tostring(did)); return end
                    if did ~= "close" then
                        if did then redraw(token) end
                        return
                    end
                elseif key ~= ESCAPE then return end
                local ok, err = pcall(M.close)
                if not ok then print("popover escape: " .. tostring(err)) end
            end)
        end)
    end)
    if M.open == token then token.drop = drop else drop() end
end

-- Pinnacle closes the layer itself when its output goes; just forget it.
-- Called from rail's setup, not at load: connecting a signal for the first time yields, and a
-- yield inside require is a C-call boundary (it crashed the config on a fresh home).
function M.connect()
    bigmap.connect()
    Output.connect_signal({
        disconnect = function(output)
            if not M.open or M.open.output ~= output.name then return end
            hook(M.open.name, "closed")
            if M.open.drop then M.open.drop() end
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
