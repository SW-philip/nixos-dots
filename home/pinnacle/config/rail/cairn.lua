-- cairn's center and toasts (spec 2026-12-01-cairn-design.md). Pure: frames in,
-- widget trees and CLI argument strings out; tested with the stub W.
local markup = require("rail.markup")
local ui_kit = require("ui")
local modules = require("rail.modules")

local M = { LINE = 48 } -- characters per body line before the cut

local function str(v) return v == nil and "" or tostring(v) end

function M.age(now, t)
    local d = math.max(0, now - (tonumber(t) or now))
    if d < 60 then return "now" end
    if d < 3600 then return math.floor(d / 60) .. "m" end
    if d < 86400 then return math.floor(d / 3600) .. "h" end
    return math.floor(d / 86400) .. "d"
end

-- items arrive newest first; groups keep that order. filter: an app name or nil.
function M.groups(items, filter)
    local out, at = {}, {}
    for _, it in ipairs(items or {}) do
        local app = str(it.app) ~= "" and str(it.app) or "?"
        if not filter or app == filter then
            if not at[app] then
                at[app] = #out + 1
                out[#out + 1] = { app = app, items = {} }
            end
            local g = out[at[app]]
            g.items[#g.items + 1] = it
        end
    end
    return out
end

function M.apps(items)
    local out = {}
    for _, g in ipairs(M.groups(items)) do
        if #out == 4 then break end
        out[#out + 1] = g.app
    end
    return out
end

function M.lines(body, n)
    local out = {}
    for l in (markup.strip(body) .. "\n"):gmatch("(.-)\n") do
        if l:match("%S") then
            local len = utf8.len(l)
            if len and len > n * M.LINE then
                l = l:sub(1, utf8.offset(l, n * M.LINE) - 1) .. "…"
            end
            out[#out + 1] = l
            if #out == n then break end
        end
    end
    return table.concat(out, "\n")
end

local function find(frame, id)
    for _, it in ipairs(type(frame.items) == "table" and frame.items or {}) do
        if it.id == id then return it end
    end
end

local function has_default(it)
    for _, a in ipairs(it.actions or {}) do if a[1] == "default" then return true end end
    return false
end

local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- A click message → `cairn` CLI arguments, or nil. "default" runs the default
-- action if there is one; "open" (a toast body) dismisses when there isn't.
function M.command(msg, frame)
    local kind = msg.cairn
    if kind == "clear" then return "clear" end
    if kind == "dnd" then return "dnd toggle" end
    if kind == "quiet" then return "quiet toggle" end
    local id = math.tointeger(msg.id)
    if not id then return nil end
    if kind == "dismiss" then return "dismiss " .. id end
    if kind == "action" and type(msg.key) == "string" then return "action " .. id .. " " .. quote(msg.key) end
    if kind == "default" or kind == "open" then
        local it = find(frame, id)
        if it and has_default(it) then return "action " .. id .. " default" end
        if kind == "open" and it then return "dismiss " .. id end
    end
    return nil
end

local SHOWN = 3 -- items per group before "+N more"

local function plain_button(W, child, on_press)
    local style = { background = { color = { red = 0, green = 0, blue = 0, alpha = 0 } } }
    return W.button({
        padding = { top = 0, right = 0, bottom = 0, left = 0 },
        on_press = on_press,
        style = { active = style, hovered = style, pressed = style },
        child = child,
    })
end

local function body_text(W, s, color, px, weight)
    return W.text({ text = s, width = W.length.Fill,
        style = { color = color, pixels = px, font = { family = W.font.family.Name(ui_kit.SANS), weight = weight } } })
end

local function dismiss_x(W, C, id)
    return plain_button(W, ui_kit.run(W, "×", C.dim, 15, W.font.weight.NORMAL), { cairn = "dismiss", id = id })
end

local function action_chips(W, C, S, it)
    local chips = {}
    for _, a in ipairs(it.actions or {}) do
        if a[1] ~= "default" and str(a[2]) ~= "" then
            chips[#chips + 1] = ui_kit.chip(W, C, S, str(a[2]), { cairn = "action", id = it.id, key = a[1] })
        end
    end
    return #chips > 0 and W.row({ spacing = 4, children = chips }) or nil
end

-- One notification in the center: summary + ×, two body lines, action chips.
function M.item(W, C, S, it)
    local head = W.row({
        width = W.length.Fill,
        item_alignment = W.alignment.CENTER,
        spacing = 6,
        children = {
            body_text(W, str(it.summary), it.read and C.text or C.light, 13, W.font.weight.SEMIBOLD),
            dismiss_x(W, C, it.id),
        },
    })
    local text = { head }
    local body = M.lines(it.body, 2)
    if body ~= "" then text[2] = body_text(W, body, C.text, 12, W.font.weight.NORMAL) end
    local kids = { plain_button(W, W.column({ width = W.length.Fill, spacing = 2, children = text }),
        { cairn = "default", id = it.id }) }
    kids[2] = action_chips(W, C, S, it)
    return W.column({ width = W.length.Fill, spacing = 6, children = kids })
end

-- Snowcap can't measure text, so the list's height is estimated from what the
-- All view would show and kept for every filter: picking one doesn't resize the card.
local function wrapped(s, per)
    local n = 0
    for l in (s .. "\n"):gmatch("(.-)\n") do n = n + math.max(1, math.ceil((utf8.len(l) or #l) / per)) end
    return n
end

function M.height(items, ui)
    local h, kids = 0, 0
    local function add(px) h, kids = h + px, kids + 1 end
    for gi, g in ipairs(M.groups(items)) do
        if gi > 1 then add(10) end
        add(14)
        local limit = ui.expanded[g.app] and #g.items or SHOWN
        for i, it in ipairs(g.items) do
            if i > limit then break end
            local ih = math.max(20, 17 * wrapped(str(it.summary), 38))
            local body = M.lines(it.body, 2)
            if body ~= "" then ih = ih + 2 + 16 * wrapped(body, 46) end
            for _, a in ipairs(it.actions or {}) do
                if a[1] ~= "default" and str(a[2]) ~= "" then ih = ih + 6 + 26; break end
            end
            add(ih)
        end
        if #g.items > limit then add(16) end
    end
    return h + 10 * math.max(0, kids - 1)
end

-- ui: { filter = app?, expanded = {app = true}, max_height = px } (popover.lua's).
function M.center(W, C, S, frame, ui, now, overlay)
    local head = modules.head("notification", frame)
    local function card(rows, footer)
        return ui_kit.card(W, C, S, { glyph = head.glyph, title = head.title, rows = rows, footer = footer,
            over = overlay and function(box) return ui_kit.veil(W, box, overlay, 6) end or nil })
    end
    if frame.down then
        return card({ body_text(W, "cairn is not running", C.dim, 13, W.font.weight.NORMAL) })
    end
    local items = type(frame.items) == "table" and frame.items or {}
    local rows = {}
    local apps = M.apps(items)
    if #apps > 1 then
        local chips = { ui_kit.chip(W, C, S, "All", { filter = false }, not ui.filter) }
        for _, app in ipairs(apps) do
            chips[#chips + 1] = ui_kit.chip(W, C, S, app, { filter = app }, ui.filter == app)
        end
        -- scrolls sideways rather than running past the tray when there are many apps
        rows[#rows + 1] = W.scrollable({
            width = W.length.Fill,
            direction = { horizontal = { width_pixels = 2, scroller_width_pixels = 2 } },
            child = W.row({ spacing = 4, padding = { top = 0, right = 0, bottom = 6, left = 0 }, children = chips }),
        })
        rows[#rows + 1] = ui_kit.spacer(W, 12)
    end
    local list, count = {}, 0
    for gi, g in ipairs(M.groups(items, ui.filter)) do
        if gi > 1 then list[#list + 1] = ui_kit.spacer(W, 10) end
        list[#list + 1] = ui_kit.heading(W, C, g.app, { trailing = M.age(now, g.items[1].time) })
        local limit = ui.expanded[g.app] and #g.items or SHOWN
        for i, it in ipairs(g.items) do
            if i > limit then break end
            list[#list + 1] = M.item(W, C, S, it)
            count = count + 1
        end
        if #g.items > limit then
            list[#list + 1] = plain_button(W, ui_kit.run(W, "+" .. (#g.items - limit) .. " more", C.dim, 12,
                W.font.weight.NORMAL), { expand = g.app })
        end
    end
    if #items == 0 then
        rows[#rows + 1] = body_text(W, "Nothing new", C.dim, 13, W.font.weight.NORMAL)
    else
        if count == 0 then list = { body_text(W, "Nothing new", C.dim, 13, W.font.weight.NORMAL) } end
        rows[#rows + 1] = W.scrollable({
            width = W.length.Fill,
            height = W.length.Fixed(math.min(M.height(items, ui), ui.max_height)),
            direction = { vertical = { width_pixels = 2, scroller_width_pixels = 2 } },
            -- right padding keeps the scrollbar off the × and the hairlines
            child = W.column({ width = W.length.Fill, spacing = 10,
                padding = { top = 0, right = 10, bottom = 0, left = 0 }, children = list }),
        })
    end
    local footer = W.row({ spacing = 6, children = {
        ui_kit.chip(W, C, S, "Clear all", { cairn = "clear" }, false),
        ui_kit.chip(W, C, S, "DND", { cairn = "dnd" }, frame.dnd == true),
        ui_kit.chip(W, C, S, "Quiet", { cairn = "quiet" }, frame.quiet == true),
    } })
    return card(rows, footer)
end

function M.toasts(frame)
    local out = {}
    for _, it in ipairs(type(frame.items) == "table" and frame.items or {}) do
        if it.toast == true then
            out[#out + 1] = it
            if #out == 3 then break end
        end
    end
    return out
end

local function toast(W, C, S, it, now)
    local top = W.row({
        width = W.length.Fill,
        item_alignment = W.alignment.CENTER,
        spacing = 6,
        children = {
            body_text(W, str(it.app) .. " · " .. M.age(now, it.time), C.dim, 11, W.font.weight.NORMAL),
            dismiss_x(W, C, it.id),
        },
    })
    local text = { body_text(W, str(it.summary), C.light, 13, W.font.weight.SEMIBOLD) }
    local body = M.lines(it.body, 3)
    if body ~= "" then text[2] = body_text(W, body, C.text, 12, W.font.weight.NORMAL) end
    local kids = { top, plain_button(W, W.column({ width = W.length.Fill, spacing = 2, children = text }),
        { cairn = "open", id = it.id }) }
    kids[3] = action_chips(W, C, S, it)
    -- alert means "needs you": only critical toasts get the FLARE edge
    local edge = it.urgency == 2 and C.alert or C.hairline
    return W.container({
        width = W.length.Fixed(S.popover_width),
        padding = { top = 10, right = 12, bottom = 12, left = 12 },
        style = { background = { color = C.rail }, border = { color = edge, width = 1, radius = S.leaf } },
        child = W.column({ width = W.length.Fill, spacing = 6, children = kids }),
    })
end

-- items: M.toasts(frame), newest first (on top).
function M.stack(W, C, S, items, now)
    local cards = {}
    for i, it in ipairs(items) do cards[i] = toast(W, C, S, it, now) end
    return W.container({
        padding = { top = 8, right = 8, bottom = 8, left = 8 },
        style = { background = { color = C.none } },
        child = W.column({ spacing = 8, children = cards }),
    })
end

return M
