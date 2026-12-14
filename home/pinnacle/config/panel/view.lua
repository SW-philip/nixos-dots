-- Rows (panel/sections.lua) → Snowcap widgets. Pure: W, colours and sizes come in.
-- A heading row starts a card; the rows after it sit in that card, split by hairlines.
local M = {}
local ui = require("ui")

local MONO, SANS = ui.MONO, ui.SANS
M.WIDTH, M.HEIGHT, M.NAV = 720, 600, 172
local READOUT, CYCLE = 58, 180 -- stepper and theme-name readout widths

local function txt(W, s, color, px, family, weight, width, halign)
    return W.text({ text = s, width = width, halign = halign,
        style = { color = color, pixels = px, font = { family = W.font.family.Name(family or SANS),
            weight = weight or W.font.weight.NORMAL } } })
end

local function flat(st) return { active = st, hovered = st, pressed = st } end
local function gap(W, px) return W.column({ height = W.length.Fixed(px), children = {} }) end
local function rule(W, C)
    return W.container({ width = W.length.Fill, height = W.length.Fixed(1),
        style = { background_color = C.hairline }, child = W.column({ children = {} }) })
end
-- An unlit row or segment: bare at rest, filled under the pointer.
local function hovering(C, st)
    local over = { background_color = st.background_color == C.none and C.hover or st.background_color,
        text_color = st.text_color, border = st.border }
    return { active = st, hovered = over, pressed = over }
end
local PAD = { top = 4, right = 10, bottom = 4, left = 10 }

local function readout(W, C, s, width)
    return txt(W, s, C.light, 13, MONO, nil, W.length.Fixed(width), W.alignment.CENTER)
end

-- Label (and a dim hint under it) on the left, controls flush right.
local function line(W, C, label, hint, right)
    local left = { txt(W, label, C.text, 13) }
    if hint then left[2] = txt(W, hint, C.dim, 11) end
    return W.row({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 12, children = {
        W.column({ width = W.length.Fill, spacing = 3, children = left }),
        W.row({ spacing = 6, item_alignment = W.alignment.CENTER, children = right }),
    } })
end

-- frac 0..1 as a thin bar; Snowcap has no slider, so it only shows the level.
local function meter(W, C, frac, color)
    local p = math.floor(math.max(0, math.min(1, frac)) * 100 + 0.5)
    local function seg(portion, bg)
        return W.container({ width = W.length.FillPortion(portion), height = W.length.Fixed(4),
            style = { background_color = bg, border = { radius = { top_left = 2, top_right = 2, bottom_right = 2, bottom_left = 2 } } },
            child = W.column({ children = {} }) })
    end
    local kids = {}
    if p > 0 then kids[#kids + 1] = seg(p, color) end
    if p < 100 then kids[#kids + 1] = seg(100 - p, C.chip) end
    return W.row({ width = W.length.Fill, spacing = 0, children = kids })
end

local theme = require("rail.theme")
local R = {}

-- Chips that light when on; any number can be on. Four to a line.
function R.toggles(W, C, S, r)
    local lines, cur = {}, nil
    for i, it in ipairs(r.items or {}) do
        if (i - 1) % 4 == 0 then cur = {}; lines[#lines + 1] = W.row({ spacing = 6, children = cur }) end
        cur[#cur + 1] = ui.chip(W, C, S, it.label, it.msg, it.on == true)
    end
    return W.column({ width = W.length.Fill, spacing = 10, children = {
        line(W, C, r.label, r.hint, {}),
        W.column({ spacing = 6, children = lines }),
    } })
end

-- Theme cards, three to a row: the theme's accents (the Accent choices) as stripes on its PIT, its name
-- in its LIGHT; the current one ringed in the panel's accent.
function R.swatches(W, C, S, r)
    local rows, row = {}, nil
    local function col(c, key, fallback) return theme.rgba(c[key]) or fallback end
    for i, card in ipairs(r.cards or {}) do
        if (i - 1) % 3 == 0 then row = {}; rows[#rows + 1] = row end
        local c = card.colors or {}
        local bars = {}
        for j, key in ipairs({ "SUN", "MOON", "STAR", "METEOR" }) do
            bars[j] = W.container({ width = W.length.FillPortion(1), height = W.length.Fixed(10),
                style = { background_color = col(c, key, C.chip), border = { radius = S.radius } },
                child = W.column({ children = {} }) })
        end
        local st = { background_color = col(c, "PIT", C.rail), text_color = col(c, "LIGHT", C.text),
            border = { color = card.on and C.accent or C.rim, width = card.on and 2 or 1, radius = S.leaf } }
        local child = W.column({ width = W.length.Fill, spacing = 8, children = {
            W.row({ width = W.length.Fill, spacing = 4, children = bars }),
            txt(W, card.slug, col(c, "LIGHT", C.text), 11, SANS, card.on and W.font.weight.SEMIBOLD or nil),
        } })
        local pad = { top = 10, right = 10, bottom = 8, left = 10 }
        row[#row + 1] = card.msg
            and W.button({ width = W.length.FillPortion(1), padding = pad, on_press = card.msg, style = flat(st), child = child })
            or W.container({ width = W.length.FillPortion(1), padding = pad, style = st, child = child })
    end
    local kids = {}
    for i, cells in ipairs(rows) do
        -- keep a short last row's cards the same width as the rest
        while #cells < 3 do cells[#cells + 1] = W.column({ width = W.length.FillPortion(1), children = {} }) end
        kids[i] = W.row({ width = W.length.Fill, spacing = 8, children = cells })
    end
    return W.column({ width = W.length.Fill, spacing = 8, children = kids })
end
function R.note(W, C, S, r)
    local color = r.alert and C.alert or C.dim
    return W.row({ spacing = 8, item_alignment = W.alignment.CENTER, children = {
        txt(W, r.alert and "󰀦" or "󰋼", color, 13, MONO), txt(W, r.text, color, 12, SANS, nil, W.length.Fill) } })
end
function R.stepper(W, C, S, r)
    local ctl = line(W, C, r.label, r.hint, { ui.chip(W, C, S, "−", r.dec), readout(W, C, r.value, READOUT), ui.chip(W, C, S, "+", r.inc) })
    if not r.meter then return ctl end
    return W.column({ width = W.length.Fill, spacing = 10, children = {
        ctl, meter(W, C, r.meter, r.meter_dim and C.dim or C.accent) } })
end
-- a read-only level (battery charge): value on the right, meter under it
function R.level(W, C, S, r)
    return W.column({ width = W.length.Fill, spacing = 10, children = {
        line(W, C, r.label, r.hint, { readout(W, C, r.value, READOUT) }),
        meter(W, C, r.meter or 0, r.alert and C.alert or C.accent) } })
end
function R.cycle(W, C, S, r)
    return line(W, C, r.label, r.hint, { ui.chip(W, C, S, "◂", r.prev), readout(W, C, r.value, CYCLE), ui.chip(W, C, S, "▸", r.next) })
end
function R.choice(W, C, S, r)
    if not r.stack then return line(W, C, r.label, r.hint, { ui.segmented(W, C, S, r.options) }) end
    -- a list, one option per line: devices have long names
    local kids = {}
    for i, o in ipairs(r.options or {}) do
        local fg = o.on and C.light or C.text
        local child = W.row({ spacing = 10, item_alignment = W.alignment.CENTER, children = {
            txt(W, o.on and "●" or "○", o.on and C.accent or C.dim, 12, MONO),
            txt(W, o.label, fg, 13, SANS, o.on and W.font.weight.SEMIBOLD or nil, W.length.Fill) } })
        local st = { background_color = o.on and C.chip or C.none, text_color = fg, border = { radius = S.radius } }
        local pad = { top = 6, right = 10, bottom = 6, left = 10 }
        kids[i] = o.msg and W.button({ width = W.length.Fill, padding = pad, on_press = o.msg, style = hovering(C, st), child = child })
            or W.container({ width = W.length.Fill, padding = pad, style = st, child = child })
    end
    if #kids == 0 then kids[1] = txt(W, "Nothing found", C.dim, 12) end
    return W.column({ width = W.length.Fill, spacing = 2, children = kids })
end
function R.actions(W, C, S, r)
    local kids = {}
    for i, it in ipairs(r.items or {}) do kids[i] = ui.chip(W, C, S, it.label, it.msg, it.warn and "warn") end
    if not r.label then return W.row({ spacing = 6, children = kids }) end
    return line(W, C, r.label, r.hint, kids)
end
function R.keys(W, C, S, r)
    local chips = {}
    for i, c in ipairs(r.chips or {}) do
        chips[i] = W.container({ padding = { top = 2, right = 8, bottom = 2, left = 8 },
            style = { background_color = C.chip, border = { radius = S.radius } }, child = txt(W, c, C.light, 12, MONO) })
    end
    return W.row({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 6, children = {
        txt(W, r.desc, C.text, 13, SANS, nil, W.length.Fill),
        W.row({ spacing = 4, children = chips }),
    } })
end

-- one row spec, for the rail's picker popups
function M.row(W, C, S, r) return R[r.kind](W, C, S, r) end

-- rows → { {title?, items = {widget...}, tight?} | {loose = widget} }
local function group(W, C, S, rows)
    local out, cur = {}, nil
    for _, r in ipairs(rows or {}) do
        if type(r) == "table" and r.kind == "heading" then
            cur = { title = r.text, items = {} }
            out[#out + 1] = cur
        elseif type(r) == "table" and r.kind == "note" and not cur then
            out[#out + 1] = { loose = R.note(W, C, S, r) }
        else
            local f = type(r) == "table" and R[r.kind]
            if f then
                if not cur then cur = { items = {} }; out[#out + 1] = cur end
                cur.items[#cur.items + 1] = f(W, C, S, r)
                if r.kind == "keys" then cur.tight = true end
            end
        end
    end
    return out
end

local function card(W, C, S, g)
    local kids = {}
    for i, w in ipairs(g.items) do
        if i > 1 and not g.tight then kids[#kids + 1] = rule(W, C) end
        kids[#kids + 1] = w
    end
    local box = W.container({ width = W.length.Fill,
        padding = { top = 12, right = 14, bottom = 12, left = 14 },
        style = { background_color = C.well, border = { color = C.rim, width = 1, radius = S.pill } },
        child = W.column({ width = W.length.Fill, spacing = g.tight and 8 or 12, children = kids }) })
    if not g.title then return box end
    return W.column({ width = W.length.Fill, spacing = 6, children = {
        ui.heading(W, C, g.title),
        box } })
end

local function nav_button(W, C, S, s, on)
    local st = { background_color = on and C.chip or C.none, text_color = on and C.light or C.text, border = { radius = S.radius } }
    return W.button({ width = W.length.Fill, padding = { top = 4, right = 10, bottom = 4, left = 10 },
        on_press = { section = s.id }, style = hovering(C, st),
        child = W.row({ spacing = 10, item_alignment = W.alignment.CENTER, children = {
            txt(W, s.glyph, on and C.accent or C.dim, 15, MONO, nil, W.length.Fixed(18)),
            txt(W, s.name, on and C.light or C.text, 13, SANS, on and W.font.weight.SEMIBOLD or nil) } }) })
end

function M.panel(W, C, S, list, current, rows)
    local nav, here, group_name = {}, nil, nil
    for _, s in ipairs(list) do
        if s.group ~= group_name then
            group_name = s.group
            nav[#nav + 1] = W.container({ padding = { top = #nav == 0 and 2 or 8, right = 10, bottom = 2, left = 10 },
                style = { background_color = C.none },
                child = txt(W, group_name:upper(), C.dim, 10, SANS, W.font.weight.SEMIBOLD) })
        end
        nav[#nav + 1] = nav_button(W, C, S, s, s.id == current)
        if s.id == current then here = s end
    end
    nav[#nav + 1] = W.column({ height = W.length.Fill, children = {} })
    nav[#nav + 1] = W.container({ padding = { top = 0, right = 10, bottom = 2, left = 10 }, style = { background_color = C.none },
        child = W.row({ spacing = 6, item_alignment = W.alignment.CENTER, children = {
            W.container({ padding = { top = 1, right = 6, bottom = 1, left = 6 },
                style = { background_color = C.chip, border = { radius = S.radius } }, child = txt(W, "Esc", C.text, 10, MONO) }),
            txt(W, "to close", C.dim, 11) } }) })

    local body = {}
    for _, g in ipairs(group(W, C, S, rows)) do body[#body + 1] = g.loose or card(W, C, S, g) end

    local head = ui.header(W, C, S, here and here.glyph, here and here.name, { close = true })

    local content = W.column({ width = W.length.Fill, height = W.length.Fill, spacing = 14, children = {
        W.container({ width = W.length.Fill, padding = { top = 4, right = 12, bottom = 0, left = 4 }, style = { background_color = C.none }, child = head }),
        W.scrollable({ width = W.length.Fill, height = W.length.Fill,
            direction = { vertical = { width_pixels = 4, scroller_width_pixels = 4 } },
            child = W.column({ width = W.length.Fill, spacing = 16,
                padding = { top = 0, right = 12, bottom = 4, left = 0 }, children = body }) }),
    } })

    local divider = W.container({ width = W.length.Fixed(1), height = W.length.Fill,
        style = { background_color = C.hairline }, child = W.column({ children = {} }) })

    local inner = W.container({
        width = W.length.Fixed(M.WIDTH), height = W.length.Fixed(M.HEIGHT),
        padding = { top = 16, right = 14, bottom = 14, left = 12 },
        style = { background_color = C.rail, border = { color = C.edge, width = 1, radius = S.leaf } },
        child = W.row({ spacing = 16, children = {
            W.column({ width = W.length.Fixed(M.NAV), height = W.length.Fill, spacing = 2, children = nav }),
            divider,
            content,
        } }),
    })
    return W.container({ padding = { top = 8, right = 8, bottom = 8, left = 8 }, style = { background_color = C.none }, child = inner })
end

function M.broken(W, C, S)
    return W.container({ padding = PAD, style = { background_color = C.rail, border = { radius = S.leaf } },
        child = txt(W, "Panel failed to draw: see the pinnacle log", C.dim, 13) })
end

return M
