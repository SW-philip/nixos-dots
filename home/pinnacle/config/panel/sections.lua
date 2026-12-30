-- What each section shows (rows) and what each click runs (press). Pure.
local read = require("panel.read")
local more = require("panel.more")
local M = {}

-- in sidebar order; a group's heading is drawn above its first section
M.LIST = {
    { id = "network", name = "Network", glyph = "󰖩", group = "Connect" },
    { id = "bluetooth", name = "Bluetooth", glyph = "󰂯", group = "Connect" },
    { id = "tunnels", name = "Tunnels", glyph = "󰛳", group = "Connect", needs = "tunnels" },
    { id = "theme", name = "Theme", glyph = "󰏘", group = "Appearance" },
    { id = "windows", name = "Windows", glyph = "󰖲", group = "Appearance" },
    { id = "bar", name = "Bar & clock", glyph = "󰥔", group = "Appearance" },
    { id = "sound", name = "Sound", glyph = "󰕾", group = "System" },
    { id = "display", name = "Display", glyph = "󰍹", group = "System" },
    { id = "input", name = "Input", glyph = "󰍽", group = "System" },
    { id = "notify", name = "Notifications", glyph = "󰂚", group = "System" },
    { id = "power", name = "Power", glyph = "󰐥", group = "System" },
    { id = "apps", name = "Apps & privacy", glyph = "󰀻", group = "System" },
    { id = "health", name = "Health", glyph = "󰋊", group = "System" },
    { id = "keys", name = "Keys", glyph = "󰌌", group = "System" },
    { id = "swipes", name = "Swipes", glyph = "󰟸", group = "System" },
}
M.SCALE = { min = 0.5, max = 3, step = 0.25 }
M.SCAN_SECONDS = 20

-- Sections whose needs (a caps key) this host or account has.
function M.list(caps)
    local out = {}
    for _, s in ipairs(M.LIST) do
        if not s.needs or (caps or {})[s.needs] then out[#out + 1] = s end
    end
    return out
end

-- one shell word
-- M.CENTRE less what this account turned off (look.lua).
function M.allowed_centres()
    local ok, look = pcall(require, "look")
    local keep = {}
    for _, v in ipairs(ok and look.CHOICES.centre or {}) do keep[v] = true end
    local out = {}
    for _, c in ipairs(M.CENTRE) do if not ok or keep[c[1]] then out[#out + 1] = c end end
    return out
end

function M.q(v) return "'" .. tostring(v):gsub("'", [['\'']]) .. "'" end
local q = M.q
M.MONITOR = { left = "Left monitor", right = "Right monitor" } -- by output.side
M.PROFILES = { { "performance", "Performance" }, { "balanced", "Balanced" }, { "power-saver", "Saver" } }
-- as lix-logout (pkgs/lix-logout/lix_logout/commands.py)
M.SESSION = {
    lock = "lock-screen",
    logout = "systemctl --user stop graphical-session.target",
    reboot = "systemctl reboot",
    shutdown = "systemctl poweroff",
}

local function onoff(label, on, msg, hint)
    return { kind = "choice", label = label, hint = hint, options = {
        { label = "Off", on = not on, msg = on and msg or nil },
        { label = "On", on = on, msg = (not on) and msg or nil },
    } }
end

local build = {}

function build.sound(st)
    local opts = {}
    for i, s in ipairs(st.sinks or {}) do
        opts[i] = { label = s.name, on = s.default, msg = (not s.default) and { act = "sink", id = s.id } or nil }
    end
    local rows = {
        { kind = "heading", text = "Output device" },
        { kind = "choice", label = "Output", options = opts, stack = true },
        { kind = "heading", text = "Playback" },
    }
    if st.volume then
        rows[#rows + 1] = { kind = "stepper", label = "Volume", hint = "5% a step",
            value = string.format("%d%%", math.floor(st.volume * 100 + 0.5)),
            meter = st.volume, meter_dim = st.muted == true,
            dec = { act = "vol", by = -5 }, inc = { act = "vol", by = 5 } }
    end
    rows[#rows + 1] = onoff("Mute", st.muted == true, { act = "mute", on = st.muted ~= true })
    if st.pinned ~= nil then
        rows[#rows + 1] = onoff("Pin output", st.pinned, { act = "pin", on = not st.pinned },
            "Stop the output following the display")
    end
    rows[#rows + 1] = { kind = "actions", label = "Mixer", hint = "Per-app levels and devices",
        items = { { label = "Open", msg = { act = "mixer" } } } }
    if st.sources and #st.sources > 0 then
        local ins = {}
        for i, s in ipairs(st.sources) do
            ins[i] = { label = s.name, on = s.default, msg = (not s.default) and { act = "sink", id = s.id } or nil }
        end
        rows[#rows + 1] = { kind = "heading", text = "Input device" }
        rows[#rows + 1] = { kind = "choice", label = "Input", options = ins, stack = true }
    end
    more.mic_rows(rows, st)
    more.eq_rows(rows, st)
    return rows
end

local function bars(signal)
    if signal >= 75 then return "󰤨" elseif signal >= 50 then return "󰤥"
    elseif signal >= 25 then return "󰤢" else return "󰤟" end
end

M.onoff, M.bars = onoff, bars

function build.network(st, ui)
    local rows = {}
    if st.wifi_radio ~= nil then
        rows[#rows + 1] = { kind = "heading", text = "Wi-Fi" }
        rows[#rows + 1] = onoff("Wi-Fi", st.wifi_radio, { act = "radio", on = not st.wifi_radio })
        if st.wifi_radio then
            local opts, joined = {}, nil
            for i, n in ipairs(st.wifi or {}) do
                if n.active then joined = n.ssid end
                local label = bars(n.signal) .. "  " .. n.ssid .. (n.secure and "  󰌾" or "")
                if ui.joining == n.ssid then label = label .. "  · connecting…" end
                opts[i] = { label = label, on = n.active, msg = (not n.active) and { act = "wifi", ssid = n.ssid } or nil }
            end
            rows[#rows + 1] = { kind = "choice", label = "Networks", options = opts, stack = true }
            local items = { { label = ui.rescanning and "Scanning…" or "Rescan", msg = (not ui.rescanning) and { act = "rescan" } or nil } }
            if joined then items[2] = { label = "Disconnect", msg = { act = "wifi_off", ssid = joined } } end
            rows[#rows + 1] = { kind = "actions", label = joined and ("Joined " .. joined) or "Not connected",
                hint = "A new locked network asks for its password in a terminal", items = items }
        end
    end
    if st.wifi_saved and #st.wifi_saved > 0 then
        rows[#rows + 1] = { kind = "heading", text = "Saved networks" }
        for _, n in ipairs(st.wifi_saved) do
            local hot = ui.confirm == "unsave " .. n.ssid
            rows[#rows + 1] = { kind = "actions", label = n.ssid, items = {
                { label = hot and "Click again to forget" or "Forget", warn = hot or nil,
                    msg = { act = "wifi_forget", ssid = n.ssid } } } }
        end
    end
    if st.vpn and #st.vpn > 0 then
        local opts, stop = {}, nil
        for _, v in ipairs(st.vpn) do
            if v.disconnect then stop = v
            else opts[#opts + 1] = { label = v.label, on = v.on, msg = { act = "vpn", row = v.row } } end
        end
        rows[#rows + 1] = { kind = "heading", text = "VPN" }
        rows[#rows + 1] = { kind = "choice", label = "Tunnels", options = opts, stack = true }
        if stop then
            rows[#rows + 1] = { kind = "actions", label = "Click a lit tunnel to turn it off",
                items = { { label = "Disconnect all", msg = { act = "vpn", row = stop.row } } } }
        end
    end
    if #rows == 0 then rows[1] = { kind = "note", text = "No Wi-Fi or VPN here" } end
    return rows
end

function build.bluetooth(st, ui)
    local on = st.bt_powered == true
    local rows = {
        { kind = "heading", text = "Adapter" },
        onoff("Bluetooth", on, { act = "bt_power", on = not on }),
    }
    if not on then return rows end
    rows[#rows + 1] = { kind = "heading", text = "Devices" }
    local connected = {}
    for _, d in ipairs(st.bt_connected or {}) do connected[d.mac] = true end
    local paired = {}
    for _, d in ipairs(st.bt_paired or {}) do
        paired[d.mac] = true
        local c = connected[d.mac] == true
        local hot = ui.confirm == "forget " .. d.mac
        rows[#rows + 1] = { kind = "actions", label = d.name, hint = c and "Connected" or "Paired", items = {
            { label = c and "Disconnect" or "Connect", msg = { act = c and "bt_disconnect" or "bt_connect", mac = d.mac } },
            { label = hot and "Click again to forget" or "Forget", warn = hot or nil, msg = { act = "bt_forget", mac = d.mac } },
        } }
    end
    if not next(paired) then rows[#rows + 1] = { kind = "note", text = "No paired devices yet" } end
    rows[#rows + 1] = { kind = "heading", text = "Pair a new device" }
    rows[#rows + 1] = { kind = "actions", label = ui.scanning and "Scanning…" or "Find devices",
        hint = "Put the device in pairing mode first; looks for " .. M.SCAN_SECONDS .. " seconds",
        items = { { label = "Scan", msg = (not ui.scanning) and { act = "bt_scan" } or nil } } }
    if ui.scanned then
        local found = 0
        for _, d in ipairs(st.bt_all or {}) do
            if not paired[d.mac] and d.name ~= d.mac:gsub(":", "-") then
                found = found + 1
                local busy = ui.pairing == d.mac
                rows[#rows + 1] = { kind = "actions", label = d.name, hint = d.mac, items = {
                    { label = busy and "Pairing…" or "Pair", msg = (not busy) and { act = "bt_pair", mac = d.mac } or nil } } }
            end
        end
        if found == 0 and not ui.scanning then rows[#rows + 1] = { kind = "note", text = "Nothing new found" } end
    end
    return rows
end

function build.display(st)
    local rows, enabled = {}, 0
    for _, o in ipairs(st.outputs or {}) do if o.enabled then enabled = enabled + 1 end end
    for _, o in ipairs(st.outputs or {}) do
        rows[#rows + 1] = { kind = "heading", text = M.MONITOR[o.side] and (M.MONITOR[o.side] .. " · " .. o.name) or o.name }
        local last = o.enabled and enabled <= 1
        local row = onoff("Enabled", o.enabled, { act = "output", name = o.name, on = not o.enabled },
            last and "The last monitor stays on" or nil)
        if last then row.options[1].msg = nil end
        rows[#rows + 1] = row
        if o.enabled and o.scale then
            local s = M.SCALE.step
            rows[#rows + 1] = { kind = "stepper", label = "Scale", hint = "Size of text and windows", value = string.format("%.2f×", o.scale),
                dec = { act = "scale", name = o.name, to = o.scale - s }, inc = { act = "scale", name = o.name, to = o.scale + s } }
        end
    end
    if st.missing_randr then rows[#rows + 1] = { kind = "note", text = "On / off needs wlr-randr (not installed yet)" } end
    local posture = st.posture and st.posture.choice and st.posture
    if st.brightness or st.warmth ~= nil or st.rot_lock ~= nil or posture then rows[#rows + 1] = { kind = "heading", text = "Screen" } end
    if st.brightness then
        rows[#rows + 1] = { kind = "stepper", label = "Brightness", hint = "5% a step",
            value = string.format("%d%%", st.brightness), meter = st.brightness / 100,
            dec = { act = "bright", by = -5 }, inc = { act = "bright", by = 5 } }
    end
    if st.warmth ~= nil then
        rows[#rows + 1] = onoff("Reader warmth", st.warmth, { act = "warmth", on = not st.warmth }, "Warmer colours for reading")
    end
    if st.rot_lock ~= nil then
        rows[#rows + 1] = onoff("Rotation lock", st.rot_lock, { act = "rotlock", on = not st.rot_lock }, "Hold the screen the way it is")
    end
    if posture then
        rows[#rows + 1] = onoff("At a desk", posture.desk, { act = "desk", on = not posture.desk }, "A monitor, for another keyboard")
    end
    return rows
end

M.WALLPAPER = { { "sun", "By the sun" }, { "theme", "Theme" }, { "solid", "Solid" } }
M.TRANSITION = { { "fade", "Fade" }, { "zoom", "Zoom" }, { "cut", "Cut" } }

-- ("wallpaper-olive-plum-pos1.png", "olive-plum") → "pos1"; the theme's own picture → "main"
function M.wall_name(file, slug)
    local stem = tostring(file or ""):gsub("%.png$", "")
    if slug then
        local prefix = "wallpaper-" .. slug
        if stem == prefix then return "main" end
        if stem:sub(1, #prefix + 1) == prefix .. "-" then return stem:sub(#prefix + 2) end
    end
    return stem:match("%-(pos%d+)$") or stem
end

local function hhmm(t) return os.date("%H:%M", t) end

local function pick(choices, current, key)
    local opts = {}
    for i, c in ipairs(choices) do
        local on = current == c[1]
        opts[i] = { label = c[2], on = on, msg = (not on) and { act = "look", key = key, value = c[1] } or nil }
    end
    return opts
end

-- st.wall: wallpaper.status; st.schedule/st.set: wallpaper.schedule()
function M.wallpaper_rows(rows, st)
    local w = st.wall or {}
    rows[#rows + 1] = { kind = "heading", text = "Wallpaper" }
    rows[#rows + 1] = { kind = "choice", label = "Wallpaper", options = pick(M.WALLPAPER, w.wanted, "wallpaper") }
    if w.wanted == "sun" then
        rows[#rows + 1] = { kind = "choice", label = "Transition", options = pick(M.TRANSITION, st.transition, "transition") }
    end
    if w.reason then
        rows[#rows + 1] = { kind = "note", text = w.reason }
        if w.reason:find("set", 1, true) then
            rows[#rows + 1] = { kind = "actions", label = "Build the set", hint = "Re-applies the current theme",
                items = { { label = "Build", msg = { act = "build_set" } } } }
        end
    end
    if w.mode ~= "sun" or not st.schedule then return end
    local now = {}
    for _, file in pairs(w.shown or {}) do now[file] = true end
    rows[#rows + 1] = { kind = "heading", text = "Today at " .. tostring(w.place or "?") .. ", darkest first" }
    local by = {}
    for _, win in ipairs(st.schedule) do
        by[win.index] = by[win.index] or {}
        table.insert(by[win.index], hhmm(win.from) .. "–" .. hhmm(win.to))
    end
    for i, e in ipairs(st.set or {}) do
        local lit = now[e.file] == true
        rows[#rows + 1] = { kind = "keys", desc = (lit and "● " or "   ") .. M.wall_name(e.file, (st.theme or {}).slug),
            chips = by[i] or { (lit and "other monitor" or "not today") } }
    end
end

-- settings baked in at config load (colours, decorations, layout): a change reloads
M.RELOADS = { accent = true, corners = true, border = true, unfocused = true, gaps = true,
    density = true, tags = true, clock = true, hidden = true }

M.ACCENT = { { "SUN", "Sun" }, { "MOON", "Moon" }, { "STAR", "Star" }, { "METEOR", "Meteor" } }
M.AUTOMODE = { { "off", "Off" }, { "sun", "Sunrise / sunset" } }

M.CORNERS = { { "leaf", "Leaf" }, { "flipped", "Flipped" }, { "round", "Round" }, { "square", "Square" } }
M.UNFOCUSED = { { "NIGHT", "Dark" }, { "FADE", "Soft" }, { "none", "Hidden" } }

-- look: look.all(); every change here reloads the config, which redraws every window
function M.window_rows(rows, look)
    local function num(key, label, hint, unit)
        local v = look[key] or "?"
        return { kind = "stepper", label = label, hint = hint, value = v .. unit,
            dec = { act = "look_step", key = key, dir = -1 }, inc = { act = "look_step", key = key, dir = 1 } }
    end
    rows[#rows + 1] = { kind = "heading", text = "Windows" }
    rows[#rows + 1] = { kind = "choice", label = "Corners", options = pick(M.CORNERS, look.corners, "corners") }
    rows[#rows + 1] = num("border", "Focus border", "0 draws none", " px")
    rows[#rows + 1] = { kind = "choice", label = "Unfocused border", options = pick(M.UNFOCUSED, look.unfocused, "unfocused") }
    rows[#rows + 1] = num("gaps", "Gaps", "Between windows and round the edge", " px")
end

M.DENSITY = { { "normal", "Normal" }, { "compact", "Compact" } }
M.TAGS = { { "numbers", "Numbers" }, { "dots", "Dots" } }
M.CLOCK = { { "one", "One rail" }, { "both", "Both" }, { "off", "Off" } }
M.CENTRE = { { "stoic", "Stoic quotes" }, { "silly", "Silly quotes" }, { "news", "In the news" },
    { "tips", "Tips & tricks" } }
M.ICON_NAMES = { fleet = "Fleet", sqlch = "sqlch", music = "Music", network = "Network", bluetooth = "Bluetooth", volume = "Volume",
    eggclock = "Egg clock", weather = "Weather", notification = "Bell", mug = "Mug", battery = "Battery",
    power = "Power" }

-- icons: { {name, on}, ... } for the icons this host's rail can show
function M.rail_rows(rows, look, icons)
    rows[#rows + 1] = { kind = "heading", text = "Bar" }
    rows[#rows + 1] = { kind = "choice", label = "Size", options = pick(M.DENSITY, look.density, "density") }
    rows[#rows + 1] = { kind = "choice", label = "Tags", options = pick(M.TAGS, look.tags, "tags") }
    if #icons > 0 then
        local items = {}
        for i, ic in ipairs(icons) do
            items[i] = { label = M.ICON_NAMES[ic.name] or ic.name, on = ic.on, msg = { act = "icon", name = ic.name } }
        end
        rows[#rows + 1] = { kind = "toggles", label = "Icons", hint = "Lit ones show on the bar", items = items }
    end
end

function build.theme(st, ui)
    local t = st.theme or {}
    local cards = {}
    for _, sw in ipairs(st.swatches or {}) do
        if sw.mode == t.mode or sw.current then
            cards[#cards + 1] = { slug = sw.slug, colors = sw.colors, on = sw.current,
                msg = (not sw.current) and { act = "theme_set", slug = sw.slug } or nil }
        end
    end
    local rows = { { kind = "heading", text = "Theme · recolours every app" } }
    if #cards == 0 then
        rows[#rows + 1] = { kind = "cycle", label = "Palette", hint = "Recolours every app", value = t.slug or "?",
            prev = { act = "theme", dir = "prev" }, next = { act = "theme", dir = "next" } }
    else
        rows[#rows + 1] = { kind = "palettes", cards = cards, open = ui.drop == "palettes",
            toggle = { act = "drop", id = "palettes" } }
    end
    rows[#rows + 1] = { kind = "choice", label = "Mode", options = {
        { label = "Dark", on = t.mode == "dark", msg = t.mode ~= "dark" and { act = "mode", mode = "dark" } or nil },
        { label = "Light", on = t.mode == "light", msg = t.mode ~= "light" and { act = "mode", mode = "light" } or nil },
    } }
    rows[#rows + 1] = { kind = "choice", label = "Auto dark / light", hint = "Dark after sunset at the weather location",
        options = pick(M.AUTOMODE, st.automode, "automode") }
    rows[#rows + 1] = { kind = "choice", label = "Accent", hint = "Highlights and the focused window's border",
        options = pick(M.ACCENT, st.accent, "accent") }
    M.wallpaper_rows(rows, st)
    if st.snark ~= nil then
        rows[#rows + 1] = { kind = "heading", text = "Extras" }
        rows[#rows + 1] = onoff("Snark", st.snark, { act = "snark" }, "Cheeky lines in notifications and the bar")
    end
    return rows
end

function build.windows(st)
    local rows = {}
    M.window_rows(rows, st.look or {})
    return rows
end

function build.bar(st)
    local look = st.look or {}
    local rows = { { kind = "heading", text = "Clock" } }
    rows[#rows + 1] = { kind = "choice", label = "Show on", options = pick(M.CLOCK, look.clock, "clock") }
    more.clock_rows(rows, st)
    M.rail_rows(rows, look, st.icons or {})
    rows[#rows + 1] = { kind = "heading", text = "Launcher" }
    rows[#rows + 1] = { kind = "choice", label = "Inside the sun", hint = "Tap it there for the next one",
        options = pick(M.allowed_centres(), look.centre, "centre") }
    return rows
end

build.apps, build.health = more.apps, more.health

function build.notify(st)
    local n = st.notify or {}
    local rows = {
        { kind = "heading", text = "Alerts" },
        onoff("Do not disturb", n.dnd == true, { act = "dnd", on = n.dnd ~= true }, "Only critical notifications pop up"),
        onoff("Quiet", n.quiet == true, { act = "quiet", on = n.quiet ~= true }, "No notification sounds"),
        { kind = "heading", text = "History" },
        { kind = "actions", label = "Notification center", hint = "Remove everything listed",
            items = { { label = "Clear all", msg = { act = "clear" } } } },
    }
    more.mute_rows(rows, st)
    return rows
end

-- ui.tunnel: { host, svc, port } for the New tunnel card (kept across refreshes)
function M.tunnel_form(st, ui)
    local f = ui.tunnel or {}
    local hosts, named = st.hosts or {}, st.named or {}
    local host = f.host
    if not host or not (function() for _, h in ipairs(hosts) do if h == host then return true end end end)() then
        host = hosts[1]
    end
    local svc = f.svc or (named[1] and named[1].name)
    local port = f.port
    if not port then
        for _, n in ipairs(named) do if n.name == svc then port = n.port end end
    end
    ui.tunnel = { host = host, svc = svc, port = port or 3080 }
    return ui.tunnel
end

function build.tunnels(st, ui)
    local rows = { { kind = "heading", text = "Open tunnels" } }
    for _, t in ipairs(st.tunnels or {}) do
        rows[#rows + 1] = { kind = "actions", label = t.host .. "  →  localhost:" .. t.port, items = {
            { label = "Open", msg = { act = "browse", port = t.port } },
            { label = "Close", msg = { act = "tunnel_close", name = t.name } },
        } }
    end
    if not st.tunnels or #st.tunnels == 0 then rows[#rows + 1] = { kind = "note", text = "No tunnels open" } end

    local f = M.tunnel_form(st, ui)
    local name_of = {}
    for _, n in ipairs(st.named or {}) do name_of[n.port] = n.name end
    rows[#rows + 1] = { kind = "heading", text = "New tunnel" }
    rows[#rows + 1] = { kind = "cycle", label = "Host", value = f.host or "?",
        prev = { act = "t_host", dir = -1 }, next = { act = "t_host", dir = 1 } }
    rows[#rows + 1] = { kind = "cycle", label = "Service", hint = "Ports named in hosts/ports.nix", value = f.svc or "?",
        prev = { act = "t_svc", dir = -1 }, next = { act = "t_svc", dir = 1 } }
    rows[#rows + 1] = { kind = "stepper", label = "Port", hint = name_of[f.port] or "Not a named port",
        value = tostring(f.port), dec = { act = "t_port", by = -1 }, inc = { act = "t_port", by = 1 } }
    rows[#rows + 1] = { kind = "actions", label = "localhost:" .. f.port .. " → " .. tostring(f.host) .. ":" .. f.port,
        hint = "Over ssh, then opens it in the browser",
        items = { { label = "Open tunnel", msg = f.host and { act = "tunnel_open" } or nil } } }

    rows[#rows + 1] = { kind = "heading", text = st.ports_root and "Listening here (all processes)" or "Listening here" }
    if not st.ports_root then
        rows[#rows + 1] = { kind = "actions", label = "System processes", hint = "Root's view names every listener; asks for your password",
            items = { { label = "Show", msg = { act = "ports_root" } } } }
    end
    for _, p in ipairs(st.ports or {}) do
        local desc = p.port .. "  ·  " .. p.proc
        if name_of[p.port] then desc = desc .. "  ·  " .. name_of[p.port] end
        rows[#rows + 1] = { kind = "keys", desc = desc, chips = { p.proto, p.addr } }
    end
    if not st.ports or #st.ports == 0 then rows[#rows + 1] = { kind = "note", text = "Nothing listening" } end
    return rows
end

function build.power(st, ui)
    local opts = {}
    for i, p in ipairs(M.PROFILES) do
        local on = st.power == p[1]
        opts[i] = { label = p[2], on = on, msg = (not on) and { act = "profile", name = p[1] } or nil }
    end
    local function item(act, label, armed)
        local hot = ui.confirm == act
        return { label = hot and armed or label, warn = hot or nil, msg = { act = act } }
    end
    local rows = {}
    for i, b in ipairs(st.batteries or {}) do
        if i == 1 then rows[#rows + 1] = { kind = "heading", text = "Battery" } end
        rows[#rows + 1] = { kind = "level", label = #st.batteries > 1 and ("Battery " .. i) or "Charge",
            hint = b.status, value = b.pct .. "%", meter = b.pct / 100, alert = b.pct <= 15 and b.status ~= "Charging" }
    end
    rows[#rows + 1] = { kind = "heading", text = "Session" }
    rows[#rows + 1] = { kind = "actions", items = {
        item("lock", "Lock"), item("logout", "Log out"),
        item("reboot", "Reboot", "Click again to reboot"), item("shutdown", "Shut down", "Click again to shut down"),
    } }
    if st.power then
        rows[#rows + 1] = { kind = "heading", text = "Power profile" }
        rows[#rows + 1] = { kind = "choice", label = "Profile", options = opts }
    end
    if st.awake ~= nil or st.idle ~= nil then rows[#rows + 1] = { kind = "heading", text = "Screen" } end
    if st.awake ~= nil then
        rows[#rows + 1] = onoff("Stay awake", st.awake, { act = "awake", on = not st.awake }, "Stop the screen dimming or locking")
    end
    if st.idle ~= nil then
        rows[#rows + 1] = onoff("Automatic locking", st.idle, { act = "idle", on = not st.idle }, "Lock after a while idle")
    end
    more.idle_rows(rows, st)
    return rows
end

-- st.input: devices.all(); st.has: devices.present()
function build.input(st)
    local dv = require("devices")
    local t, has = st.input or dv.clean(nil), st.has or {}
    local function pick(key, choices)
        local opts = {}
        for i, c in ipairs(choices) do
            local on = t[key] == c[1]
            opts[i] = { label = c[2], on = on, msg = (not on) and { act = "dev", key = key, value = c[1] } or nil }
        end
        return opts
    end
    local function toggle(key, label, hint)
        local on = t[key] == "on"
        return onoff(label, on, { act = "dev", key = key, value = on and "off" or "on" }, hint)
    end
    local function stepper(key, label, hint, value)
        return { kind = "stepper", label = label, hint = hint, value = value,
            dec = { act = "dev_step", key = key, dir = -1 }, inc = { act = "dev_step", key = key, dir = 1 } }
    end
    local function speed(key)
        return { kind = "cycle", label = "Pointer speed", value = dv.SPEED_LABELS[t[key]],
            prev = { act = "dev_step", key = key, dir = -1 }, next = { act = "dev_step", key = key, dir = 1 } }
    end
    local rows = {
        { kind = "heading", text = "Keyboard" },
        stepper("delay", "Repeat delay", "How long a key is held before it repeats", t.delay .. " ms"),
        stepper("rate", "Repeat speed", "Repeats a second once it starts", t.rate),
        { kind = "choice", label = "Caps Lock key", options = pick("caps", {
            { "caps", "Caps Lock" }, { "ctrl", "Ctrl" }, { "escape", "Escape" } }) },
    }
    if has.touchpad then
        rows[#rows + 1] = { kind = "heading", text = "Touchpad" }
        rows[#rows + 1] = toggle("tap", "Tap to click", "Two fingers right-click, three middle-click")
        rows[#rows + 1] = toggle("natural", "Natural scrolling", "Content follows your fingers")
        rows[#rows + 1] = speed("pad_speed")
        rows[#rows + 1] = toggle("dwt", "Ignore while typing", "Stops a palm moving the pointer")
        rows[#rows + 1] = { kind = "choice", label = "Right-click", options = pick("click", {
            { "areas", "Bottom-right corner" }, { "fingers", "Two-finger click" } }) }
    end
    if has.mouse then
        rows[#rows + 1] = { kind = "heading", text = "Mouse" }
        rows[#rows + 1] = speed("mouse_speed")
        rows[#rows + 1] = { kind = "choice", label = "Acceleration", hint = "Flat: moving the same distance always goes as far",
            options = pick("accel", { { "adaptive", "Adaptive" }, { "flat", "Flat" } }) }
        rows[#rows + 1] = toggle("mouse_natural", "Natural scrolling", "The wheel moves the content, not the view")
        rows[#rows + 1] = toggle("left_handed", "Left-handed", "Swaps the left and right buttons")
    end
    return rows
end

function build.keys(st)
    local rows = {
        { kind = "heading", text = "New here?" },
        { kind = "actions", label = "Welcome", hint = "A tour of the basics",
            items = { { label = "Open", msg = { act = "welcome" } } } },
    }
    for _, g in ipairs(st.keys or {}) do
        rows[#rows + 1] = { kind = "heading", text = g.name }
        for _, e in ipairs(g.entries) do rows[#rows + 1] = { kind = "keys", desc = e.desc, chips = e.chips } end
    end
    return rows
end

local SWIPE_HEADINGS = { pad = "Touchpad · three fingers", pinch = "Pinch and hold", edge = "Screen edges" }

-- st.swipes: swipes.all()
function build.swipes(st)
    local sw = require("swipes")
    local rows, group = {}, nil
    for _, g in ipairs(sw.GESTURES) do
        if g.group ~= group then
            group = g.group
            rows[#rows + 1] = { kind = "heading", text = SWIPE_HEADINGS[group] }
        end
        rows[#rows + 1] = { kind = "cycle", label = g.label, value = sw.label((st.swipes or {})[g.id]),
            prev = { act = "swipe", gesture = g.id, dir = -1 }, next = { act = "swipe", gesture = g.id, dir = 1 } }
    end
    return rows
end

function M.rows(id, st, ui)
    local err = (st.errors or {})[id]
    if err then return { { kind = "note", text = err } } end
    local f = build[id]
    if not f then return {} end
    ui = ui or {}
    local rows = f(st, ui)
    if ui.failed and ui.failed.section == id then table.insert(rows, 1, { kind = "note", text = ui.failed.text, alert = true }) end
    return rows
end

local function int(v)
    local n = tonumber(v)
    return n and math.tointeger(n) or nil
end

local function mac(v) return type(v) == "string" and v:match(read.MAC) and v or nil end

local function step(list, cur, dir, key)
    if #list == 0 then return nil end
    local at = 1
    for i, v in ipairs(list) do if (key and v[key] or v) == cur then at = i end end
    return list[(at - 1 + dir) % #list + 1]
end

function M.press(msg, st, ui)
    if type(msg) ~= "table" then return nil end
    ui.failed = nil
    local a = msg.act
    if a == "reboot" or a == "shutdown" then
        if ui.confirm ~= a then ui.confirm = a; return nil end
        ui.confirm = nil
        return { sh = M.SESSION[a] }
    end
    if a == "bt_forget" then
        local m = mac(msg.mac)
        if not m then return nil end
        if ui.confirm ~= "forget " .. m then ui.confirm = "forget " .. m; return { redraw = true } end
        ui.confirm = nil
        return { sh = "bluetoothctl remove " .. m }
    end
    if a == "wifi_forget" then
        for _, n in ipairs(st.wifi_saved or {}) do
            if n.ssid == msg.ssid then
                if ui.confirm ~= "unsave " .. n.ssid then ui.confirm = "unsave " .. n.ssid; return { redraw = true } end
                ui.confirm = nil
                local args = {}
                for i, u in ipairs(n.uuids) do args[i] = "uuid " .. u end
                return { sh = "nmcli con delete " .. table.concat(args, " ") }
            end
        end
        return nil
    end
    -- asks twice, so it has to see ui.confirm
    if a == "forget_clip" then return more.press(msg, st, ui) end
    ui.confirm = nil
    -- network
    if a == "radio" then
        if type(msg.on) ~= "boolean" then return nil end
        return { sh = "nmcli radio wifi " .. (msg.on and "on" or "off") }
    elseif a == "wifi" then
        if type(msg.ssid) ~= "string" or msg.ssid == "" then return nil end
        ui.joining = msg.ssid
        -- a saved or open network joins at once; a new locked one needs a password,
        -- which Snowcap can't take, so nmcli asks for it in a terminal
        local ssid = q(msg.ssid)
        if not require("account").can("terminal") then
            return { after = "joined", sh = "nmcli -w 15 dev wifi connect " .. ssid }
        end
        return { after = "joined", sh = "out=$(nmcli -w 15 dev wifi connect " .. ssid .. " 2>&1) && exit 0; "
            .. "case $out in *[Ss]ecrets*|*password*) exec ghostty --title='Wi-Fi password' -e bash -c "
            .. q('nmcli --ask dev wifi connect "$1" || read -rp "Press Enter to close" _') .. " _ " .. ssid
            .. ";; esac; echo \"$out\" >&2; exit 1" }
    elseif a == "wifi_off" then
        if type(msg.ssid) ~= "string" then return nil end
        return { sh = "nmcli con down id " .. q(msg.ssid) }
    elseif a == "rescan" then
        ui.rescanning = true
        return { after = "rescanned", sh = "nmcli dev wifi rescan 2>/dev/null; sleep 4" }
    elseif a == "vpn" then
        if type(msg.row) ~= "string" then return nil end
        for _, v in ipairs(st.vpn or {}) do
            if v.row == msg.row then return { sh = "bash " .. q(st.vpn_script) .. " --pick " .. q(v.row) } end
        end
        return nil
    -- bluetooth
    elseif a == "bt_power" then
        if type(msg.on) ~= "boolean" then return nil end
        return { sh = "bluetoothctl power " .. (msg.on and "on" or "off") .. " >/dev/null" }
    elseif a == "bt_connect" or a == "bt_disconnect" then
        local m = mac(msg.mac)
        return m and { sh = "bluetoothctl " .. (a == "bt_connect" and "connect " or "disconnect ") .. m .. " >/dev/null" } or nil
    elseif a == "bt_scan" then
        ui.scanning, ui.scanned = true, true
        return { after = "scanned", sh = "bluetoothctl power on >/dev/null; bluetoothctl pairable on >/dev/null; "
            .. "bluetoothctl --timeout " .. M.SCAN_SECONDS .. " scan on >/dev/null 2>&1; true" }
    elseif a == "bt_pair" then
        local m = mac(msg.mac)
        if not m then return nil end
        ui.pairing = m
        return { after = "paired", sh = "bluetoothctl --timeout 30 pair " .. m .. " >/dev/null && bluetoothctl trust " .. m
            .. " >/dev/null && bluetoothctl connect " .. m .. " >/dev/null" }
    -- sound extras
    elseif a == "pin" then
        if type(msg.on) ~= "boolean" or not st.pin_file then return nil end
        return { sh = (msg.on and "touch " or "rm -f ") .. q(st.pin_file) }
    elseif a == "mixer" then
        return { sh = "setsid -f pwvucontrol >/dev/null 2>&1", close = true }
    -- display extras
    elseif a == "bright" then
        local by = int(msg.by)
        if not by then return nil end
        return { sh = string.format("brightnessctl -e4 -n2%% set %d%%%s >/dev/null", math.abs(by), by < 0 and "-" or "+") }
    elseif a == "warmth" then
        if type(msg.on) ~= "boolean" then return nil end
        return { warmth = msg.on }
    elseif a == "desk" then
        if type(msg.on) ~= "boolean" then return nil end
        return { desk = msg.on }
    elseif a == "rotlock" then
        if type(msg.on) ~= "boolean" then return nil end
        return { rot_lock = msg.on }
    elseif a == "snark" then
        return { sh = "snark toggle >/dev/null" }
    -- screen
    elseif a == "awake" then
        if type(msg.on) ~= "boolean" then return nil end
        return { sh = "desktop-prefs awake " .. (msg.on and "on" or "off") }
    elseif a == "idle" then
        if type(msg.on) ~= "boolean" then return nil end
        return { sh = "systemctl --user " .. (msg.on and "start" or "stop") .. " hypridle.service" }
    -- tunnels
    elseif a == "t_host" or a == "t_svc" or a == "t_port" then
        local f = M.tunnel_form(st, ui)
        if a == "t_host" then
            f.host = step(st.hosts or {}, f.host, int(msg.dir) or 1) or f.host
        elseif a == "t_svc" then
            local n = step(st.named or {}, f.svc, int(msg.dir) or 1, "name")
            if n then f.svc, f.port = n.name, n.port end
        else
            f.port = math.max(1, math.min(65535, f.port + (int(msg.by) or 0)))
        end
        return { redraw = true }
    elseif a == "dev" then
        local dv = require("devices")
        return dv.valid(msg.key, msg.value) and { device = { key = msg.key, value = msg.value } } or nil
    elseif a == "dev_step" then
        local dv = require("devices")
        if msg.dir ~= 1 and msg.dir ~= -1 then return nil end
        local v = dv.step(msg.key, (st.input or {})[msg.key], msg.dir)
        return v and { device = { key = msg.key, value = v } } or nil
    elseif a == "swipe" then
        local sw = require("swipes")
        local dir = int(msg.dir)
        if (dir ~= 1 and dir ~= -1) or sw.DEFAULTS[msg.gesture] == nil then return nil end
        return { swipe = { gesture = msg.gesture, action = sw.next_action((st.swipes or {})[msg.gesture], dir) } }
    elseif a == "tunnel_open" then
        local f = M.tunnel_form(st, ui)
        if not f.host then return nil end
        return { sh = "ssh-tunnel open " .. q(f.host) .. " " .. math.tointeger(f.port), close = true }
    elseif a == "tunnel_close" then
        if type(msg.name) ~= "string" or not msg.name:match("^[%w%._%-]+%-%d+$") then return nil end
        return { sh = "ssh-tunnel close " .. q(msg.name) }
    elseif a == "browse" then
        local port = int(msg.port)
        return port and { sh = "xdg-open http://localhost:" .. port, close = true } or nil
    elseif a == "ports_root" then
        return { root_ports = true }
    elseif a == "look" then
        if type(msg.key) ~= "string" or type(msg.value) ~= "string" then return nil end
        -- the accent is baked into every layer's colours and the window borders: reload
        return { look = { key = msg.key, value = msg.value }, reload = M.RELOADS[msg.key] }
    elseif a == "icon" then
        if type(msg.name) ~= "string" then return nil end
        local lk = require("look")
        return { look = { key = "hidden", value = lk.toggle_hidden(msg.name) }, reload = true }
    elseif a == "look_step" then
        if type(msg.key) ~= "string" or (msg.dir ~= 1 and msg.dir ~= -1) then return nil end
        local v = require("look").step(msg.key, msg.dir)
        return v and { look = { key = msg.key, value = v }, reload = M.RELOADS[msg.key] } or nil
    elseif a == "drop" then
        ui.drop = ui.drop ~= msg.id and msg.id or nil
        return { redraw = true }
    elseif a == "theme_set" then
        ui.drop = nil
        for _, sw in ipairs(st.swatches or {}) do
            if sw.slug == msg.slug then return { sh = "drmis set " .. q(sw.slug) } end
        end
        return nil
    elseif a == "build_set" then
        return { sh = "drmis set \"$(cat \"$HOME/.local/state/theme\")\"" }
    end
    if a == "sink" then
        local id = int(msg.id)
        return id and { sh = "wpctl set-default " .. id } or nil
    elseif a == "vol" then
        local by = int(msg.by)
        if not by then return nil end
        return { sh = string.format("wpctl set-volume @DEFAULT_AUDIO_SINK@ %d%%%s -l 1.0", math.abs(by), by < 0 and "-" or "+") }
    elseif a == "mute" then
        -- the target state, as dnd/quiet below
        if type(msg.on) ~= "boolean" then return nil end
        return { sh = "wpctl set-mute @DEFAULT_AUDIO_SINK@ " .. (msg.on and "1" or "0") }
    elseif a == "output" then
        if type(msg.name) ~= "string" or not msg.name:match("^[%w%-]+$") then return nil end
        return { sh = "wlr-randr --output " .. msg.name .. (msg.on and " --on" or " --off") }
    elseif a == "scale" then
        local to = tonumber(msg.to)
        if type(msg.name) ~= "string" or not to then return nil end
        return { scale = msg.name, to = math.max(M.SCALE.min, math.min(M.SCALE.max, to)) }
    elseif a == "theme" then
        return (msg.dir == "prev" or msg.dir == "next") and { sh = "drmis " .. msg.dir } or nil
    elseif a == "mode" then
        return (msg.mode == "dark" or msg.mode == "light") and { sh = "drmis mode " .. msg.mode } or nil
    elseif a == "dnd" or a == "quiet" or a == "clear" then
        if type(st.cairn) ~= "string" then return nil end
        -- the target state, not toggle: cairn's frame lags the CLI, so a
        -- second click on a stale panel would flip it back
        return { sh = st.cairn .. (a == "clear" and " clear" or (" " .. a .. (msg.on and " on" or " off"))) }
    elseif a == "profile" then
        for _, p in ipairs(M.PROFILES) do
            if p[1] == msg.name then return { sh = "powerprofilesctl set " .. p[1] } end
        end
        return nil
    elseif a == "lock" or a == "logout" then
        return { sh = M.SESSION[a] }
    end
    return more.press(msg, st, ui)
end

return M
