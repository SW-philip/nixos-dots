-- The pieces every popout is built from, so they can't drift apart. Pure: takes
-- the widget module (W), colours (C) and sizes (S) as arguments.
local M = {}

local MONO = "JetBrainsMono Nerd Font"
local SANS = "Josefin Sans"
M.MONO, M.SANS = MONO, SANS

-- Snowcap borders and containers need this much room inside the card and a tray.
function M.pane_width(S) return S.popover_width - 28 - 2 * S.tray_pad end

-- Centred text filling its box.
function M.text(W, s, color, pixels, family, weight, height)
    return W.text({
        text = s,
        width = W.length.Fill,
        height = height,
        halign = W.alignment.CENTER,
        valign = W.alignment.CENTER,
        style = { color = color, pixels = pixels, font = { family = W.font.family.Name(family), weight = weight } },
    })
end

-- Left-aligned text only as wide as it is.
function M.run(W, s, color, pixels, weight, family)
    return W.text({
        text = s,
        width = W.length.Shrink,
        halign = W.alignment.START,
        style = { color = color, pixels = pixels,
            font = { family = W.font.family.Name(family or SANS), weight = weight } },
    })
end

function M.spacer(W, px) return W.column({ height = W.length.Fixed(px), children = {} }) end

function M.hairline(W, C, width, color)
    return W.container({
        width = width,
        height = W.length.Fixed(1),
        style = { background = { color = color or C.hairline } },
        child = W.column({ children = {} }),
    })
end

-- A section heading: uppercase in the accent, then a rule to the edge.
-- opts: top, bottom (padding px), trailing (dim text after the rule).
function M.heading(W, C, label, opts)
    opts = opts or {}
    local kids = { M.run(W, label:upper(), C.mood_accent or C.accent, 10, W.font.weight.SEMIBOLD),
        M.hairline(W, C, W.length.Fill, C.mood_rule) }
    if opts.trailing then kids[3] = M.run(W, opts.trailing, C.dim, 10, W.font.weight.NORMAL) end
    return W.column({
        width = W.length.Fill,
        padding = { top = opts.top or 0, right = 0, bottom = opts.bottom or 0, left = 0 },
        children = { W.row({ width = W.length.Fill, item_alignment = W.alignment.CENTER, spacing = 8,
            children = kids }) },
    })
end

-- Button styles: filled and outlined at rest so it reads as clickable; fill
-- (a toggle that's on) replaces both.
function M.button_styles(C, S, fg, fill)
    local function style(bg)
        return { background = { color = bg }, text_color = fg,
            border = { color = fill or C.edge, width = 1, radius = S.button } }
    end
    return { active = style(fill or C.chip), hovered = style(fill or C.hover), pressed = style(fill or C.hover) }
end

-- state: true when switched on, "warn" when armed (the next press acts), else
-- normal. Without a message the button is unavailable.
function M.chip(W, C, S, label, msg, state)
    local on, warn = state == true, state == "warn"
    local fg = on and C.on_accent or warn and C.alert or msg and C.text or C.dim
    local pad = { top = 4, right = 10, bottom = 4, left = 10 }
    local child = M.run(W, label, fg, 12, on and W.font.weight.SEMIBOLD or W.font.weight.NORMAL)
    local styles = M.button_styles(C, S, fg, on and C.accent or nil)
    if warn then for _, st in pairs(styles) do st.border.color = C.alert end end
    if not msg then return W.container({ padding = pad, style = styles.active, child = child }) end
    return W.button({ padding = pad, on_press = msg, style = styles, child = child })
end

-- Tabs and either-or controls: one track, the lit option accent-filled.
-- options: { {label, on?, msg?}, ... }; fill spreads them over the full width.
function M.segmented(W, C, S, options, fill)
    local accent = C.mood_accent or C.accent
    local segs = {}
    for i, o in ipairs(options or {}) do
        local fg = o.on and C.on_accent or (o.msg and C.text) or C.dim
        local function style(bg) return { background = { color = bg }, text_color = fg, border = { radius = S.pill } } end
        local weight = o.on and W.font.weight.SEMIBOLD or W.font.weight.NORMAL
        local label = tostring(o.label or "")
        local props = {
            width = fill and W.length.Fill or nil,
            height = W.length.Fixed(28),
            padding = { top = 0, right = fill and 0 or 14, bottom = 0, left = fill and 0 or 14 },
            child = fill and M.text(W, label, fg, 13, SANS, weight, W.length.Fixed(28)) or W.text({
                text = label, width = W.length.Shrink, height = W.length.Fixed(28), valign = W.alignment.CENTER,
                style = { color = fg, pixels = 13, font = { family = W.font.family.Name(SANS), weight = weight } } }),
        }
        if o.msg then
            local rest, hover = o.on and accent or C.none, o.on and accent or C.hover
            props.on_press = o.msg
            props.style = { active = style(rest), hovered = style(hover), pressed = style(hover) }
            segs[i] = W.button(props)
        else
            props.style = style(o.on and accent or C.none)
            segs[i] = W.container(props)
        end
    end
    return W.container({
        width = fill and W.length.Fill or nil,
        padding = { top = 3, right = 3, bottom = 3, left = 3 },
        style = { background = { color = C.well }, border = { color = C.edge, width = 1, radius = S.pill } },
        child = W.row({ width = fill and W.length.Fill or nil, spacing = 3, children = segs }),
    })
end

-- Pickable lines and their total height. items: { {child, on?, msg?, tall?} or {heading}, ... };
-- row: a line's height, tall items' their own.
function M.options(W, C, S, items, row)
    local fill, rows, total = W.length.Fill, {}, 0
    for i, it in ipairs(items or {}) do
        local height = it.tall or row
        total = total + height
        local function style(bg)
            return { background = { color = bg }, text_color = C.text, border = { radius = S.button } }
        end
        if it.heading then
            rows[i] = W.container({ width = fill, height = W.length.Fixed(height),
                padding = { top = 8, right = 8, bottom = 0, left = 8 }, style = style(C.none),
                child = M.heading(W, C, it.heading) })
        else
            local props = {
                width = fill, height = W.length.Fixed(height),
                padding = { top = 0, right = 8, bottom = 0, left = 8 },
                child = W.row({ width = fill, height = fill, spacing = 8, item_alignment = W.alignment.CENTER, children = {
                    W.column({ width = fill, children = { it.child } }),
                    M.run(W, it.on and "󰄬" or "", C.mood_accent or C.accent, 14, W.font.weight.NORMAL, MONO),
                } }),
            }
            if it.msg then
                props.on_press = it.msg
                props.style = { active = style(C.none), hovered = style(C.hover), pressed = style(C.hover) }
                rows[i] = W.button(props)
            else
                props.style = style(C.none)
                rows[i] = W.container(props)
            end
        end
    end
    return rows, total
end

-- A dropdown that opens in place and pushes what's below it down.
-- o: open, toggle (message), current (widget), items (M.options),
-- row (a line's height, default 30), max (the open list's height, default 240).
function M.dropdown(W, C, S, o)
    local fill = W.length.Fill
    local styles = M.button_styles(C, S, C.text)
    if o.open then styles.active = styles.hovered end
    local head = W.button({ width = fill, padding = { top = 6, right = 10, bottom = 6, left = 10 },
        on_press = o.toggle, style = styles,
        child = W.row({ width = fill, spacing = 8, item_alignment = W.alignment.CENTER, children = {
            W.column({ width = fill, children = { o.current } }),
            M.run(W, o.open and "󰅃" or "󰅀", C.dim, 14, W.font.weight.NORMAL, MONO),
        } }) })
    if not o.open then return head end

    local rows, total = M.options(W, C, S, o.items, o.row or 30)
    local list = W.scrollable({
        width = fill,
        height = W.length.Fixed(math.min(total, o.max or 240)),
        direction = { vertical = { width_pixels = 4, scroller_width_pixels = 4 } },
        child = W.column({ width = fill, padding = { top = 0, right = 8, bottom = 0, left = 0 }, children = rows }),
    })
    return W.column({ width = fill, spacing = 4, children = { head, W.container({
        width = fill, padding = { top = 4, right = 4, bottom = 4, left = 4 },
        style = { background = { color = C.rail }, border = { color = C.edge, width = 1, radius = S.button } },
        child = list,
    }) } })
end

-- The icon and name at the top of every popout; close is the × button's message.
function M.header(W, C, S, glyph, title, close)
    local kids = {
        M.run(W, glyph or "", C.mood_accent or C.accent, 16, W.font.weight.NORMAL, MONO),
        M.run(W, title or "", C.light, 15, W.font.weight.SEMIBOLD),
    }
    if close then
        kids[3] = W.column({ width = W.length.Fill, children = {} })
        kids[4] = M.chip(W, C, S, "×", close)
    end
    return W.row({ width = W.length.Fill, height = W.length.Fixed(24), item_alignment = W.alignment.CENTER,
        spacing = 8, children = kids })
end

-- A sunken tray: the card holds one for content and one for actions, so they
-- don't run together.
function M.tray(W, C, S, child, framed, halign)
    local border = { color = C.rim, width = 1, radius = S.pill }
    if framed and C.frame then border = { color = C.frame, width = 1, radius = S.pill } end
    return W.container({
        width = W.length.Fill,
        halign = halign,
        padding = { top = S.tray_pad, right = S.tray_pad, bottom = S.tray_pad, left = S.tray_pad },
        style = { background = { color = C.well }, border = border },
        child = child,
    })
end

-- Snowcap panics, and takes Pinnacle with it, on an image it can't load. A hook so the
-- otherwise pure view can be tested with made-up paths.
function M.image_ok(path)
    if type(path) ~= "string" then return false end
    local f = io.open(path, "rb")
    if not f then return false end
    f:close()
    return true
end

-- The picture at path laid over base and cropped to it, inset px clear of its
-- rounded corners; base alone when there's no picture to draw.
-- An image draws past its own bounds; only a stack's upper layers are
-- clipped. So the picture sits in an inner stack.
function M.veil(W, base, path, inset)
    if not (W.stack and M.image_ok(path)) then return base end
    local fill = W.length.Fill
    local inner = W.stack({ children = {
        W.column({ width = fill, height = fill, children = {} }),
        W.Image({ handle = { path = path }, width = fill, height = fill, content_fit = W.image.content_fit.NONE }),
    } })
    return W.stack({ children = { base, W.container({ width = fill, height = fill,
        padding = { top = inset, right = inset, bottom = inset, left = inset }, child = inner }) } })
end

-- The frame around every popout: header, tabs, content tray, action tray.
-- o: glyph, title, close?, tabs? (widget), rows, footer? (widget),
-- box? (colours for the content tray alone), over? (wraps the content tray).
function M.card(W, C, S, o)
    local blocks = { M.header(W, C, S, o.glyph, o.title, o.close), M.spacer(W, 8) }
    if o.tabs then
        blocks[#blocks + 1] = o.tabs
        blocks[#blocks + 1] = M.spacer(W, 8)
    end
    local box = M.tray(W, o.box or C, S, W.column({ width = W.length.Fill, children = o.rows }), o.box ~= nil)
    blocks[#blocks + 1] = o.over and o.over(box) or box
    if o.footer then
        blocks[#blocks + 1] = M.spacer(W, 8)
        blocks[#blocks + 1] = M.tray(W, C, S, o.footer, false, W.alignment.CENTER)
    end
    return W.container({
        padding = { top = 8, right = 8, bottom = 8, left = 8 },
        style = { background = { color = C.none } },
        child = W.container({
            width = W.length.Fixed(S.popover_width),
            padding = { top = 14, right = 14, bottom = 14, left = 14 },
            style = { background = { color = C.rail }, border = { color = C.edge, width = 1, radius = S.leaf } },
            child = W.column({ width = W.length.Fill, children = blocks }),
        }),
    })
end

return M
