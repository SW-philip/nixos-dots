-- The weather map in the middle of the screen, its layers listed beside it: what the
-- popover's Radar tab opens. The pictures and the picks are the popover's (rail/radar.lua).
local Layer = require("snowcap.layer")
local Output = require("pinnacle.output")
local W = require("snowcap.widget")
local feed = require("rail.feed")
local map = require("rail.map")
local outside = require("outside")
local place = require("place")
local radar = require("rail.radar")
local theme = require("rail.theme")
local ui = require("ui")

local ESCAPE = 0xff1b
local WIDTH, HEIGHT, LIST = 1000, 760, 250 -- radar_layers.py's W and H; the layer list
local M = { open_now = nil }
local colors = theme.colors(nil)

function M.set_colors(c) colors = c end

-- Pure but for W: the whole card. b: radar.block(); w, h: the map's size.
function M.view(W, C, S, b, w, h)
    local i, caption = map.at(b.frames, b.map.frame)
    local lines = ui.options(W, C, S, map.items(W, C, b, b.map), 30)
    local sizes = setmetatable({ popover_width = w + LIST + 12 + 28 + 2 * S.tray_pad }, { __index = S })
    return ui.card(W, C, sizes, { glyph = "󰐷", title = "Weather map", close = { close = true }, rows = {
        W.row({ spacing = 12, children = {
            map.stack(W, map.paths(b, b.map, "big"), w, h, map.frames(b, "big")),
            W.column({ width = W.length.Fixed(LIST), height = W.length.Fixed(h), spacing = 8, children = {
                W.scrollable({ width = W.length.Fill, height = W.length.Fill,
                    direction = { vertical = { width_pixels = 4, scroller_width_pixels = 4 } },
                    child = W.column({ width = W.length.Fill, padding = { top = 0, right = 8, bottom = 0, left = 0 },
                        children = lines }) }),
                ui.run(W, b.map.state.on.rain and caption or "", i == #b.frames and C.text or C.dim, 12, W.font.weight.NORMAL),
            } }),
        } }),
    } })
end

function M.close()
    local o = M.open_now
    M.open_now = nil
    radar.frame = math.huge
    if o and o.drop then o.drop() end
    if o and o.handle then pcall(o.handle.close, o.handle) end
end

function M.open(output)
    M.close()
    local size = Output.get_by_name(output):logical_size()
    if not size then return end
    -- what's left beside the rail, the list and the card's own frame
    local w = math.min(WIDTH, size.width - theme.sizes.width - LIST - 92)
    local h = math.min(HEIGHT, size.height - 116)
    local token = { output = output }
    M.open_now = token
    local function redraw()
        if M.open_now == token and token.handle then pcall(token.handle.send_message, token.handle, { refresh = true }) end
    end

    local p = {}
    function p:update(msg)
        if type(msg) ~= "table" then return end
        local ok, err = pcall(function()
            if msg.close then M.close() elseif msg.map then radar.press(msg, redraw) end
        end)
        if not ok then print("bigmap: " .. tostring(err)) end
    end
    function p:view()
        local ok, def = pcall(function()
            local b = radar.block()
            -- a new location has no frames for a moment
            if not (b and b.map.state) then return ui.card(W, colors, theme.sizes, { glyph = "󰐷", title = "Weather map",
                close = { close = true }, rows = { ui.run(W, "Fetching the map…", colors.dim, 13, W.font.weight.NORMAL) } }) end
            return M.view(W, colors, theme.sizes, b, w, h)
        end)
        if ok then return def end
        print("bigmap view: " .. tostring(def))
        return ui.run(W, "Map failed to draw: see the pinnacle log", colors.dim, 13, W.font.weight.NORMAL)
    end

    local drop = outside.guard(output, Layer.zlayer.TOP, function()
        if M.open_now == token then M.close() end
    end, function()
        if M.open_now ~= token then return end
        place({
            program = p,
            output = output,
            exclusive_zone = "respect",
            keyboard_interactivity = Layer.keyboard_interactivity.ON_DEMAND,
            layer = Layer.zlayer.TOP,
        }, function(handle)
            if M.open_now ~= token then
                if handle then handle:close() end
                return
            end
            if not handle then M.close(); return end
            token.handle = handle
            redraw()
            radar.run(function() return M.open_now == token end, redraw)
            handle:on_key_press(function(_, key)
                if key == ESCAPE and M.open_now == token then pcall(M.close) end
            end)
        end)
    end)
    if M.open_now == token then token.drop = drop else drop() end
end

-- Called from popover.connect, which says why not at load.
function M.connect()
    Output.connect_signal({ disconnect = function(output)
        if M.open_now and M.open_now.output == output.name then pcall(M.close) end
    end })
end

feed.on_change(function(name)
    local o = M.open_now
    if name == "weather" and o and o.handle then pcall(o.handle.send_message, o.handle, { refresh = true }) end
end)

return M
