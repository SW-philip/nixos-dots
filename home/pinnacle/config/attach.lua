-- "Attach keyboard to continue": a card that fades in over vespr while the Surface is a
-- tablet, and out when the cover returns. vespr is for typing on real keys, so it gets
-- this in place of the on-screen keyboard. Desk posture isn't tablet mode, so a USB or
-- bridged keyboard there is left alone; the card has a button for it. Pinnacle and Snowcap are required inside the
-- functions so the view loads in tests.
local ui = require("ui")
local theme = require("rail.theme")

local M = {}
local APP = "io.github.sw_philip.vespr"
local FADE, FRAMES = 0.45, 18
local VEIL = 0.72

-- let_go: the id of a window whose Leave was pressed; its own goodbye screen works by
-- touch, so the card stays off it until the cover has been back.
function M.wants(tablet, app_id, id, let_go)
    return tablet == true and app_id == APP and id ~= let_go
end

-- Every colour at t of its strength, which fades whatever is drawn with them.
function M.faded(C, t)
    local out = {}
    for k, c in pairs(C) do
        if type(c) == "table" and c.red then
            out[k] = { red = c.red, green = c.green, blue = c.blue, alpha = (c.alpha or 1) * t }
        else
            out[k] = c
        end
    end
    return out
end

function M.view(W, colors, S, t)
    local C, fill, center = M.faded(colors, t), W.length.Fill, W.alignment.CENTER
    local function line(s, color, px, weight, height)
        return ui.text(W, s, color, px, ui.SANS, weight, W.length.Fixed(height))
    end
    local card = ui.card(W, C, S, { glyph = "󰌌", title = "Vespr", rows = {
        line("Attach keyboard to continue", C.light, 18, W.font.weight.SEMIBOLD, 40),
        line("Your words are saved.", C.dim, 13, W.font.weight.NORMAL, 22),
    }, footer = W.row({ spacing = 8, children = {
        ui.chip(W, C, S, "Use at a desk", { desk = true }),
        ui.chip(W, C, S, "Leave", { leave = true }),
    } }) })
    local night = colors.on_accent
    return W.container({
        width = fill, height = fill, halign = center, valign = center,
        style = { background = { color = { red = night.red, green = night.green, blue = night.blue, alpha = VEIL * t } } },
        child = card,
    })
end

function M.setup(palette)
    local Layer = require("snowcap.layer")
    local Window = require("pinnacle.window")
    local Tag = require("pinnacle.tag")
    local Output = require("pinnacle.output")
    local Process = require("pinnacle.process")
    local cqueues = require("cqueues")
    local loop = require("pinnacle.grpc.client").client.loop
    local tablet = require("tablet")
    local colors = theme.colors(palette)

    local card -- { window, t, to, handle }; nil when nothing is up
    local let_go
    local check

    -- Walk t to card.to a frame at a time; one walker per card, and it takes a change of mind.
    local function fade(o)
        if o.fading or not o.handle then return end
        o.fading = true
        loop:wrap(function()
            while o.t ~= o.to do
                cqueues.sleep(FADE / FRAMES)
                local step = 1 / FRAMES
                o.t = o.to > o.t and math.min(o.to, o.t + step) or math.max(o.to, o.t - step)
                pcall(o.handle.send_message, o.handle, { t = o.t })
            end
            o.fading = false
            if o.to == 0 then
                if card == o then card = nil end
                pcall(o.handle.close, o.handle)
                check() -- wanted again while it was going
            end
        end)
    end

    local function leave(o)
        let_go = o.window.id
        o.to = 0
        fade(o)
        o.window:close()
    end

    local function program(o)
        local W = require("snowcap.widget")
        local p = { t = 0 }
        function p:update(msg)
            if type(msg) ~= "table" then return end
            if type(msg.t) == "number" then self.t = msg.t end
            if o.to == 0 or not (msg.leave or msg.desk) then return end
            local ok, err = pcall(msg.leave and leave or tablet.toggle_desk, o)
            if not ok then print("attach click: " .. tostring(err)) end
        end
        function p:view()
            local t = self.t * self.t * (3 - 2 * self.t)
            local ok, def = pcall(M.view, W, colors, theme.sizes, t)
            if ok then return def end
            print("attach view: " .. tostring(def))
            return require("rail.view").broken(W, colors, theme.sizes)
        end
        return p
    end

    local function show(window, output)
        local o = { window = window, t = 0, to = 1 }
        card = o
        Process.spawn("toggle-osk", "hide")
        require("place")({
            program = program(o),
            output = output.name,
            anchor = Layer.anchor.TOP_LEFT,
            exclusive_zone = "ignore",
            keyboard_interactivity = Layer.keyboard_interactivity.NONE,
            layer = Layer.zlayer.OVERLAY,
        }, function(handle)
            o.handle = handle
            if not handle then
                if card == o then card = nil end
                return
            end
            fade(o) -- straight back out, if it stopped being wanted while being placed
        end)
    end

    local function look()
        local on = tablet.on()
        if not on then let_go = nil end
        local window = on and Window.get_focused() or nil
        local output = window and Output.get_focused()
        local want = window and tablet.applies(output)
            and M.wants(on, window:app_id(), window.id, let_go)
        if want and not card then
            show(window, output)
        elseif card then
            card.to = want and card.window.id == window.id and 1 or 0
            fade(card)
        end
    end

    -- gRPC calls yield, so one look at a time, after focus has settled
    local busy, again = false, false
    check = function()
        if busy then again = true; return end
        busy = true
        loop:wrap(function()
            repeat
                again = false
                cqueues.sleep(0.15)
                local ok, err = pcall(look)
                if not ok then print("attach: " .. tostring(err)) end
            until not again
            busy = false
        end)
    end

    tablet.on_change(check)
    Window.connect_signal({ focused = check, destroyed = check })
    Tag.connect_signal({ active = check })
end

return M
