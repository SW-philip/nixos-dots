-- Rows and clicks for what the other settings window (pkgs/settings-window)
-- offers too: clock, idle times, quieted apps, default apps, storage, equalizer.
-- Pure; panel/init.lua does the reading.
local M = {}

local HOME = os.getenv("HOME") or ""
M.CLOCK = (os.getenv("XDG_CACHE_HOME") or HOME .. "/.cache") .. "/quantum_clock"
M.IDLE = { -- key, label, hint, minutes on offer (scripts/desktop-prefs.py)
    { "dim", "Dim the screen after", "A warning that it's about to lock", { 1, 2, 4, 8, 15 } },
    { "lock", "Lock after", "Asks for the password once nothing is touched", { 1, 2, 5, 8, 10, 15, 30 } },
    { "off", "Screen off after", "Any key or touch wakes it", { 5, 10, 15, 30, 60 } },
}
M.APP_KINDS = { { "web", "Web links" }, { "files", "Folders" }, { "video", "Videos" }, { "music", "Music" },
    { "photos", "Pictures" }, { "pdf", "PDF documents" }, { "text", "Text files" } }

local function q(v) return "'" .. tostring(v):gsub("'", [['\'']]) .. "'" end

local function heading(rows, text) rows[#rows + 1] = { kind = "heading", text = text } end

local function cycle(rows, label, hint, value, msg)
    local function m(dir)
        local out = { dir = dir }
        for k, v in pairs(msg) do out[k] = v end
        return out
    end
    rows[#rows + 1] = { kind = "cycle", label = label, hint = hint, value = value, prev = m(-1), next = m(1) }
end

-- The entry dir places from the one at `at`, wrapping.
local function step(list, at, dir) return list[(at - 1 + dir) % #list + 1] end

local function minutes(seconds)
    local n = seconds / 60
    if n ~= math.floor(n) then return seconds .. " seconds" end
    n = math.floor(n)
    return n .. (n == 1 and " minute" or " minutes")
end

-- st.clock: { face, h24 }
function M.clock_rows(rows, st)
    local c = st.clock or {}
    local faces = {}
    for i, f in ipairs(require("welcome.view").FACES) do
        local on = c.face == f[1]
        faces[i] = { label = f[2], on = on, msg = (not on) and { act = "face", value = f[1] } or nil }
    end
    rows[#rows + 1] = { kind = "choice", label = "Clock face", hint = "How the clock on the bar looks", options = faces }
    rows[#rows + 1] = { kind = "choice", label = "Time format", hint = "Bar, lock screen and notifications", options = {
        { label = "12-hour", on = not c.h24, msg = c.h24 and { act = "h24", on = false } or nil },
        { label = "24-hour", on = c.h24 == true, msg = (not c.h24) and { act = "h24", on = true } or nil },
    } }
end

-- st.times: key → seconds, only the listeners this account has
function M.idle_rows(rows, st)
    for _, t in ipairs(M.IDLE) do
        local now = (st.times or {})[t[1]]
        if now then cycle(rows, t[2], t[3], minutes(now), { act = "idle_time", key = t[1] }) end
    end
end

-- st.muted_apps: names; st.seen_apps: names with a notification listed now
function M.mute_rows(rows, st)
    heading(rows, "Quiet certain apps")
    local muted = {}
    for _, app in ipairs(st.muted_apps or {}) do
        muted[app] = true
        rows[#rows + 1] = { kind = "actions", label = app, hint = "Quieted",
            items = { { label = "Unmute", msg = { act = "unmute_app", app = app } } } }
    end
    local listed = 0
    for _, app in ipairs(st.seen_apps or {}) do
        if not muted[app] then
            listed = listed + 1
            rows[#rows + 1] = { kind = "actions", label = app, items = { { label = "Quiet", msg = { act = "mute_app", app = app } } } }
        end
    end
    if listed == 0 and not next(muted) then
        rows[#rows + 1] = { kind = "note", text = "Apps that have sent something recently show up here" }
    end
end

function M.mic_rows(rows, st)
    if not st.mic_volume then return end
    rows[#rows + 1] = { kind = "stepper", label = "Microphone level", hint = "5% a step",
        value = string.format("%d%%", math.floor(st.mic_volume * 100 + 0.5)),
        meter = st.mic_volume, meter_dim = st.mic_muted == true,
        dec = { act = "mic", by = -5 }, inc = { act = "mic", by = 5 } }
    rows[#rows + 1] = { kind = "choice", label = "Mute microphone", options = {
        { label = "Off", on = not st.mic_muted, msg = st.mic_muted and { act = "mic_mute", on = false } or nil },
        { label = "On", on = st.mic_muted == true, msg = (not st.mic_muted) and { act = "mic_mute", on = true } or nil },
    } }
end

-- st.eq: { { name, on } }, empty where EasyEffects isn't running
function M.eq_rows(rows, st)
    if not st.eq or #st.eq == 0 then return end
    heading(rows, "Equalizer")
    local now = "?"
    for _, p in ipairs(st.eq) do if p.on then now = p.name == "off" and "Off" or p.name end end
    cycle(rows, "Preset", "Changes the sound of everything", now, { act = "eq" })
    rows[#rows + 1] = { kind = "actions", label = "Equalizer window", hint = "Make and edit presets",
        items = { { label = "Open", msg = { act = "eq_window" } } } }
end

-- st.defaults: kind → { { id, name, on } }
function M.apps(st, ui)
    local rows = {}
    heading(rows, "Default apps")
    for _, k in ipairs(M.APP_KINDS) do
        local list = (st.defaults or {})[k[1]]
        if list then
            local now = "Not chosen"
            for _, a in ipairs(list) do if a.on then now = a.name end end
            cycle(rows, k[2], nil, now, { act = "default_app", kind = k[1] })
        end
    end
    if #rows == 1 then rows[#rows + 1] = { kind = "note", text = "Reading…" } end
    if require("account").can("clipboard") then
        heading(rows, "Privacy")
        local hot = ui.confirm == "forget_clip"
        rows[#rows + 1] = { kind = "actions", label = "Copied items", hint = "Empties the Mod + V list. Can't be undone.",
            items = { { label = hot and "Click again to forget" or "Forget", warn = hot or nil, msg = { act = "forget_clip" } } } }
    end
    return rows
end

-- st.health: { { label, value } }
function M.health(st)
    local rows = {}
    heading(rows, "This computer")
    for _, h in ipairs(st.health or {}) do rows[#rows + 1] = { kind = "keys", desc = h[1], chips = { h[2] } } end
    if #rows == 1 then rows[#rows + 1] = { kind = "note", text = "Reading…" } end
    return rows
end

-- What a click runs, as sections.press returns it, or nil.
function M.press(msg, st, ui)
    local a, dir = msg.act, math.tointeger(msg.dir)
    local turn = dir == 1 or dir == -1
    if a == "face" then
        for _, f in ipairs(require("welcome.view").FACES) do
            if f[1] == msg.value then
                return { sh = "mkdir -p " .. q(M.CLOCK) .. " && echo " .. f[1] .. " > " .. q(M.CLOCK .. "/face") }
            end
        end
    elseif a == "h24" and type(msg.on) == "boolean" then
        -- the unit only runs under niri
        return { sh = "mkdir -p " .. q(M.CLOCK) .. " && echo " .. (msg.on and 1 or 0) .. " > " .. q(M.CLOCK .. "/24h")
            .. " && { systemctl --user kill -s USR2 notif-history.service 2>/dev/null || true; }" }
    elseif a == "idle_time" and turn then
        for _, t in ipairs(M.IDLE) do
            local now = t[1] == msg.key and (st.times or {})[t[1]]
            if now then
                -- the next offered time past the current one, which may be none of them
                local list, to = t[4], nil
                for i = 1, #list do
                    local m = list[dir == 1 and i or #list + 1 - i] * 60
                    if (m - now) * dir > 0 then to = m; break end
                end
                to = to or list[dir == 1 and 1 or #list] * 60
                return { sh = "desktop-prefs set " .. t[1] .. " " .. to }
            end
        end
    elseif (a == "mute_app" or a == "unmute_app") and type(msg.app) == "string" and msg.app ~= "" then
        return { sh = "desktop-prefs " .. (a == "mute_app" and "mute " or "unmute ") .. q(msg.app) }
    elseif a == "mic" and math.tointeger(msg.by) then
        local by = math.tointeger(msg.by)
        return { sh = string.format("wpctl set-volume @DEFAULT_AUDIO_SOURCE@ %d%%%s -l 1.0", math.abs(by), by < 0 and "-" or "+") }
    elseif a == "mic_mute" and type(msg.on) == "boolean" then
        return { sh = "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ " .. (msg.on and "1" or "0") }
    elseif a == "eq" and turn and st.eq and #st.eq > 0 then
        local at = 1
        for i, p in ipairs(st.eq) do if p.on then at = i end end
        return { sh = "settings-data set-eq " .. q(step(st.eq, at, dir).name) }
    elseif a == "eq_window" then
        return { sh = "setsid -f easyeffects >/dev/null 2>&1", close = true }
    elseif a == "default_app" and turn then
        local list = (st.defaults or {})[msg.kind]
        if list and #list > 0 then
            local at = 0
            for i, app in ipairs(list) do if app.on then at = i end end
            local app = at == 0 and list[1] or step(list, at, dir)
            return { sh = "settings-data set-app " .. q(msg.kind) .. " " .. q(app.id) }
        end
    elseif a == "forget_clip" then
        if ui.confirm ~= a then ui.confirm = a; return { redraw = true } end
        ui.confirm = nil
        return { sh = "cliphist wipe && wl-copy --clear" }
    elseif a == "welcome" then
        return { sh = "setsid -f horizn-welcome >/dev/null 2>&1", close = true }
    end
    return nil
end

return M
