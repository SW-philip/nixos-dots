-- Per-module rules: waybar frame → rail icon { glyph, value?, role, value_role? },
-- and popover buttons. Roles are theme.colors keys (spec, "Colour means one thing").
-- A def's panel opens that control-panel section on click instead of a popover;
-- a button's panel does the same from inside a popover.
local markup = require("rail.markup")
local M = {}

M.order = {
    left = { "fleet", "sqlch", "music", "network", "bluetooth", "volume" },
    -- power: the panel's Power section; on a laptop the battery icon is the
    -- power button instead (M.wanted)
    right = { "eggclock", "weather", "notification", "mug", "battery", "power" },
}

-- Icons that fold away behind one button; clicking it opens them above it.
M.folders = {
    { id = "media", members = { "sqlch", "music" } },
    { id = "connect", members = { "network", "bluetooth", "volume" } },
}

local BELL, BELL_OFF = "󰂚", "󰂛"
local POWER = "󰐥"
local SQUIRREL = utf8.char(0xF483) -- nf-oct-squirrel
local NOTE = utf8.char(0xF075A) -- nf-md-music
local VOL = "wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ "

local function cls(f)
    local c = f.class
    if type(c) == "table" then c = table.concat(c, " ") end
    return " " .. tostring(c or "") .. " "
end
local function has(f, word) return cls(f):find(" " .. word .. " ", 1, true) ~= nil end
local function words(f)
    local t = {}
    for w in markup.strip(f.text):gmatch("%S+") do t[#t + 1] = w end
    return t
end

local defs = {
    volume = {
        title = "Volume",
        icon = function(f)
            local t = words(f)
            local role = has(f, "muted") and "dim" or has(f, "full") and "alert" or "text"
            return { glyph = t[1], value = t[2] and (t[2]:gsub("%%", "")), role = role }
        end,
        buttons = {
            { label = "−5", cmd = VOL .. "5%-" }, { label = "+5", cmd = VOL .. "5%+" },
            { label = "Test", cmd = "sfx volume" },
            { label = "Mute", key = "click" }, { label = "Mixer", key = "middle" },
        },
    },
    network = {
        title = "Network",
        icon = function(f)
            local role = has(f, "offline") and "alert" or has(f, "airplane") and "dim" or "text"
            return { glyph = words(f)[1], role = role }
        end,
        buttons = { { label = "Settings", panel = "network" } }, -- drawn by rail/picker.lua
    },
    bluetooth = {
        title = "Bluetooth",
        icon = function(f)
            local role = has(f, "on") and "live" or has(f, "off") and "dim" or "text"
            return { glyph = words(f)[1], role = role }
        end,
        buttons = { { label = "Settings", panel = "bluetooth" } }, -- drawn by rail/picker.lua
    },
    sqlch = {
        title = "sqlch",
        direct = "click", -- opens or closes the GUI, which has these controls itself
        -- one squirrel whatever the state; colour carries playing / paused / stopped
        icon = function(f)
            local role = has(f, "playing") and "live" or has(f, "paused") and "text" or "dim"
            return { glyph = SQUIRREL, role = role }
        end,
        buttons = {
            { label = "Prev", key = "scroll_down" }, { label = "Next", key = "scroll_up" },
            { label = "GUI", key = "click" }, { label = "Art", key = "art" }, { label = "Stop", key = "stop" },
        },
    },
    weather = {
        title = "Weather",
        icon = function(f)
            local t = words(f)
            return { glyph = t[1], value = t[2] and (t[2]:gsub("[CF]$", "")), role = "text", value_role = "light",
                mark = has(f, "warning") }
        end,
        -- no Forecast or Radar button: the feed runs --rail, whose popover has both as tabs
        buttons = { { label = "Location", key = "middle" } },
    },
    battery = {
        title = "Battery",
        -- waybar's battery.sh: "↓ 47% 󰁹" / "47% 󰂄"; glyph is the last word, the % word the value
        icon = function(f)
            local t = words(f)
            local pct
            for _, w in ipairs(t) do pct = pct or w:match("^(%d+)%%$") end
            local role = (has(f, "critical") or has(f, "low")) and "alert"
                or t[1] == "↑" and "live" or "text"
            return { glyph = t[#t], value = pct, role = role }
        end,
        panel = "power",
    },
    music = {
        title = "Music",
        -- home/kid/kid-music.py: class playing | paused | stopped | pair | down
        icon = function(f)
            local role = has(f, "playing") and "live" or has(f, "pair") and "alert"
                or has(f, "down") and "dim" or "text"
            return { glyph = NOTE, role = role }
        end,
        buttons = { { label = "Play / Pause", key = "toggle" }, { label = "Next", key = "next" },
            { label = "🎧 Headphones", key = "headphones" } },
        playlists = true, -- the feed's playlists = { { label, cmd } } follow as buttons; a frame's { label, uri } win
    },
    eggclock = {
        title = "Egg clock",
        -- eggclock.py (home/waybar/scripts): "🥚 47 min to hatch", or on the hour what
        -- hatched; the tooltip is the countdown line and last hatch, or the animal's name and lore
        icon = function(f)
            local t = words(f)
            if t[1] == "🥚" and tonumber(t[2]) then return { glyph = t[1], value = t[2], role = "text" } end
            return { glyph = t[1] or "🥚", role = "live" }
        end,
        buttons = { { label = "Replay", cmd = "eggclock-replay" } },
    },
    mug = {
        title = "Mug",
        -- mug.sh --rail: class away, or any of low, empty, perfect
        present = function(f) return type(f) == "table" and not has(f, "away") end,
        icon = function(f)
            local t = words(f)
            local role = has(f, "low") and "alert" or has(f, "empty") and "dim"
                or has(f, "perfect") and "live" or "text"
            return { glyph = t[1], value = t[2], role = role }
        end,
        buttons = {},
    },
    power = {
        -- no feed: always the same glyph
        static = { glyph = POWER, role = "text" },
        session = true, -- the power screen (session.lua)
    },
    fleet = {
        title = "Fleet",
        -- fleet.sh --rail: class ok | warn | bad | stale | nosnap; the text's
        -- number is the hosts out of step (an invisible 0 when there are none)
        icon = function(f)
            local t = words(f)
            local n = tonumber(t[2] or "")
            if has(f, "stale") or has(f, "nosnap") then return { glyph = t[1], role = "dim" } end
            if has(f, "bad") then return { glyph = t[1], value = n and tostring(n), role = "alert" } end
            if has(f, "warn") then return { glyph = t[1], value = n and tostring(n), role = "text", value_role = "alert" } end
            return { glyph = t[1], role = "text" }
        end,
        buttons = { { label = "Quivr", key = "click" }, { label = "Refresh", key = "right" } },
    },
    notification = {
        title = "Notifications",
        -- a cairn frame (cairn watch); spec 2026-12-01-cairn-design.md, "Rail wiring"
        icon = function(f)
            if f.down then return { glyph = BELL, value = "!", role = "dim" } end
            if f.dnd then return { glyph = BELL_OFF, role = "dim" } end
            local unread, critical = tonumber(f.unread) or 0, false
            for _, it in ipairs(type(f.items) == "table" and f.items or {}) do
                if it.read == false and it.urgency == 2 then critical = true end
            end
            return {
                glyph = BELL,
                value = unread > 0 and tostring(unread) or nil,
                role = critical and "alert" or unread > 0 and "text" or "dim",
            }
        end,
        buttons = {}, -- the center draws its own (rail/cairn.lua)
    },
}

-- entries ({name, icon, open}, top to bottom) with each folder's members gathered
-- behind a folder entry where the first of them stood. While unfolded[id] they
-- come before it: the rail grows from the bottom, so the button stays put.
-- A folder of one isn't worth a second click.
function M.fold(entries, unfolded)
    local of, members = {}, {}
    for _, f in ipairs(M.folders) do
        for _, n in ipairs(f.members) do of[n] = f end
    end
    for _, e in ipairs(entries) do
        local f = of[e.name]
        if f then
            members[f] = members[f] or {}
            table.insert(members[f], e)
        end
    end
    local out, done = {}, {}
    for _, e in ipairs(entries) do
        local f = of[e.name]
        if not f or #members[f] < 2 then
            out[#out + 1] = e
        elseif not done[f] then
            done[f] = true
            local open = unfolded[f.id] == true
            local minis = {}
            for i, m in ipairs(members[f]) do
                minis[i] = m.icon
                if open then
                    m.tray = f.id
                    out[#out + 1] = m
                end
            end
            out[#out + 1] = { name = "folder:" .. f.id, folder = f.id, tray = f.id, minis = minis, open = open }
        end
    end
    return out
end

function M.icon(name, frame)
    local def = defs[name]
    if def and def.static then return def.static end
    if not def or type(frame) ~= "table" then return { glyph = "·", role = "dim" } end
    local ok, icon = pcall(def.icon, frame)
    if not ok or not icon.glyph then return { glyph = "!", role = "dim" } end
    return icon
end

-- A popout's header: the module's rail icon and its name.
function M.head(name, frame)
    return { glyph = M.icon(name, frame).glyph, title = (defs[name] or {}).title or name }
end

-- False while a module has nothing to show (a def with no present never hides).
function M.present(name, frame)
    local f = (defs[name] or {}).present
    return not f or f(frame)
end

-- A frame's playlists as { label, cmd }. The uri comes from Spotify and ends up
-- in a shell command, so only a plain playlist uri gets through.
local function live_playlists(feed, frame)
    local out = {}
    local list = type(frame) == "table" and frame.playlists
    if type(list) ~= "table" or not (feed and feed.play) then return out end
    for _, p in ipairs(list) do
        if type(p) == "table" and type(p.label) == "string" and type(p.uri) == "string"
            and p.uri:match("^spotify:playlist:%w+$") then
            local label = p.label
            if (utf8.len(label) or 0) > 24 then label = label:sub(1, utf8.offset(label, 24) - 1) .. "…" end
            out[#out + 1] = { label = label, cmd = feed.play .. " " .. p.uri }
        end
    end
    return out
end

-- feed: that module's feeds.lua entry; frame: its latest reading. Buttons whose
-- command is missing are dropped. list = true marks a playlist (view.card wraps them).
function M.buttons(name, feed, frame)
    local out = {}
    for _, b in ipairs((defs[name] or {}).buttons or {}) do
        local cmd = b.cmd or (feed or {})[b.key]
        if b.panel then out[#out + 1] = { label = b.label, panel = b.panel }
        elseif cmd then out[#out + 1] = { label = b.label, cmd = cmd } end
    end
    if (defs[name] or {}).playlists then
        local list = live_playlists(feed, frame)
        if #list == 0 then list = (feed or {}).playlists or {} end
        for _, p in ipairs(list) do
            if type(p) == "table" and p.label and p.cmd then
                out[#out + 1] = { label = p.label, cmd = p.cmd, list = true }
            end
        end
    end
    return out
end

-- A feed key to run on click instead of opening a popover, or nil.
function M.direct(name) return (defs[name] or {}).direct end

-- Whether a click opens the power screen.
function M.session(name) return (defs[name] or {}).session end

-- The control-panel section a click opens instead of a popover, or nil.
function M.panel(name) return (defs[name] or {}).panel end

-- Whether the rail shows this module. feeds: feeds.lua's table. A feed module
-- needs an exec; power needs no feed, and stands down where a battery feed runs.
function M.wanted(name, feeds)
    local def = defs[name]
    if def and def.static then
        local bat = feeds.battery
        return not (type(bat) == "table" and bat.exec)
    end
    local f = feeds[name]
    return type(f) == "table" and f.exec ~= nil
end

return M
