-- The welcome card's words, lessons and widgets. Pure: the widget module (W),
-- colours (C), sizes (S) and the card's state come in as arguments.
local ui = require("ui")

local M = {}

-- on: the event that shows the lesson was done. Without one Pinnacle sends no
-- signal (its panels are drawn inside the compositor), so the card waits for Next.
M.LESSONS = {
    { title = "Open an app", keys = "Mod + Space", on = "opened",
        help = "Press the keys, type part of an app's name, and press Enter. Any app will do." },
    { title = "Open Files directly", keys = "Mod + E", on = "opened",
        help = "Some apps have their own shortcut. This one opens the file browser." },
    { title = "Move between windows", keys = "Mod + ← →", on = "focused",
        help = "Windows share the screen. Step to the one beside it." },
    { title = "Float a window", keys = "Mod + Shift + F", on = "floated",
        help = "Lifts the window out of the row. Drag it with Mod held and the mouse." },
    { title = "Change tag", keys = "Mod + 2", on = "tag",
        help = "Tags are separate screens of windows, numbered 1 to 5 on the bar. "
            .. "Some apps open on their own tag and take you there." },
    { title = "Open the control panel", keys = "Mod + S",
        help = "Wi-Fi, sound, displays and the look, in one place. Press the keys again to close it." },
    { title = "Close a window", keys = "Mod + Q", on = "closed",
        help = "Closes the window you're in. Most windows have no close button." },
    { title = "Show every shortcut", keys = "Mod + /",
        help = "Opens the control panel on its list of keys. Press Mod + S to close it." },
}

M.FACES = { { "glance", "Digits" }, { "hands", "Hands" }, { "rings", "Rings" }, { "binary", "Binary" } }

function M.greeting(gecos)
    local first = (gecos or ""):match("^[^%s,]+")
    return first and ("Welcome, " .. first) or "Welcome to horizn"
end

function M.title(slug)
    return (slug:gsub("-", " "):gsub("%f[%a]%a", string.upper))
end

-- The entry `by` places from current, wrapping.
function M.step(list, current, by)
    if #list == 0 then return nil end
    for i, v in ipairs(list) do
        if v == current then return list[(i - 1 + by) % #list + 1] end
    end
    return by > 0 and list[1] or list[#list]
end

-- A newly opened window takes focus, so "focused" has to land somewhere else.
function M.done(lesson, event, id, focused_before)
    return lesson.on == event and (event ~= "focused" or id ~= focused_before)
end

-- The card's place, kept in a file while it's open so the one started after a
-- config reload carries on from there.
function M.save(pid, page, index) return pid .. " " .. page .. " " .. index end

function M.resume(s)
    local pid, page, index = (s or ""):match("^(%d+) (%a+) (%d+)")
    index = tonumber(index)
    if page ~= "welcome" and page ~= "lesson" and page ~= "setup" then return nil end
    if page == "lesson" and not M.LESSONS[index] then return nil end
    return tonumber(pid), page, index
end

local function text(W, s, color, pixels, weight)
    return W.text({ text = s, width = W.length.Fill,
        style = { color = color, pixels = pixels,
            font = { family = W.font.family.Name(ui.SANS), weight = weight or W.font.weight.NORMAL } } })
end

local function button(W, C, S, label, msg, primary)
    local fg = primary and C.on_accent or C.text
    return W.button({
        padding = { top = 7, right = 14, bottom = 7, left = 14 },
        on_press = msg,
        style = ui.button_styles(C, S, fg, primary and C.accent or nil),
        child = ui.run(W, label, fg, 13, primary and W.font.weight.SEMIBOLD or W.font.weight.NORMAL),
    })
end

local function buttons(W, list)
    local kids = { W.column({ width = W.length.Fill, children = {} }) }
    for _, b in ipairs(list) do kids[#kids + 1] = b end
    return W.row({ width = W.length.Fill, spacing = 8, children = kids })
end

local function column(W, spacing, kids)
    return W.column({ width = W.length.Fill, spacing = spacing, children = kids })
end

-- A setting's name and what it does, over its control.
local function setting(W, C, name, help, control)
    return column(W, 6, { text(W, name, C.light, 13, W.font.weight.SEMIBOLD), text(W, help, C.dim, 12), control })
end

local pages = {}

function pages.welcome(W, C, S, st)
    local rows = {}
    if st.logo then
        rows[#rows + 1] = W.container({ width = W.length.Fill, halign = W.alignment.CENTER,
            child = W.Image({ handle = { path = st.logo }, width = W.length.Fixed(96), height = W.length.Fixed(96) }) })
    end
    rows[#rows + 1] = text(W, M.greeting(st.name), C.light, 15, W.font.weight.SEMIBOLD)
    rows[#rows + 1] = text(W, "This is horizn. It's ready to use, so there's nothing you have to do first. "
        .. "Choose how it looks, or have a look around.", C.text, 13)
    return "Welcome", rows, buttons(W, {
        button(W, C, S, "Not now", { act = "close" }),
        button(W, C, S, "Show me around", { act = "lessons" }),
        button(W, C, S, "Continue", { act = "setup" }, true),
    })
end

function pages.lesson(W, C, S, st)
    local lesson = M.LESSONS[st.index]
    local rows = {
        text(W, st.index .. " of " .. #M.LESSONS .. (st.ticked and "  ✓" or ""), C.dim, 12),
        text(W, lesson.title, C.light, 15, W.font.weight.SEMIBOLD),
        text(W, lesson.help, C.text, 13),
        ui.chip(W, C, S, lesson.keys),
    }
    return "Look around", rows, buttons(W, {
        button(W, C, S, lesson.on and "Skip" or "Next", { act = "next" }, not lesson.on),
    })
end

function pages.setup(W, C, S, st)
    local faces, clock = {}, {}
    for i, f in ipairs(M.FACES) do
        faces[i] = { label = f[2], on = st.face == f[1], msg = { act = "face", value = f[1] } }
    end
    for i, o in ipairs({ { "12-hour", false }, { "24-hour", true } }) do
        clock[i] = { label = o[1], on = st.h24 == o[2], msg = { act = "h24", value = o[2] } }
    end
    local theme = W.row({ width = W.length.Fill, spacing = 8, item_alignment = W.alignment.CENTER, children = {
        button(W, C, S, "‹", { act = "theme", by = -1 }),
        ui.text(W, M.title(st.theme or ""), C.light, 13, ui.SANS, W.font.weight.NORMAL, W.length.Shrink),
        button(W, C, S, "›", { act = "theme", by = 1 }),
    } })
    return "A few choices", {
        setting(W, C, "Theme", "Changing it takes a few seconds and the bars blink while they reload.", theme),
        setting(W, C, "Clock face", "How the clock on the bar looks.",
            ui.segmented(W, C, S, faces, true)),
        setting(W, C, "Clock", "On the bar, lock and sign-in screens, side panel and notifications.",
            ui.segmented(W, C, S, clock, true)),
        setting(W, C, "Network", st.network or "Checking…", button(W, C, S, "Choose a network…", { act = "wifi" })),
        text(W, "To see this again, open the launcher and type Welcome.", C.dim, 12),
    }, buttons(W, { button(W, C, S, "Finish", { act = "close" }, true) })
end

function M.card(W, C, S, st)
    local title, rows, footer = pages[st.page](W, C, S, st)
    return ui.card(W, C, S, { glyph = "󰖨", title = title, close = { act = "close" }, footer = footer,
        rows = { column(W, st.page == "setup" and 18 or 10, rows) } })
end

return M
