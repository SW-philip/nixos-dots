-- Click anywhere outside an open popover, panel or power card to close it: a
-- clear layer on every output, under the card but over the windows. It stops at
-- the rail, whose icons keep working. The click is swallowed, as a menu's is.
local Layer = require("snowcap.layer")
local Output = require("pinnacle.output")
local W = require("snowcap.widget")
local monitors = require("monitors")
local place = require("place")
local theme = require("rail.theme")

local M = {}
local current -- the open card's guard: one card at a time

local function cover(output, zlayer, on_click, placed)
    local size = output:logical_size()
    if not size then return placed(nil) end
    local right_rail = monitors.side(output) == "right"
    local program = {}
    function program:update(msg)
        if msg == "out" then on_click() end
    end
    function program:view()
        return W.mouse_area({ on_press = "out", on_right_press = "out", on_middle_press = "out",
            child = W.container({ width = W.length.Fixed(size.width - theme.sizes.width),
                height = W.length.Fixed(size.height), child = W.column({ children = {} }) }) })
    end
    place({
        program = program,
        output = output.name,
        anchor = right_rail and Layer.anchor.LEFT or Layer.anchor.RIGHT,
        exclusive_zone = "respect",
        keyboard_interactivity = Layer.keyboard_interactivity.NONE,
        layer = zlayer,
    }, placed)
end

-- name: the card's output. close: closes the card. ready: places the card; it
-- runs once that output's cover is in, since the later layer is the upper one.
-- Returns a function that takes the covers away; call it however the card goes.
function M.guard(name, zlayer, close, ready)
    local guard, handles, dropped = {}, {}, false
    function guard.drop()
        dropped = true
        if current == guard then current = nil end
        local list = handles
        handles = {}
        for _, h in ipairs(list) do pcall(h.close, h) end
    end
    -- the covers go first, so a card that fails to close can't leave the screen dead
    function guard.dismiss()
        guard.drop()
        local ok, err = pcall(close)
        if not ok then print("outside: " .. tostring(err)) end
    end

    local before = current
    current = guard
    if before then before.dismiss() end

    local waiting = true
    local function go()
        if waiting then waiting = false; ready() end
    end
    local ok, err = pcall(function()
        local here = false
        for _, o in ipairs(Output.get_all_enabled()) do
            local mine = o.name == name
            here = here or mine
            cover(o, zlayer, guard.dismiss, function(handle)
                if handle and dropped then handle:close()
                elseif handle then handles[#handles + 1] = handle end
                if mine then go() end
            end)
        end
        if not here then go() end
    end)
    if not ok then
        print("outside: " .. tostring(err))
        go()
    end
    return guard.drop
end

function M.dismiss()
    if current then current.dismiss() end
end

return M
