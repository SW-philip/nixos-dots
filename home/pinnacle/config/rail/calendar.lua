-- The clock's popup: a month, and events kept in a plain text file, one a line:
-- "2026-12-31 18:30 Dinner", or without a time for an all-day one.
-- Linked calendars (scripts/calendar-links.py) show beside them, read-only.
-- rail/popover.lua places it and passes on clicks and keys.
local ui_kit = require("ui")
local M = {}

local GLYPH = "󰃭"
local SHOWN, ROW = 5, 30 -- a longer day scrolls

M.path = (os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") or "") .. "/.local/share") .. "/horizn/calendar.txt"
M.linked = (os.getenv("XDG_CACHE_HOME") or (os.getenv("HOME") or "") .. "/.cache") .. "/horizn/calendar.tsv"

-- Noon, so adding days never trips over a clock change.
local function stamp(y, m, d) return os.time({ year = y, month = m, day = d, hour = 12 }) end
local function iso(t) return os.date("%Y-%m-%d", t) end
local function split(day)
    local y, m, d = day:match("^(%d+)-(%d+)-(%d+)$")
    return tonumber(y), tonumber(m), tonumber(d)
end

function M.shift(day, n)
    local y, m, d = split(day)
    return iso(stamp(y, m, d + n))
end

-- The same day n months on, or that month's last.
function M.shift_month(day, n)
    local y, m, d = split(day)
    local last = os.date("*t", stamp(y, m + n + 1, 0)).day
    return iso(stamp(y, m + n, math.min(d, last)))
end

-- Always six weeks from a Sunday, so the card keeps its height from month to month.
function M.grid(day)
    local y, m = split(day)
    local first = os.date("*t", stamp(y, m, 1)).wday
    local out = {}
    for i = 1, 42 do
        local t = os.date("*t", stamp(y, m, i - first + 1))
        out[i] = { day = string.format("%04d-%02d-%02d", t.year, t.month, t.day), num = t.day, inside = t.month == m }
    end
    return out
end

-- "18:30 dinner", "6:30pm dinner", "6 pm dinner" → "18:30", "dinner"; anything
-- else is all day. "6 eggs" is six eggs.
function M.parse(typed)
    local s = typed:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    local h, min, rest = s:match("^(%d%d?):(%d%d)%f[^%d](.*)$")
    if not h then
        h, rest = s:match("^(%d%d?)(%s?[AaPp][Mm]%f[%W].*)$")
        min = "00"
    end
    if h then
        h = tonumber(h)
        local half, after = rest:match("^%s?([AaPp])[Mm]%f[%W](.*)$")
        local good = tonumber(min) < 60 and h < 24
        if half then
            good = good and h >= 1 and h <= 12
            h, rest = h % 12 + (half:lower() == "p" and 12 or 0), after
        end
        local title = rest:gsub("^%s+", "")
        if good and title ~= "" then return string.format("%02d:%s", h, min), title end
    end
    return nil, s
end

-- The file's lines, in order. One that isn't an event stays as it was typed.
function M.read(path)
    local f, err, code = io.open(path or M.path)
    if not f then
        if code == 2 then return {} end -- no file yet
        return nil, err
    end
    local lines = {}
    for line in f:lines() do lines[#lines + 1] = line end
    f:close()
    return lines
end

-- Day → its events { time?, title, line? | from? }, all-day ones first. `linked` is
-- calendar.tsv's lines: day, time, calendar, title. An event in two calendars (one
-- being moved to the other) shows once, as your own if it is.
-- Also returns the calendars that have stopped updating, as sentences.
function M.events(lines, linked)
    local days, stale, seen = {}, {}, {}
    local function key(day, time, title) return day .. "\t" .. (time or "") .. "\t" .. title:lower() end
    for _, line in ipairs(lines or {}) do
        local day, rest = line:match("^(%d%d%d%d%-%d%d%-%d%d)%s+(.-)%s*$")
        if day and rest ~= "" then
            local time, title = rest:match("^(%d%d:%d%d)%s+(.+)$")
            days[day] = days[day] or {}
            table.insert(days[day], { time = time, title = title or rest, line = line })
            seen[key(day, time, title or rest)] = true
        end
    end
    for _, line in ipairs(linked or {}) do
        local day, time, from, title = line:match("^(%d%d%d%d%-%d%d%-%d%d)\t([%d:]*)\t([^\t]*)\t(.+)$")
        if day then
            time = time ~= "" and time or nil
            if not seen[key(day, time, title)] then
                seen[key(day, time, title)] = true
                days[day] = days[day] or {}
                table.insert(days[day], { time = time, title = title, from = from })
            end
        else
            local name, why = line:match("^!\t([^\t]*)\t(.+)$")
            if name then stale[#stale + 1] = name .. " isn't updating: " .. why end
        end
    end
    for _, list in pairs(days) do
        table.sort(list, function(a, b)
            if a.time ~= b.time then return (a.time or "") < (b.time or "") end
            return a.title < b.title
        end)
    end
    return days, stale
end

-- Whole file to a neighbour, then renamed over, so a crash can't leave half of it.
local function write(path, lines)
    local f, err = io.open(path .. ".tmp", "w")
    if not f then
        os.execute("mkdir -p '" .. path:match("^(.*)/"):gsub("'", "'\\''") .. "'")
        f, err = io.open(path .. ".tmp", "w")
        if not f then return nil, err end
    end
    local ok, werr = f:write(#lines > 0 and table.concat(lines, "\n") .. "\n" or "")
    local closed, cerr = f:close()
    if not (ok and closed) then return nil, werr or cerr end
    return os.rename(path .. ".tmp", path)
end

-- Both read the file again first: it may have been edited since the popup opened.
function M.add(day, typed, path)
    path = path or M.path
    local time, title = M.parse(typed)
    if not title then return true end
    local lines, err = M.read(path)
    if not lines then return nil, err end
    lines[#lines + 1] = day .. " " .. (time and time .. " " or "") .. title
    return write(path, lines)
end

function M.remove(line, path)
    path = path or M.path
    local lines, err = M.read(path)
    if not lines then return nil, err end
    for i, l in ipairs(lines) do
        if l == line then
            table.remove(lines, i)
            return write(path, lines)
        end
    end
    return true
end

function M.open()
    local ui = { day = iso(os.time()), text = "" }
    M.reload(ui)
    return ui
end

function M.reload(ui)
    local lines, err = M.read()
    if lines then ui.events, ui.stale = M.events(lines, M.read(M.linked)) else ui.failed = "Couldn't read the calendar: " .. tostring(err) end
end

local function saved(ui, ok, err)
    if not ok then ui.failed = "Couldn't save: " .. tostring(err); return false end
    ui.failed = nil
    M.reload(ui)
    return true
end

local function submit(ui)
    if saved(ui, M.add(ui.day, ui.text)) then ui.text = "" end
end

-- A click's message. Every message but a second × press disarms the delete.
function M.press(ui, msg)
    local armed = ui.armed
    ui.armed = nil
    if msg.day then ui.day = msg.day
    elseif msg.month then ui.day = M.shift_month(ui.day, msg.month)
    elseif msg.today then ui.day = iso(os.time())
    elseif msg.add then submit(ui)
    elseif msg.drop then
        if armed == msg.drop then saved(ui, M.remove(msg.drop)) else ui.armed = msg.drop end
    end
end

local STEP = { [0xff51] = -1, [0xff53] = 1, [0xff52] = -7, [0xff54] = 7 } -- arrows
local PAGE = { [0xff55] = -1, [0xff56] = 1 }
local ESCAPE, RETURN, KP_ENTER, BACKSPACE, HOME = 0xff1b, 0xff0d, 0xff8d, 0xff08, 0xff50

-- Keysym → the character it types, or nil.
local function typed(key)
    if key >= 0x20 and key < 0x7f or key >= 0xa0 and key <= 0xff then return utf8.char(key) end
    if key >= 0x01000100 and key <= 0x0110ffff then return utf8.char(key - 0x01000000) end
    if key >= 0xffb0 and key <= 0xffb9 then return string.char(key - 0xffb0 + 0x30) end -- keypad
end

-- A key press; "close" when the popup should go, false when nothing changed.
function M.key(ui, key)
    local char = typed(key)
    if key == ESCAPE then
        if ui.text == "" and not ui.armed then return "close" end
        ui.text, ui.armed = "", nil
    elseif key == RETURN or key == KP_ENTER then submit(ui)
    elseif key == BACKSPACE then
        local cut = utf8.offset(ui.text, -1)
        if cut then ui.text = ui.text:sub(1, cut - 1) end
    elseif STEP[key] then ui.day, ui.armed = M.shift(ui.day, STEP[key]), nil
    elseif PAGE[key] then ui.day, ui.armed = M.shift_month(ui.day, PAGE[key]), nil
    elseif key == HOME then ui.day, ui.armed = iso(os.time()), nil
    elseif char and not (char == " " and ui.text == "") then ui.text = ui.text .. char
    else return false end
    return true
end

function M.time_label(time, h24)
    if h24 then return time end
    local h, m = time:match("^(%d+):(%d+)$")
    h = tonumber(h)
    return string.format("%d:%s %s", (h - 1) % 12 + 1, m, h < 12 and "AM" or "PM")
end

local function cell(W, C, S, d, state)
    local bg = state.picked and C.accent or C.none
    local fg = state.picked and C.on_accent or state.today and C.accent or d.inside and C.text or C.dim
    local border = { color = state.today and C.accent or C.none, width = state.today and 1 or 0, radius = S.button }
    local function style(b) return { background = { color = b }, text_color = fg, border = border } end
    local weight = (state.picked or state.today) and W.font.weight.SEMIBOLD or W.font.weight.NORMAL
    return W.button({
        width = W.length.Fill,
        height = W.length.Fixed(ROW),
        padding = { top = 2, right = 0, bottom = 0, left = 0 },
        on_press = { cal = { day = d.day } },
        style = { active = style(bg), hovered = style(state.picked and bg or C.hover),
            pressed = style(state.picked and bg or C.hover) },
        child = W.column({ width = W.length.Fill, children = {
            ui_kit.text(W, tostring(d.num), fg, 13, ui_kit.SANS, weight, W.length.Fixed(18)),
            ui_kit.text(W, state.busy and "•" or "", state.picked and C.on_accent or C.live, 10, ui_kit.MONO,
                W.font.weight.NORMAL, W.length.Fixed(8)),
        } }),
    })
end

local function event_row(W, C, S, ui, e, h24)
    local kids = {}
    if e.time then
        kids[1] = ui_kit.run(W, M.time_label(e.time, h24), C.accent, 12, W.font.weight.SEMIBOLD)
    end
    kids[#kids + 1] = W.text({ text = e.title, width = W.length.Fill, halign = W.alignment.START,
        style = { color = C.text, pixels = 13, font = { family = W.font.family.Name(ui_kit.SANS) } } })
    if e.line then
        local armed = ui.armed == e.line
        kids[#kids + 1] = ui_kit.chip(W, C, S, armed and "Delete?" or "×", { cal = { drop = e.line } },
            armed and "warn" or nil)
    else
        kids[#kids + 1] = ui_kit.run(W, e.from, C.dim, 11, W.font.weight.NORMAL)
    end
    return W.row({ width = W.length.Fill, spacing = 8, item_alignment = W.alignment.CENTER, children = kids })
end

-- today: the date now; h24: the clock's own setting.
function M.view(W, C, S, ui, today, h24)
    local fill = W.length.Fill
    local events = ui.events or {}
    local y, m, d = split(ui.day)
    local picked = stamp(y, m, d)

    local rows, week = {}, {}
    for i, name in ipairs({ "Su", "Mo", "Tu", "We", "Th", "Fr", "Sa" }) do
        week[i] = ui_kit.text(W, name, C.dim, 11, ui_kit.SANS, W.font.weight.NORMAL)
    end
    rows[1] = W.row({ width = fill, spacing = 2, children = week })
    rows[2] = ui_kit.spacer(W, 4)
    for i, g in ipairs(M.grid(ui.day)) do
        if i % 7 == 1 then
            week = {}
            rows[#rows + 1] = W.row({ width = fill, spacing = 2, children = week })
        end
        week[#week + 1] = cell(W, C, S, g, { picked = g.day == ui.day, today = g.day == today,
            busy = events[g.day] ~= nil })
    end

    rows[#rows + 1] = ui_kit.heading(W, C, os.date("%A %d %B", picked):gsub(" 0", " "), { top = 10, bottom = 8 })
    local list = {}
    for i, e in ipairs(events[ui.day] or {}) do list[i] = event_row(W, C, S, ui, e, h24) end
    if #list == 0 then
        list[1] = ui_kit.run(W, "Nothing planned", C.dim, 13, W.font.weight.NORMAL)
    end
    local column = W.column({ width = fill, spacing = 6, children = list,
        padding = { top = 0, right = #list > SHOWN and 8 or 0, bottom = 0, left = 0 } })
    if #list > SHOWN then
        column = W.scrollable({ width = fill, height = W.length.Fixed(SHOWN * ROW),
            direction = { vertical = { width_pixels = 2, scroller_width_pixels = 2 } }, child = column })
    end
    rows[#rows + 1] = column
    local notes = { ui.failed }
    for _, s in ipairs(ui.stale or {}) do notes[#notes + 1] = s end
    for _, s in ipairs(notes) do
        rows[#rows + 1] = ui_kit.spacer(W, 8)
        rows[#rows + 1] = W.text({ text = s, width = fill,
            style = { color = C.alert, pixels = 12, font = { family = W.font.family.Name(ui_kit.SANS) } } })
    end

    local writing = ui.text ~= ""
    local entry = W.row({ width = fill, spacing = 8, item_alignment = W.alignment.CENTER, children = {
        W.text({ text = writing and ui.text .. "▏" or "Type to add: 6:30pm dinner", width = fill,
            halign = W.alignment.START, style = { color = writing and C.light or C.dim, pixels = 13,
                font = { family = W.font.family.Name(ui_kit.SANS) } } }),
        ui_kit.chip(W, C, S, "Add", writing and { cal = { add = true } } or nil),
    } })

    return ui_kit.card(W, C, S, {
        glyph = GLYPH, title = os.date("%B %Y", picked), rows = rows, footer = entry,
        tabs = W.row({ width = fill, spacing = 6, children = {
            ui_kit.chip(W, C, S, "‹", { cal = { month = -1 } }),
            ui_kit.chip(W, C, S, "Today", { cal = { today = true } }),
            ui_kit.chip(W, C, S, "›", { cal = { month = 1 } }),
        } }),
    })
end

return M
