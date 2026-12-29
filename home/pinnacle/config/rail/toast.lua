-- cairn toasts: one layer at the top of the focused output, beside its rail,
-- holding up to three cards (rail/cairn.lua). Rebuilt from each cairn frame.
local Layer = require("snowcap.layer")
local Output = require("pinnacle.output")
local W = require("snowcap.widget")
local monitors = require("monitors")
local place = require("place")
local feed = require("rail.feed")
local cairn = require("rail.cairn")
local theme = require("rail.theme")
local raise = require("rail.raise")
local loop = require("pinnacle.grpc.client").client.loop

local M = { handle = nil, output = nil, token = nil }
local colors = theme.colors(nil)

function M.setup(c) colors = c end

local program = {}
function program:update(msg)
    if type(msg) ~= "table" or not msg.cairn then return end
    local ok, err = pcall(function()
        local frame = feed.latest.notification or {}
        raise(msg, frame)
        local args = cairn.command(msg, frame)
        local cli = (feed.defs.notification or {}).cli
        if args and cli then feed.run(cli .. " " .. args) end
    end)
    if not ok then print("toast: " .. tostring(err)) end
end
function program:view()
    local ok, def = pcall(cairn.stack, W, colors, theme.sizes,
        cairn.toasts(feed.latest.notification or {}), os.time())
    if ok then return def end
    print("toast view: " .. tostring(def))
    return W.column({ children = {} })
end

local function close()
    local h = M.handle
    M.handle, M.output, M.token = nil, nil, nil
    if h then pcall(h.close, h) end
end

local function open()
    local focused = Output.get_focused()
    if not focused then return end
    local right = monitors.side(focused) == "right"
    -- those two yield: another frame may have opened the layer, or emptied the stack
    if M.token or #cairn.toasts(feed.latest.notification or {}) == 0 then return end
    local token = {}
    M.token, M.output = token, focused.name
    place({
        program = program,
        output = focused.name,
        anchor = right and Layer.anchor.TOP_RIGHT or Layer.anchor.TOP_LEFT,
        exclusive_zone = "respect",
        keyboard_interactivity = Layer.keyboard_interactivity.NONE,
        layer = Layer.zlayer.TOP,
    }, function(handle)
        if M.token ~= token then
            if handle then handle:close() end
            return
        end
        if not handle then M.token, M.output = nil, nil; return end
        M.handle = handle
    end)
end

function M.update(frame)
    if #cairn.toasts(frame) == 0 then return close() end
    if M.token then
        -- no handle yet: its first view reads feed.latest anyway
        if M.handle then M.handle:send_message({ refresh = true }) end
        return
    end
    loop:wrap(function()
        local ok, err = pcall(open)
        if not ok then print("toast: " .. tostring(err)) end
    end)
end

-- the layer dies with its output
Output.connect_signal({
    disconnect = function(output)
        if M.output == output.name then M.handle, M.output, M.token = nil, nil, nil end
    end,
})

return M
