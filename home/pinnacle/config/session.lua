-- The power screen: five tiles in a card centred on the focused output.
-- Log out, reboot and off need a second press. Pinnacle and Snowcap are
-- required inside the functions so the view and press logic load in tests.
local view = require("rail.view")
local ui = require("ui")
local theme = require("rail.theme")
local sections = require("panel.sections")

local M = { open = nil }
local colors = theme.colors(nil)
local ESCAPE = 0xff1b
local TILE, GAP = 76, 8

M.TILES = {
    { id = "lock", label = "Lock", glyph = "󰌾", key = "l", sh = sections.SESSION.lock },
    { id = "suspend", label = "Suspend", glyph = "󰒲", key = "s", sh = "systemctl suspend" },
    { id = "logout", label = "Log out", glyph = "󰍃", key = "o", sh = sections.SESSION.logout, confirm = true },
    { id = "reboot", label = "Reboot", glyph = "󰜉", key = "r", sh = sections.SESSION.reboot, confirm = true },
    { id = "shutdown", label = "Off", glyph = "󰐥", key = "p", sh = sections.SESSION.shutdown, confirm = true },
}

-- state.armed: the tile waiting for its second press. Returns the command to run.
function M.press(id, state)
    for _, t in ipairs(M.TILES) do
        if t.id == id then
            if t.confirm and state.armed ~= id then
                state.armed = id
                return nil
            end
            state.armed = nil
            return t.sh
        end
    end
end

local function tile(W, C, S, t, armed)
    local fg = armed and C.on_accent or C.text
    local function line(s, px, family)
        return W.text({ text = s, width = W.length.Fill, halign = W.alignment.CENTER,
            style = { color = fg, pixels = px, font = { family = W.font.family.Name(family) } } })
    end
    return W.button({
        width = W.length.Fixed(TILE),
        padding = { top = 12, right = 0, bottom = 10, left = 0 },
        on_press = { pick = t.id },
        style = ui.button_styles(C, S, fg, armed and C.alert or nil),
        child = W.column({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 6,
            children = { line(t.glyph, 24, ui.MONO), line(t.label, 13, ui.SANS) } }),
    })
end

function M.view(W, C, S, armed)
    local sizes = {}
    for k, v in pairs(S) do sizes[k] = v end
    local width = #M.TILES * TILE + (#M.TILES - 1) * GAP
    sizes.popover_width = width + S.popover_width - ui.pane_width(S)

    local tiles, hint = {}, "L  S  O  R  P to pick  ·  Esc to close"
    for i, t in ipairs(M.TILES) do
        tiles[i] = tile(W, C, S, t, armed == t.id)
        if armed == t.id then hint = "Press " .. t.label .. " again to confirm" end
    end
    return ui.card(W, C, sizes, { glyph = "󰐥", title = "Session", close = { close = true }, rows = {
        W.column({ width = W.length.Fill, spacing = 10, children = {
            W.row({ spacing = GAP, children = tiles }),
            ui.run(W, hint, armed and C.alert or C.dim, 12, W.font.weight.NORMAL),
        } }),
    } })
end

function M.close()
    local o = M.open
    M.open = nil
    if o and o.drop then o.drop() end
    if o and o.handle then pcall(o.handle.close, o.handle) end
end

local function pick(id)
    local o = M.open
    if not o then return end
    local sh = M.press(id, o)
    if sh then
        M.close()
        require("pinnacle.process").spawn({ "sh", "-c", sh })
    elseif o.handle then
        o.handle:send_message({ redraw = true })
    end
end

local function program(token)
    local W = require("snowcap.widget")
    local p = {}
    function p:update(msg)
        if type(msg) ~= "table" then return end
        local ok, err = pcall(function()
            if msg.close then M.close() elseif msg.pick then pick(msg.pick) end
        end)
        if not ok then print("session click: " .. tostring(err)) end
    end
    function p:view()
        local ok, def = pcall(M.view, W, colors, theme.sizes, token.armed)
        if ok then return def end
        print("session view: " .. tostring(def))
        return view.broken(W, colors, theme.sizes)
    end
    return p
end

local function open()
    local Layer = require("snowcap.layer")
    local out = require("pinnacle.output").get_focused()
    if not out then return end
    pcall(require("rail.popover").close)
    pcall(require("panel").close)
    local token = { output = out.name }
    M.open = token
    local drop = require("outside").guard(out.name, Layer.zlayer.OVERLAY, function()
        if M.open == token then M.close() end
    end, function()
        if M.open ~= token then return end
        require("place")({
            program = program(token),
            output = out.name,
            exclusive_zone = "respect",
            keyboard_interactivity = Layer.keyboard_interactivity.EXCLUSIVE,
            layer = Layer.zlayer.OVERLAY,
        }, function(handle)
            if M.open ~= token then
                if handle then handle:close() end
                return
            end
            if not handle then M.close(); return end
            token.handle = handle
            handle:on_key_press(function(_, key)
                if M.open ~= token then return end
                local ok, err = pcall(function()
                    if key == ESCAPE then return M.close() end
                    for _, t in ipairs(M.TILES) do
                        -- either case: caps lock or shift still picks
                        if key == t.key:byte() or key == t.key:upper():byte() then return pick(t.id) end
                    end
                end)
                if not ok then print("session key: " .. tostring(err)) end
            end)
        end)
    end)
    if M.open == token then token.drop = drop else drop() end
end

-- keybind and rail entry point: an error must not escape into the input handler
function M.toggle()
    local ok, err = pcall(function()
        if M.open then M.close() else open() end
    end)
    if not ok then print("session open: " .. tostring(err)) end
end

function M.setup(palette)
    colors = theme.colors(palette)
    require("pinnacle.output").connect_signal({
        disconnect = function(output)
            if M.open and M.open.output == output.name then M.close() end
        end,
    })
end

return M
