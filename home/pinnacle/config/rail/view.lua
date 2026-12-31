-- State → Snowcap widget tree for one rail. Pure: takes the widget module (W),
-- colours (theme.colors) and sizes (theme.sizes) as arguments.
local ui = require("ui")
local songs = require("rail.songs")
local map = require("rail.map")
local glow = require("rail.glow")
local M = {}

M.image_ok = ui.image_ok
local function readable(path) return ui.image_ok(path) end
local veil = ui.veil

local MONO, SANS = ui.MONO, ui.SANS
local text, run, hairline = ui.text, ui.run, ui.hairline

-- Tag ids that hold at least one window, from each window's tag handles.
function M.occupied(window_tags)
    local set = {}
    for _, tags in pairs(window_tags) do -- pairs: a failed batch entry is a hole
        for _, t in ipairs(tags or {}) do set[t.id] = true end
    end
    return set
end

-- Rail tag model in `order`; props are { id, name, active, handle } for the
-- output's tags (a nil entry is a failed lookup). Names not present are skipped.
function M.tag_list(order, props, occupied)
    local by_name = {}
    for _, p in pairs(props) do by_name[p.name] = p end
    local tags = {}
    for _, name in ipairs(order) do
        local p = by_name[name]
        if p then
            tags[#tags + 1] = { id = p.id, name = name, active = p.active, occupied = occupied[p.id] == true,
                handle = p.handle }
        end
    end
    return tags
end

function M.tag_chip(W, C, S, tag)
    local height, bg, fg
    if tag.active then
        height, bg, fg = S.active, C.accent, C.on_accent
    elseif tag.occupied then
        height, bg, fg = S.occupied, C.chip, C.light
    else
        height, bg, fg = S.empty, C.none, C.dim
    end
    local border = { radius = S.radius }
    if tag.flagged and not tag.active then
        fg = C.alert
        border = { color = C.alert, width = 1, radius = S.radius }
    end
    local style = { background = { color = bg }, text_color = fg, border = border }
    -- under the pointer an idle chip fills; the active one is already lit
    local hover = tag.active and style or { background = { color = C.hover }, text_color = C.light, border = border }
    return W.button({
        width = W.length.Fixed(S.chip),
        height = W.length.Fixed(height),
        padding = { top = 0, right = 0, bottom = 0, left = 0 },
        on_press = { tag = tag.name },
        style = { active = style, hovered = hover, pressed = hover },
        -- Button doesn't centre its child; a Fill-height label lets valign do it.
        -- S.dots (Look → Tags): the chip's shape carries the state, an empty tag a dot
        child = text(W, S.dots and (tag.occupied or tag.active) and "" or S.dots and "·" or tag.name, fg, 13, MONO,
            tag.active and W.font.weight.SEMIBOLD or W.font.weight.NORMAL, W.length.Fill),
    })
end

local BARE = { text = true, light = true }

-- An icon's colour under its glow: the accent when lit, its own when that means
-- something, else the tint.
local function lamp_ink(C, lamp, role)
    if lamp.lit then return C.accent end
    if role == "dim" then return C.dim end
    return not BARE[role or "text"] and C[role] or C.tint
end

-- child over its glow, w × h; the button around it then draws nothing itself.
local function glowing(W, C, lamp, child, w, h)
    local clear = { background = { color = C.none } }
    return W.stack({ children = {
        W.Image({ handle = { path = lamp.glow }, width = W.length.Fixed(w), height = W.length.Fixed(h) }),
        child,
    } }), { active = clear, hovered = clear, pressed = clear }
end

local PAD = 6 -- above and below a status icon
local LIFT = glow.STYLE == "pool" and glow.LIFT or 0 -- room for the pool under a glyph
local function rise(lamp) return lamp and lamp.lit and LIFT > 0 and glow.RISE or 0 end

local function icon_height(S, icon)
    return 2 * PAD + LIFT + math.ceil(S.glyph * 1.25) + (icon.value and 1 + math.ceil(S.value * 1.25) or 0)
end

-- A folder button's miniatures: line px to a cell, two cells to a row.
local function mini_grid(S, n)
    -- over a pool the rows close up and sit high
    local line = S.folder // 2 - (LIFT > 0 and 4 or 2)
    return line, LIFT > 0 and glow.RISE or (S.folder - (n + 1) // 2 * line) // 2
end

-- Where an entry's glyphs sit in its button, for the picture behind them:
-- width, height, marks {glyph, x, y (from the centre), size}.
function M.marks(S, entry)
    if entry.folder and entry.open then
        return S.icon, S.folder, { { glyph = utf8.char(0xF0140), x = 0, y = 0, size = S.glyph } }
    elseif entry.folder then
        local line, top = mini_grid(S, #entry.minis)
        local out = {}
        for i, icon in ipairs(entry.minis) do
            local col, row = (i - 1) % 2, (i - 1) // 2
            out[i] = { glyph = icon.glyph, x = 3 + col * line + line // 2 - S.icon // 2,
                y = top + row * line + line // 2 - S.folder // 2, size = S.folder // 3 }
        end
        return S.icon, S.folder, out
    end
    local h = icon_height(S, entry.icon)
    return S.icon, h, { { glyph = entry.icon.glyph, x = 0,
        y = PAD + math.ceil(S.glyph * 1.25) // 2 - h // 2, size = S.glyph } }
end

-- lamp: { glow = picture, lit } or nil (no picture yet: the plate).
function M.status_icon(W, C, S, name, icon, open, lamp)
    local style = { background = { color = open and C.chip or C.plate }, border = { radius = S.radius } }
    local hover = { background = { color = C.hover }, border = { radius = S.radius } }
    local children = {
        text(W, icon.glyph, lamp and lamp_ink(C, lamp, icon.role) or open and C.accent or C[icon.role] or C.text,
            S.glyph, MONO, W.font.weight.NORMAL),
    }
    if icon.value then
        local role = icon.value_role or icon.role
        children[2] = text(W, icon.value, lamp and lamp_ink(C, lamp, role) or C[role] or C.text, S.value, MONO,
            W.font.weight.NORMAL)
    end
    local child = W.column({
        item_alignment = W.alignment.CENTER,
        width = W.length.Fill,
        spacing = 1 + (lamp and LIFT + rise(lamp) or 0),
        children = children,
    })
    -- icon.mark: a small alert sign in the corner, over the icon so nothing moves
    if icon.mark then
        child = W.stack({ children = { child, W.container({
            width = W.length.Fill,
            height = W.length.Fill,
            halign = W.alignment.END,
            valign = W.alignment.START,
            padding = { top = 0, right = 2, bottom = 0, left = 0 },
            style = { background = { color = C.none } },
            child = run(W, "󰀦", C.alert, 11, W.font.weight.NORMAL, MONO),
        }) } })
    end
    local pad, styles = PAD, { active = style, hovered = hover, pressed = hover }
    if lamp then
        child, styles = glowing(W, C, lamp, W.container({ width = W.length.Fill,
            padding = { top = pad - rise(lamp), right = 0, bottom = 0, left = 0 }, style = { background = { color = C.none } },
            child = child }), S.icon, icon_height(S, icon))
        pad = 0
    end
    return W.button({
        width = W.length.Fixed(S.icon),
        padding = { top = pad, right = 0, bottom = pad, left = 0 },
        on_press = { module = name },
        style = styles,
        child = child,
    })
end

-- Shut: the icons inside, in miniature, two to a row, so it says what it holds.
-- Open: a lit close button. Both are S.folder tall, so it never moves.
function M.folder_button(W, C, S, entry, lamp)
    local style, hover, child
    if entry.open and lamp then
        child = text(W, utf8.char(0xF0140), lamp_ink(C, lamp), S.glyph, MONO, W.font.weight.NORMAL,
            W.length.Fixed(S.folder - 2 * rise(lamp)))
    elseif entry.open then
        style = { background = { color = C.accent }, border = { radius = S.radius } }
        hover = style
        child = text(W, utf8.char(0xF0140), C.on_accent, S.glyph, MONO, W.font.weight.NORMAL, -- nf-md-chevron_down
            W.length.Fixed(S.folder))
    else
        style = { background = { color = C.plate }, border = { radius = S.radius } }
        hover = { background = { color = C.hover }, border = { radius = S.radius } }
        local line, top = mini_grid(S, #entry.minis)
        local rows = {}
        for i, icon in ipairs(entry.minis) do
            if i % 2 == 1 then rows[#rows + 1] = {} end
            local ink = lamp and lamp_ink(C, lamp, icon.role) or C[icon.role] or C.text
            table.insert(rows[#rows], text(W, icon.glyph, ink, S.folder // 3, MONO,
                W.font.weight.NORMAL, W.length.Fixed(line)))
        end
        for i, row in ipairs(rows) do rows[i] = W.row({ width = W.length.Fill, children = row }) end
        child = W.column({ width = W.length.Fill,
            padding = { top = top - rise(lamp), right = 3, bottom = 0, left = 3 }, children = rows })
    end
    local styles = { active = style, hovered = hover, pressed = hover }
    if lamp then child, styles = glowing(W, C, lamp, child, S.icon, S.folder) end
    return W.button({
        width = W.length.Fixed(S.icon),
        height = W.length.Fixed(S.folder),
        padding = { top = 0, right = 0, bottom = 0, left = 0 },
        on_press = { folder = entry.folder },
        style = styles,
        child = child,
    })
end

-- the outline that says "these belong together": a folder button and, open, its icons
-- The glows say what belongs together, so lit rails drop the outline.
local function etch(W, C, width)
    return W.column({ children = { hairline(W, C, width, C.cut), hairline(W, C, width, C.lip) } })
end

local function etch_down(W, C, height)
    local function stroke(color)
        return W.container({ width = W.length.Fixed(1), height = W.length.Fixed(height),
            style = { background = { color = color } }, child = W.column({ children = {} }) })
    end
    return W.row({ children = { stroke(C.cut), stroke(C.lip) } })
end

-- An open drawer: its own piece of the bar, etched above, below and along the
-- bar's inner edge. height: what its buttons stack to.
local function tray(W, C, S, held, height, side)
    local full = S.width - 1
    local icons = W.column({ item_alignment = W.alignment.CENTER, width = W.length.Fixed(full - 2), spacing = 4,
        padding = { top = 3, right = 0, bottom = 3, left = 0 }, children = held })
    local edge = etch_down(W, C, height + 6)
    return W.column({
        width = W.length.Fixed(full),
        children = { etch(W, C, W.length.Fixed(full)),
            W.row({ children = side == "right" and { edge, icons } or { icons, edge } }),
            etch(W, C, W.length.Fixed(full)) },
    })
end

-- The tags sit under the clock, so the time is one S.time slot whatever it shows.
local function clock(W, C, S, clk)
    local digits, gap = {}, 2
    if clk.face then
        digits[1] = W.Image({ handle = { path = clk.face }, width = W.length.Fixed(S.face),
            height = W.length.Fixed(S.face) })
    else
        local line = W.length.Fixed((S.time - gap) // 2)
        for i, s in ipairs({ clk.hh, clk.mm }) do
            digits[i] = text(W, s, C.accent, 17, MONO, W.font.weight.SEMIBOLD, line)
        end
    end
    local inset = clk.face and (S.time - S.face) // 2 or 0
    local slot = W.column({
        item_alignment = W.alignment.CENTER,
        width = W.length.Fill,
        height = W.length.Fixed(S.time),
        padding = { top = inset, right = 0, bottom = 0, left = 0 },
        spacing = gap,
        children = digits,
    })
    return W.column({
        item_alignment = W.alignment.CENTER,
        width = W.length.Fill,
        spacing = gap,
        children = {
            slot,
            text(W, clk.dow, C.text, 11, SANS, W.font.weight.NORMAL),
            text(W, clk.day, C.text, 11, SANS, W.font.weight.NORMAL),
        },
    })
end

-- The horizn mark; opens Horizon on this rail's monitor.
function M.logo_button(W, C, S, path)
    local function style(bg) return { background = { color = bg }, border = { width = 0, radius = S.radius } } end
    local size = W.length.Fixed(S.icon - 4)
    return W.button({
        width = W.length.Fixed(S.icon),
        height = W.length.Fixed(S.icon),
        padding = { top = 2, right = 2, bottom = 2, left = 2 },
        on_press = { horizon = true },
        style = { active = style(C.none), hovered = style(C.hover), pressed = style(C.hover) },
        child = W.Image({ handle = { path = path }, width = size, height = size }),
    })
end

-- model: { side = "left"|"right", tags = {...}, clock = {hh, mm, dow, day, open?}?, logo = path?,
--          status = { {name, icon, open}, ... }?, sky = path? }
function M.rail(W, C, S, model)
    local children = {}
    local function gap(height) return W.column({ height = height, children = {} }) end
    local top = {}
    if readable(model.logo) then top[1] = M.logo_button(W, C, S, model.logo) end
    -- the clock opens the calendar, or Horizon while there is no logo to do that
    local rest = model.clock and model.clock.open and C.hover or C.chip
    local button = model.clock and W.button({
        width = W.length.Fill,
        padding = { top = 6, right = 0, bottom = 6, left = 0 },
        on_press = #top > 0 and { calendar = true } or { horizon = true },
        style = {
            active = { background = { color = rest }, border = { width = 0, radius = S.radius } },
            hovered = { background = { color = C.hover }, border = { width = 0, radius = S.radius } },
            pressed = { background = { color = C.hover }, border = { width = 0, radius = S.radius } },
        },
        child = clock(W, C, S, model.clock),
    })
    if button then top[#top + 1] = button end
    if #top > 0 and not model.mid then
        for _, b in ipairs(top) do children[#children + 1] = b end
        children[#children + 1] = gap(W.length.Fixed(10))
    end
    for _, tag in ipairs(model.tags) do
        children[#children + 1] = M.tag_chip(W, C, S, tag)
    end
    -- tablet mode: mid-rail, under the thumb
    if #top > 0 and model.mid then
        children[#children + 1] = gap(W.length.Fill)
        for _, b in ipairs(top) do children[#children + 1] = b end
    end
    if model.status and #model.status > 0 then
        children[#children + 1] = gap(W.length.Fill)
        -- widget(lamp), lit under the pointer or while its popover is up
        local function hovered(entry, key, on, widget)
            local halo = entry.halo
            if not (W.stack and halo and readable(halo.rest) and readable(halo.lit)) then return widget(nil) end
            on = on or model.hot == key
            return W.mouse_area({ on_enter = { enter = key }, on_exit = { exit = key },
                child = widget({ glow = on and halo.lit or halo.rest, lit = on }) })
        end
        local held, tall, after = {}, 0, nil
        -- a line between neighbours; a drawer brings its own edges
        local function add(widget, kind)
            if after == "button" and kind == "button" then
                children[#children + 1] = etch(W, C, W.length.Fixed(S.icon - 12))
            end
            children[#children + 1] = widget
            after = kind
        end
        local function hold(widget, height)
            tall = tall + height + (#held > 0 and 4 or 0)
            held[#held + 1] = widget
        end
        for _, entry in ipairs(model.status) do
            local function icon(lamp) return M.status_icon(W, C, S, entry.name, entry.icon, entry.open, lamp) end
            if entry.folder then
                local button = hovered(entry, entry.name, false,
                    function(lamp) return M.folder_button(W, C, S, entry, lamp) end)
                if entry.open then
                    hold(button, S.folder)
                    add(tray(W, C, S, held, tall, model.side), "drawer")
                    held, tall = {}, 0
                else
                    add(button, "button")
                end
            elseif entry.tray then
                hold(hovered(entry, entry.name, entry.open, icon), icon_height(S, entry.icon))
            else
                add(hovered(entry, entry.name, entry.open, icon), "button")
            end
        end
    end

    local column = W.column({
        item_alignment = W.alignment.CENTER,
        width = W.length.Fill,
        height = W.length.Fill,
        spacing = 4,
        padding = { top = 10, right = 0, bottom = 10, left = 0 },
        children = children,
    })
    -- model.sky: the weather's picture, the rail's own size (rail/sky.lua), under the icons
    if W.stack and readable(model.sky) then
        column = W.stack({ children = {
            W.Image({ handle = { path = model.sky }, width = W.length.Fill, height = W.length.Fill,
                content_fit = W.image.content_fit.NONE }),
            column,
        } })
    end
    local body = W.container({
        width = W.length.Fixed(S.width - 1),
        height = W.length.Fill,
        style = { background = { color = C.bar } },
        child = column,
    })
    -- Snowcap borders are all-sides, so the inner-edge hairline is its own 1px strip.
    local line = W.container({
        width = W.length.Fixed(1),
        height = W.length.Fill,
        style = { background = { color = C.hairline } },
        child = W.column({ children = {} }),
    })
    return W.row({
        height = W.length.Fill,
        children = model.side == "right" and { line, body } or { body, line },
    })
end

-- Nerd Font icons live in the Private Use Areas; Josefin Sans has none of them.
local function is_icon(cp) return (cp >= 0xE000 and cp <= 0xF8FF) or cp >= 0xF0000 end

-- One run split into Sans text and Mono icon pieces, appended to out.
function M.runs(W, out, s, color, pixels, weight)
    local piece, icon = {}, nil
    local function flush()
        if #piece > 0 then
            out[#out + 1] = run(W, table.concat(piece), color, pixels, weight, icon and MONO or SANS)
        end
        piece = {}
    end
    local ok = pcall(function()
        for _, cp in utf8.codes(s) do
            local this = is_icon(cp)
            if this ~= icon then flush(); icon = this end
            piece[#piece + 1] = utf8.char(cp)
        end
    end)
    if not ok then piece, icon = { s }, false end -- invalid UTF-8: draw it as one run
    flush()
    return out
end

-- Waybar tooltips write "Label: value" as one plain run; split it so the label
-- can be dim. Only a line's first run, so marked-up labels keep their own runs.
local function split_label(runs)
    local first = runs[1]
    local colon = first and first.text:find(": ", 1, true)
    if not colon then return runs end
    local out = {
        { text = first.text:sub(1, colon), small = first.small, bold = first.bold },
        { text = first.text:sub(colon + 1), small = first.small, bold = first.bold },
    }
    for i = 2, #runs do out[#out + 1] = runs[i] end
    return out
end

local function heading(W, C, label, first)
    return ui.heading(W, C, label, { top = first and 0 or 14, bottom = 6 })
end

local function divider(W, C)
    return W.column({
        width = W.length.Fill,
        padding = { top = 12, right = 0, bottom = 8, left = 0 },
        children = { hairline(W, C, W.length.Fill) },
    })
end

local card

-- A tooltip line that only names the popout again, icons and spacing aside.
local function repeats(line, title)
    local s = {}
    for _, r in ipairs(line.runs) do s[#s + 1] = r.text end
    s = table.concat(s):gsub("[^%w]", "")
    return s:lower() == tostring(title or ""):gsub("[^%w]", ""):lower()
end

-- lines: markup.parse output; buttons: { {label, cmd}, ... } (modules.buttons);
-- head: { glyph, title } (modules.head).
-- The song list, with the feed's controls under it. Its chips replace the
-- playlist buttons, which sit last, so the other buttons keep their index.
function M.songs(W, C, S, frame, picked, buttons, head, overlay)
    local controls = {}
    for _, b in ipairs(buttons) do
        if not b.list then controls[#controls + 1] = b end
    end
    return card(W, C, S, head, songs.rows(W, C, S, frame, picked), controls, nil, nil, overlay)
end

function M.popover(W, C, S, lines, buttons, head, overlay)
    local rows, first, after_rule = {}, true, false
    for _, line in ipairs(lines) do
        if line.label then
            -- a section heading: what follows is content, not the trailing snark
            after_rule = false
            rows[#rows + 1] = heading(W, C, line.label, #rows == 0)
        elseif line.rule then
            -- a rule with nothing above it (its title was dropped) divides nothing
            if #rows > 0 then
                after_rule = true
                rows[#rows + 1] = divider(W, C)
            end
        elseif #line.runs == 0 then
            if #rows > 0 then rows[#rows + 1] = ui.spacer(W, 6) end
        elseif not (first and repeats(line, head and head.title)) then
            local runs = after_rule and line.runs or split_label(line.runs)
            local texts = {}
            for _, r in ipairs(runs) do
                local color = (after_rule or r.text:match("^%s*(.-)%s*$"):sub(-1) == ":") and C.dim or C.text
                local weight = r.bold and W.font.weight.SEMIBOLD or W.font.weight.NORMAL
                local px = r.small and 11 or after_rule and 12 or 13
                M.runs(W, texts, r.text, color, px, weight)
            end
            rows[#rows + 1] = W.row({ children = texts })
        end
        if #line.runs > 0 then first = false end
    end

    return card(W, C, S, head, rows, buttons, nil, nil, overlay)
end

-- A forecast slot: kids on a faint rounded tile under its own sky (b.sky), or
-- bare in the same space when the slot is clear. Hidden tabs load no picture.
local function slot(W, C, S, child, sky, width)
    local drawn = C.light ~= C.none and W.stack ~= nil and readable(sky)
    local base = W.container({
        width = width,
        padding = { top = 2, right = 2, bottom = 2, left = 2 },
        style = drawn and { border = { color = C.rim, width = 1, radius = S.radius } } or nil,
        child = child,
    })
    return drawn and veil(W, base, sky, 2) or base
end

-- buttons ({label}) are sent as {action = i}. B: colours for the content tray
-- alone (the weather box), else C. overlay: path of a picture drawn over it (the sky).
function card(W, C, S, head, rows, buttons, tabs, B, overlay)
    local footer
    if buttons and #buttons > 0 then
        local row, listed = {}, {}
        for i, b in ipairs(buttons) do
            local into = b.list and listed or row
            into[#into + 1] = ui.chip(W, C, S, b.label, { action = i })
        end
        footer = W.row({ spacing = 6, children = row })
        -- playlists go two to a line under the controls: one row would run off the screen
        if #listed > 0 then
            local lines = { footer }
            for i = 1, #listed, 2 do
                lines[#lines + 1] = W.row({ spacing = 6, children = { listed[i], listed[i + 1] } })
            end
            footer = W.column({ spacing = 6, children = lines })
        end
    end
    return ui.card(W, C, S, { glyph = head and head.glyph, title = head and head.title, tabs = tabs, rows = rows,
        footer = footer, box = B, over = function(box) return veil(W, box, overlay, 6) end })
end

local function str(v) return v == nil and "" or tostring(v) end

-- A feed-named palette key ("STAR", or {key, alpha}) as a colour, or fallback.
-- Ghost panes hand C.none in for C.palette, which has no keys, so they fall back.
local function paint(C, spec, fallback)
    local key, alpha = spec, nil
    if type(spec) == "table" then key, alpha = spec.key, spec.alpha end
    local c = type(key) == "string" and type(C.palette) == "table" and C.palette[key] or nil
    if not (type(c) == "table" and c.red) then return fallback end
    if alpha then return { red = c.red, green = c.green, blue = c.blue, alpha = alpha } end
    return c
end

local function badge(W, C, S, item)
    return W.container({
        padding = { top = 2, right = 8, bottom = 2, left = 8 },
        style = { background = { color = C.chip }, border = { radius = S.pill } },
        child = run(W, str(item.text), paint(C, item.key, C.light), 11, W.font.weight.SEMIBOLD),
    })
end

-- Structured popover blocks (a feed's `popover.tabs[i].blocks`), plain text
-- coloured by role here. Unknown block types are skipped.
local block = {}

-- A pre-rendered PNG ({path, width, height}) standing in for a run: how the
-- feed draws text Snowcap can't, e.g. a sunny glow (weather.py, glow_png).
local function picture(W, img)
    if type(img) ~= "table" or not readable(img.path) then return nil end
    local w, h = tonumber(img.width), tonumber(img.height)
    if not (w and h) then return nil end
    return W.Image({ handle = { path = img.path }, width = W.length.Fixed(w), height = W.length.Fixed(h) })
end

function block.hero(W, C, b, S)
    local glow = type(b.glow) == "table" and b.glow or {}
    local head = { run(W, str(b.title), C.light, 15, W.font.weight.SEMIBOLD) }
    local glyph = picture(W, glow.glyph)
    if glyph then
        table.insert(head, 1, glyph)
    elseif b.glyph then
        table.insert(head, 1, run(W, str(b.glyph) .. "  ", C.mood_accent or (b.accent and C.accent) or C.light, 16, W.font.weight.NORMAL, MONO))
    end
    local left = { W.row({ item_alignment = W.alignment.CENTER, children = head }) }
    for i, l in ipairs(type(b.lines) == "table" and b.lines or {}) do
        local marked = i == b.mark_line
        left[#left + 1] = run(W, str(l), marked and C.light or C.text, 12,
            marked and W.font.weight.SEMIBOLD or W.font.weight.NORMAL)
    end
    local badges = {}
    for _, item in ipairs(type(b.badges) == "table" and b.badges or {}) do badges[#badges + 1] = badge(W, C, S, item) end
    if #badges > 0 then
        left[#left + 1] = W.row({ spacing = 4, padding = { top = 4, right = 0, bottom = 0, left = 0 }, children = badges })
    end
    return W.row({
        width = W.length.Fill,
        item_alignment = W.alignment.CENTER,
        children = {
            W.column({ width = W.length.Fill, spacing = 3, children = left }),
            picture(W, glow.value) or run(W, str(b.value), C.mood_heat or C.light, 32, W.font.weight.SEMIBOLD),
        },
    })
end

function block.section(W, C, b, _, first) return heading(W, C, str(b.label), first) end

function block.rule(W, C) return divider(W, C) end

function block.note(W, C, b)
    return W.text({
        text = str(b.text),
        width = W.length.Fill,
        style = { color = C.dim, pixels = 12, font = { family = W.font.family.Name(SANS) } },
    })
end

-- What the weather service has in force here: { rows = { {event, until, role}, ... }, note? }.
-- The worst three; a check that failed says so (note) rather than "none".
local function alerts(W, C, a)
    local rows, kids = type(a.rows) == "table" and a.rows or {}, {}
    if #rows == 0 then return run(W, str(a.note or "No alerts here"), C.dim, 12, W.font.weight.NORMAL) end
    for i = 1, math.min(3, #rows) do
        local r = rows[i]
        local words = { run(W, str(r.event), C.light, 13, W.font.weight.SEMIBOLD) }
        if r["until"] ~= "" then words[2] = run(W, str(r["until"]), C.dim, 11, W.font.weight.NORMAL) end
        kids[i] = W.row({ spacing = 8, item_alignment = W.alignment.CENTER, children = {
            run(W, "󰀦", C[r.role] or C.text, 16, W.font.weight.NORMAL, MONO),
            W.column({ spacing = 1, children = words }),
        } })
    end
    if #rows > 3 then kids[4] = run(W, "+" .. #rows - 3 .. " more", C.dim, 11, W.font.weight.NORMAL) end
    return W.column({ width = W.length.Fill, spacing = 6, children = kids })
end

-- The weather map as it stands (rail/map.lua), and the alerts in force; pressing the map
-- opens the big one (rail/bigmap.lua). b.map: what rail/radar.lua adds; a feed from before
-- the map had layers gets its finished frame shown as it is.
-- A ghost pane holds the space without loading an image.
function block.radar(W, C, b, S)
    local frames = type(b.frames) == "table" and b.frames or {}
    local words = type(b.alerts) == "table" and alerts(W, C, b.alerts) or nil
    if #frames == 0 then return words end
    local o = type(b.map) == "table" and b.map or {}
    local i, caption = map.at(frames, o.frame)
    local side = ui.pane_width(S)
    local picture
    if C.light == C.none then
        picture = W.column({ width = W.length.Fixed(side), height = W.length.Fixed(side), children = {} })
    elseif o.state then
        picture = W.mouse_area({ on_press = { map = "big" }, interaction = W.mouse.interaction.POINTER,
            child = map.stack(W, map.paths(b, o, "small"), side, side) })
    else
        picture = map.stack(W, { frames[i].path }, side, side)
    end
    local kids = { picture, W.row({ width = W.length.Fill, item_alignment = W.alignment.CENTER, children = {
        W.column({ width = W.length.Fill, children = { run(W, caption, C.dim, 12, W.font.weight.NORMAL) } }),
        o.state and ui.chip(W, C, S, "Bigger map", { map = "big" }) or nil,
    } }) }
    if words then
        kids[3] = heading(W, C, "Alerts here", true)
        kids[4] = words
    end
    return W.column({ width = W.length.Fill, spacing = 6, children = kids })
end

function block.badges(W, C, b, S)
    local items = {}
    for _, item in ipairs(type(b.items) == "table" and b.items or {}) do items[#items + 1] = badge(W, C, S, item) end
    return W.row({ spacing = 4, padding = { top = 4, right = 0, bottom = 0, left = 0 }, children = items })
end

-- {label, value, marked?, role?} cells, two to a row; the label sits small above the value.
-- role ("live", "accent", ...) colours the value in that theme colour.
function block.grid(W, C, b)
    local cells, rows = type(b.cells) == "table" and b.cells or {}, {}
    for i = 1, #cells, 2 do
        local pair = {}
        for j = i, i + 1 do
            local c = cells[j]
            pair[#pair + 1] = W.column({
                width = W.length.Fill,
                spacing = 1,
                children = c and {
                    run(W, str(c[1]), C.dim, 11, W.font.weight.NORMAL),
                    run(W, str(c[2]), type(c[4]) == "string" and type(C[c[4]]) == "table" and C[c[4]].red and C[c[4]]
                        or c[3] and C.light or C.text, 13, c[3] and W.font.weight.SEMIBOLD or W.font.weight.NORMAL),
                } or {},
            })
        end
        rows[#rows + 1] = W.row({ width = W.length.Fill, spacing = 12, children = pair })
    end
    return W.column({ width = W.length.Fill, spacing = 8, children = rows })
end

-- Equal columns of {label, glyph, value, note?}, centred.
function block.columns(W, C, b)
    local cols = {}
    for _, c in ipairs(type(b.cols) == "table" and b.cols or {}) do
        local kids = {
            text(W, str(c[1]), C.dim, 11, SANS, W.font.weight.NORMAL),
            text(W, str(c[2]), C.light, 18, MONO, W.font.weight.NORMAL),
            text(W, str(c[3]), C.text, 13, SANS, W.font.weight.NORMAL),
        }
        if c[4] then kids[4] = text(W, str(c[4]), C.dim, 11, SANS, W.font.weight.NORMAL) end
        cols[#cols + 1] = W.column({
            width = W.length.Fill,
            item_alignment = W.alignment.CENTER,
            spacing = 3,
            children = kids,
        })
    end
    return W.row({ width = W.length.Fill, children = cols })
end

-- Rows of {label, glyph, value, note?, role?} on fixed tab stops; the note is
-- right-aligned. role colours the glyph: a theme role ("alert") or a palette key.
-- b.label_width widens the first stop (default 48).
function block.table(W, C, b)
    local rows = {}
    local lw = tonumber(b.label_width) or 48
    for _, r in ipairs(type(b.rows) == "table" and b.rows or {}) do
        local mark = type(r[5]) == "string" and type(C[r[5]]) == "table" and C[r[5]].red and C[r[5]]
            or paint(C, r[5], C.light)
        local cells = {
            W.text({ text = str(r[1]), width = W.length.Fixed(lw),
                style = { color = C.dim, pixels = 13, font = { family = W.font.family.Name(SANS) } } }),
            W.text({ text = str(r[2]), width = W.length.Fixed(32),
                style = { color = mark, pixels = 16, font = { family = W.font.family.Name(MONO) } } }),
            W.text({ text = str(r[3]), width = W.length.Fill,
                style = { color = C.text, pixels = 13, font = { family = W.font.family.Name(SANS) } } }),
        }
        if r[4] then
            cells[4] = W.text({ text = str(r[4]), width = W.length.Fixed(48), halign = W.alignment.END,
                style = { color = C.dim, pixels = 12, font = { family = W.font.family.Name(SANS) } } })
        end
        rows[#rows + 1] = W.row({ width = W.length.Fill, item_alignment = W.alignment.CENTER, children = cells })
    end
    return W.column({ width = W.length.Fill, spacing = 6, children = rows })
end

local TRACK = 90 -- range bar track px; sized so a days row fits the pane (see block.days)

-- One day's lo..hi on the week's min..max scale, as fixed-width blocks
-- (Snowcap has no gradients): the low half in the low's colour, the high half in the high's.
function M.range_bar(W, C, lo, hi, min, max, lo_key, hi_key)
    local span = math.max(1, max - min)
    local w = math.min(TRACK, math.max(4, math.floor((hi - lo) / span * TRACK + 0.5)))
    local x = math.max(0, math.min(math.floor((lo - min) / span * TRACK + 0.5), TRACK - w))
    local function seg(px, color)
        return W.container({ width = W.length.Fixed(px), height = W.length.Fixed(4),
            style = { background = { color = color }, border = { radius = { top_left = 2, top_right = 2,
                bottom_right = 2, bottom_left = 2 } } },
            child = W.column({ children = {} }) })
    end
    local half = math.floor(w / 2)
    return W.container({
        width = W.length.Fixed(TRACK),
        style = { background = { color = C.hairline } },
        child = W.row({ children = { seg(x, C.none), seg(half, paint(C, lo_key, C.text)),
            seg(w - half, paint(C, hi_key, C.light)) } }),
    })
end

local function pop_run(W, C, s, spec, width, halign)
    return W.text({ text = str(s), width = width, halign = halign,
        style = { color = paint(C, spec, C.dim), pixels = 11,
            font = { family = W.font.family.Name(SANS),
                weight = type(spec) == "table" and spec.bold and W.font.weight.SEMIBOLD or W.font.weight.NORMAL } } })
end

-- Equal columns of {label, glyph, temp, pop?, sky?}, each coloured by its own palette keys.
function block.hours(W, C, b, S)
    local cols = {}
    for _, s in ipairs(type(b.slots) == "table" and b.slots or {}) do
        local kids = {
            text(W, str(s.label), C.dim, 11, SANS, W.font.weight.NORMAL),
            text(W, str(s.glyph), paint(C, s.glyph_key, C.light), 18, MONO, W.font.weight.NORMAL),
            text(W, str(s.temp), paint(C, s.heat_key, C.text), 13, SANS, W.font.weight.NORMAL),
        }
        if s.pop and s.pop ~= "" then kids[4] = pop_run(W, C, s.pop, s.pop_spec, W.length.Fill, W.alignment.CENTER) end
        cols[#cols + 1] = slot(W, C, S, W.column({ width = W.length.Fill, item_alignment = W.alignment.CENTER,
            spacing = 3, children = kids }), s.sky, W.length.Fill)
    end
    return W.row({ width = W.length.Fill, spacing = 2, children = cols })
end

-- day 44 + glyph 28 + lo 30 + bar 90 + hi 30 + five 3px gaps = 237 of the 272px pane,
-- less the tile's 4; the rain chance fills the last 31 ("100%" at 11px needs ~28).
function block.days(W, C, b, S)
    local rows = {}
    for _, r in ipairs(type(b.rows) == "table" and b.rows or {}) do
        local function num(v, key, align)
            return W.text({ text = str(v) .. "°", width = W.length.Fixed(30), halign = align,
                style = { color = paint(C, key, C.text), pixels = 12, font = { family = W.font.family.Name(SANS) } } })
        end
        rows[#rows + 1] = slot(W, C, S, W.row({ width = W.length.Fill, item_alignment = W.alignment.CENTER,
            spacing = 3, children = {
            W.text({ text = str(r.day) .. (r.mark and " •" or ""), width = W.length.Fixed(44),
                style = { color = r.mark and C.light or C.dim, pixels = 13, font = { family = W.font.family.Name(SANS) } } }),
            W.text({ text = str(r.glyph), width = W.length.Fixed(28),
                style = { color = paint(C, r.glyph_key, C.light), pixels = 16, font = { family = W.font.family.Name(MONO) } } }),
            num(r.lo, r.lo_key, W.alignment.END),
            M.range_bar(W, C, tonumber(r.lo) or 0, tonumber(r.hi) or 0, tonumber(b.min) or 0, tonumber(b.max) or 0,
                r.lo_key, r.hi_key),
            num(r.hi, r.hi_key, W.alignment.START),
            pop_run(W, C, r.pop, r.pop_spec, W.length.Fill, W.alignment.END),
        } }), r.sky, W.length.Fill)
    end
    return W.column({ width = W.length.Fill, spacing = 4, children = rows })
end

-- panel: { tabs = { {name, blocks}, ... } }; tab: the open tab's index. The
-- tab bar sits on the card; the open tab sits in a box drawn in B (sky's
-- weather colours), else C.
function M.panel(W, C, S, panel, tab, buttons, B, overlay, head)
    B = B or C
    local tabs = type(panel) == "table" and type(panel.tabs) == "table" and panel.tabs or {}
    tab = tabs[tab] and tab or 1
    local rows, top = {}, nil
    if #tabs > 1 then
        local options = {}
        for i, t in ipairs(tabs) do options[i] = { label = t.name, on = i == tab, msg = { tab = i } } end
        top = ui.segmented(W, C, S, options, true)
    end
    local function pane(i, colors)
        local kids = {}
        local blocks = type(tabs[i].blocks) == "table" and tabs[i].blocks or {}
        for j, b in ipairs(blocks) do
            local f = type(b) == "table" and block[b.type]
            if f then kids[#kids + 1] = f(W, colors, b, S, j == 1) end
        end
        return W.column({ width = W.length.Fixed(ui.pane_width(S)), children = kids })
    end
    if #tabs == 1 then
        rows[#rows + 1] = pane(1, B)
    elseif #tabs > 1 then
        -- Snowcap can't measure, so every tab is laid out side by side: the
        -- open one first, the rest invisible and scrolled off to the right. The
        -- row takes the tallest tab's height, so switching never resizes the card.
        -- A scrollable, because a row would squeeze them into the card's width.
        local ghost = setmetatable({}, { __index = function() return C.none end })
        local panes = { pane(tab, B) }
        for i = 1, #tabs do
            if i ~= tab then panes[#panes + 1] = pane(i, ghost) end
        end
        rows[#rows + 1] = W.scrollable({
            width = W.length.Fill,
            direction = { horizontal = { width_pixels = 0, scroller_width_pixels = 0 } },
            child = W.row({ children = panes }),
        })
    end
    -- the weather picture belongs to the first tab (Now) alone
    return card(W, C, S, head, rows, buttons, top, B, tab == 1 and overlay or nil)
end

-- Drawn when M.rail throws, so a bad module never removes the rail.
function M.broken(W, C, S)
    return W.container({
        width = W.length.Fixed(S.width),
        height = W.length.Fill,
        style = { background = { color = C.bar } },
        child = text(W, "!", C.dim, 13, MONO, W.font.weight.NORMAL),
    })
end

return M
