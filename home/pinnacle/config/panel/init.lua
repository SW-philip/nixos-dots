-- The control panel layer: one at a time, centred on the focused output.
-- Reads run in loop coroutines (never block the config loop); clicks are
-- spawned through the compositor so a slow command can't stall it.
local Layer = require("snowcap.layer")
local W = require("snowcap.widget")
local Input = require("pinnacle.input")
local Output = require("pinnacle.output")
local Process = require("pinnacle.process")
local cqueues = require("cqueues")
local util = require("pinnacle.util")
local loop = require("pinnacle.grpc.client").client.loop
local place = require("place")
local outside = require("outside")
local monitors = require("monitors")
local feed = require("rail.feed")
local popover = require("rail.popover")
local theme = require("rail.theme")
local keys = require("panel.keys")
local read = require("panel.read")
local sections = require("panel.sections")
local more = require("panel.more")
local view = require("panel.view")
local net = require("panel.net")

local ESCAPE = 0xff1b
local M = { open = nil, section = "sound", ui = {}, state = { errors = {} }, caps = {} }
local colors = theme.colors(nil)
local HOME = os.getenv("HOME") or ""
local RUNTIME = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
-- named ports from hosts/ports.nix, written by home/tunnel.nix (prepko only)
local PORTS = HOME .. "/.local/share/pinnacle/ports.lua"

local exists, capture = net.exists, net.capture

-- a user unit's state: nil when the unit doesn't exist here
local function unit_on(unit)
    if not capture("systemctl --user list-unit-files " .. unit .. " --no-legend 2>/dev/null") then return nil end
    return capture("systemctl --user is-active " .. unit .. " 2>/dev/null") == "active\n"
end

-- tab-separated lines from settings-data (pkgs/settings-window, cli.py)
local function data(what)
    local out = capture("settings-data " .. what .. " 2>/dev/null")
    if not out then return nil end
    local rows = {}
    for _, line in ipairs(read.lines(out)) do
        local cells = {}
        for cell in line:gmatch("[^\t]+") do cells[#cells + 1] = cell end
        rows[#rows + 1] = cells
    end
    return rows
end
local gather = {}
function gather.sound(st)
    local status = capture("wpctl status 2>/dev/null")
    if not status then st.errors.sound = "Couldn't reach wpctl"; return end
    st.sinks = read.sinks(status)
    st.sources = read.sources(status)
    st.volume, st.muted = read.volume(capture("wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null"))
    -- the desktop's set-default-sink (home/niri/scripts.nix) checks this file
    st.mic_volume, st.mic_muted = read.volume(capture("wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null"))
    st.eq = {}
    for _, r in ipairs(data("eq") or {}) do st.eq[#st.eq + 1] = { name = r[1], on = r[2] == "1" } end
    if monitors.is_desktop() then
        st.pin_file = RUNTIME .. "/audio-output-pinned"
        st.pinned = exists(st.pin_file)
    end
end
function gather.network(st) net.network(st); net.wifi_saved(st) end
function gather.bluetooth(st) net.bluetooth(st, M.ui) end
function gather.tunnels(st)
    local hosts = capture("ssh-tunnel hosts 2>/dev/null")
    if not hosts then st.errors.tunnels = "Couldn't run ssh-tunnel"; return end
    st.hosts = read.lines(hosts)
    st.tunnels = read.tunnels(capture("ssh-tunnel active 2>/dev/null"))
    st.ports_root = M.ui.root_ports ~= nil
    st.ports = read.ports(M.ui.root_ports or capture("ssh-tunnel ports 2>/dev/null"))
    local ok, named = pcall(dofile, PORTS)
    st.named = {}
    if ok and type(named) == "table" then
        for name, port in pairs(named) do
            if type(port) == "number" then st.named[#st.named + 1] = { name = name, port = port } end
        end
        table.sort(st.named, function(a, b) return a.name < b.name end)
    end
end
function gather.display(st)
    local outs = Output.get_all()
    local req = {}
    for i, o in ipairs(outs) do
        req[2 * i - 1] = function() return o:enabled() end
        req[2 * i] = function() return o:scale() end
    end
    local res = util.batch(req)
    st.outputs = {}
    for i, o in ipairs(outs) do
        st.outputs[i] = { name = o.name, side = monitors.side(o), enabled = res[2 * i - 1] == true, scale = res[2 * i] }
    end
    -- left monitor first, then right, then anything else by name
    local rank = { left = 1, right = 2 }
    table.sort(st.outputs, function(a, b)
        local ra, rb = rank[a.side] or 3, rank[b.side] or 3
        if ra ~= rb then return ra < rb end
        return a.name < b.name
    end)
    st.missing_randr = capture("command -v wlr-randr") == nil
    st.brightness = read.brightness(capture("brightnessctl -m -c backlight 2>/dev/null"))
    st.warmth = require("warmth").enabled()
    st.rot_lock = require("iio").locked()
    local tablet = require("tablet")
    st.posture = { choice = tablet.uncovered(), desk = tablet.desk() }
end
function gather.theme(st)
    local list = capture("drmis list 2>/dev/null")
    if not list then st.errors.theme = "Couldn't reach drmis"; return end
    local f = io.open(os.getenv("HOME") .. "/.local/state/theme")
    local current = f and f:read("a") or ""
    if f then f:close() end
    st.theme = read.theme(current, list)
    local ok, wall = pcall(require, "wallpaper")
    if ok then
        st.wall = wall.status
        st.schedule, st.set = wall.schedule()
    end
    local lk = require("look")
    st.transition, st.accent, st.automode = lk.get("transition"), lk.get("accent"), lk.get("automode")
    st.swatches = read.swatches(capture("drmis list --swatch 2>/dev/null"))
    local snark = capture("command -v snark >/dev/null && snark status 2>/dev/null")
    if snark then st.snark = snark:find("on", 1, true) ~= nil end
end
function gather.windows(st) st.look = require("look").all() end
local function file_word(path)
    local f = io.open(path)
    if not f then return "" end
    local s = (f:read("a") or ""):match("%S+") or ""
    f:close()
    return s
end
function gather.bar(st)
    local lk = require("look")
    st.look = lk.all()
    local face = file_word(more.CLOCK .. "/face")
    st.clock = { face = face ~= "" and face or "glance", h24 = file_word(more.CLOCK .. "/24h") == "1" }
    -- the icons this host's rail can carry, lit unless hidden
    local modules, defs, hidden = require("rail.modules"), require("rail.feed").defs, lk.hidden()
    st.icons = {}
    for _, name in ipairs(lk.ICONS) do
        if modules.wanted(name, defs) then st.icons[#st.icons + 1] = { name = name, on = not hidden[name] } end
    end
end
function gather.apps(st)
    local rows = data("apps")
    if not rows then st.errors.apps = "Couldn't read default apps (needs a rebuild?)"; return end
    st.defaults = {}
    for _, r in ipairs(rows) do
        local kind, id, name, on = table.unpack(r)
        st.defaults[kind] = st.defaults[kind] or {}
        table.insert(st.defaults[kind], { id = id, name = name, on = on == "1" })
    end
end
function gather.health(st)
    st.health = data("info")
    if not st.health then st.errors.health = "Couldn't read this (needs a rebuild?)" end
end
function gather.notify(st)
    local frame = feed.latest.notification or {}
    st.notify = { dnd = frame.dnd == true, quiet = frame.quiet == true }
    st.cairn = (feed.defs.notification or {}).cli
    if not st.cairn then st.errors.notify = "cairn isn't running" end
    st.muted_apps = read.lines(capture("desktop-prefs muted 2>/dev/null") or "")
    local seen, apps = {}, {}
    for _, item in ipairs(type(frame.items) == "table" and frame.items or {}) do
        if type(item.app) == "string" and item.app ~= "" and not seen[item.app] then
            seen[item.app] = true
            apps[#apps + 1] = item.app
        end
    end
    table.sort(apps)
    st.seen_apps = apps
end
function gather.swipes(st) st.swipes = require("swipes").all() end
function gather.input(st)
    local dv = require("devices")
    st.input, st.has = dv.all(), dv.present()
end
function gather.power(st)
    st.power = read.profile(capture("powerprofilesctl get 2>/dev/null"))
    st.batteries = read.batteries(capture(
        "for b in /sys/class/power_supply/BAT*; do [ -e \"$b/capacity\" ] && echo \"$(cat \"$b/capacity\") $(cat \"$b/status\")\"; done 2>/dev/null"))
    local awake = capture("command -v desktop-prefs >/dev/null && desktop-prefs awake status 2>/dev/null")
    if awake then st.awake = awake:match("^on") ~= nil end
    st.idle = unit_on("hypridle.service")
    st.times = {}
    for _, t in ipairs(more.IDLE) do
        st.times[t[1]] = tonumber((capture("desktop-prefs effective " .. t[1] .. " 2>/dev/null") or ""):match("%d+"))
    end
end
function gather.keys(st)
    st.keys = keys.groups(Input.bind_infos())
end

local function redraw()
    local o = M.open
    if o and o.handle then pcall(o.handle.send_message, o.handle, { redraw = true }) end
end

-- Reads gather into a scratch table and land only if no newer refresh has
-- started, so quick clicks or a section switch can't leave a stale read on screen.
function M.refresh()
    local id = M.section
    M.seq = (M.seq or 0) + 1
    local seq = M.seq
    loop:wrap(function()
        local fresh = { errors = {} }
        local ok, err = pcall(gather[id], fresh)
        if not ok then print("panel " .. id .. ": " .. tostring(err)) end
        if seq ~= M.seq then return end
        local st = M.state
        for k, v in pairs(fresh) do if k ~= "errors" then st[k] = v end end
        st.errors[id] = fresh.errors[id] or (not ok and "Couldn't read this: see the pinnacle log") or nil
        redraw()
    end)
end

-- What a finished long action clears from ui (sections.press sets it going).
local AFTER = {
    joined = function(ui) ui.joining = nil end,
    rescanned = function(ui) ui.rescanning = nil end,
    scanned = function(ui) ui.scanning = nil end,
    paired = function(ui) ui.pairing = nil end,
}

-- A non-zero exit shows a line in the section it came from.
local function run(cmd, section, after)
    local child = Process.spawn({ "sh", "-c", cmd })
    if not child then
        if after and AFTER[after] then AFTER[after](M.ui) end
        M.ui.failed = { section = section, text = "Couldn't start that" }
        return M.refresh()
    end
    loop:wrap(function()
        local ok, ret = pcall(child.wait, child)
        local code = ok and type(ret) == "table" and ret.exit_code
        if after and AFTER[after] then AFTER[after](M.ui) end
        if code and code ~= 0 then
            M.ui.failed = { section = section, text = "That didn't work (exit " .. tostring(code) .. ")" }
        end
        M.refresh()
    end)
end

-- The polkit dialog is a window, under this layer: close, ask, then reopen on
-- Tunnels with root's listing (kept until the panel module reloads).
local function root_ports()
    M.close()
    loop:wrap(function()
        local out = capture("ssh-tunnel ports --root 2>/dev/null")
        if out then M.ui.root_ports = out
        else M.ui.failed = { section = "tunnels", text = "Couldn't read system processes (password refused?)" } end
        M.open_on("tunnels")
    end)
end

-- drmis reloads the Pinnacle config to recolour it, which takes this layer
-- down with the old config; the next config reopens on the marked section.
local REOPEN = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/pinnacle-panel-reopen"
local function mark_reopen(section)
    local f = io.open(REOPEN, "w")
    if f then f:write(os.time(), " ", section); f:close() end
end

local function program()
    local p = {}
    function p:update(msg)
        if type(msg) ~= "table" or msg.redraw then return end
        if msg.close then pcall(M.close); return end
        if msg.section then
            M.section, M.ui.confirm, M.ui.failed, M.ui.drop = msg.section, nil, nil, nil
            M.refresh()
            return
        end
        local ok, err = pcall(function()
            local act = sections.press(msg, M.state, M.ui)
            if not act then return end
            if act.redraw then
                redraw()
            elseif act.root_ports then
                root_ports()
            elseif act.look then
                if require("look").set(act.look.key, act.look.value) then
                    if act.reload then
                        mark_reopen(M.section)
                        run("systemctl --user reload pinnacle.service", M.section)
                        return
                    end
                    if act.look.key == "automode" then
                        local auto = require("automode")
                        auto.reset()
                        auto.check()
                    end
                    require("wallpaper").sync(true)
                end
                M.refresh()
            elseif act.device then
                local dv = require("devices")
                if dv.set(act.device.key, act.device.value) then dv.apply() end
                M.refresh()
            elseif act.swipe then
                require("swipes").set(act.swipe.gesture, act.swipe.action)
                M.refresh()
            elseif act.sh then
                if msg.act == "theme" or msg.act == "mode" or msg.act == "build_set" or msg.act == "theme_set" then mark_reopen(M.section) end
                -- an output switched off takes its layers with it, and no disconnect fires
                if msg.act == "output" and msg.on == false and M.open and M.open.output == msg.name then M.close() end
                -- a browser, mixer or terminal opens under this layer
                if act.close then M.close() end
                run(act.sh, M.section, act.after)
                if act.after then redraw() end
            elseif act.warmth ~= nil then
                require("warmth").set_enabled(act.warmth)
            elseif act.desk ~= nil then
                local tablet = require("tablet")
                if tablet.desk() ~= act.desk then tablet.toggle_desk() end
                M.refresh()
            elseif act.rot_lock ~= nil then
                require("iio").set_lock(act.rot_lock)
                M.refresh()
            elseif act.scale then
                local o = Output.get_by_name(act.scale)
                if o then o:set_scale(act.to) end
                M.refresh()
            end
        end)
        if not ok then print("panel click: " .. tostring(err)) end
    end
    function p:view()
        local ok, def = pcall(function()
            return view.panel(W, colors, theme.sizes, sections.list(M.caps), M.section, sections.rows(M.section, M.state, M.ui))
        end)
        if ok then return def end
        print("panel view: " .. tostring(def))
        return view.broken(W, colors, theme.sizes)
    end
    return p
end

function M.close()
    local o = M.open
    M.open, M.ui.confirm, M.ui.failed, M.ui.drop = nil, nil, nil, nil
    if o and o.drop then o.drop() end
    if o and o.handle then pcall(o.handle.close, o.handle) end
end

local function open_on(section)
    if section then M.section = section end
    local known = false
    for _, s in ipairs(sections.list(M.caps)) do known = known or s.id == M.section end
    if not known then M.section = "sound" end
    M.close()
    pcall(popover.close)
    local out = Output.get_focused()
    if not out then return end
    local token = { output = out.name }
    M.open = token
    M.refresh()
    local drop = outside.guard(out.name, Layer.zlayer.TOP, function()
        if M.open == token then M.close() end
    end, function()
        if M.open ~= token then return end
        place({
            program = program(),
            output = out.name,
            exclusive_zone = "respect",
            keyboard_interactivity = Layer.keyboard_interactivity.ON_DEMAND,
            layer = Layer.zlayer.TOP,
        }, function(handle)
            if M.open ~= token then
                if handle then handle:close() end
                return
            end
            if not handle then M.close(); return end
            token.handle = handle
            -- new_widget took its view() before yielding on the gRPC call; a read
            -- that landed meanwhile had no handle to redraw
            redraw()
            handle:on_key_press(function(_, key)
                if key == ESCAPE and M.open == token then pcall(M.close) end
            end)
        end)
    end)
    if M.open == token then token.drop = drop else drop() end
end

-- keybind entry points: a gRPC error here must not escape into Pinnacle's input handler
function M.open_on(section)
    local ok, err = pcall(open_on, section)
    if not ok then print("panel open: " .. tostring(err)) end
end

function M.toggle()
    if M.open then pcall(M.close) else M.open_on(nil) end
end

function M.setup(palette)
    colors = theme.colors(palette)
    M.caps = { tunnels = exists(PORTS) }
    Output.connect_signal({
        disconnect = function(output)
            if M.open and M.open.output == output.name then M.close() end
        end,
    })
    feed.on_change(function(name)
        if name == "notification" and M.open and M.section == "notify" then M.refresh() end
    end)
    local f = io.open(REOPEN)
    if not f then return end
    local stamp, section = (f:read("a") or ""):match("^(%d+) (%a+)")
    f:close()
    os.remove(REOPEN)
    if stamp and os.time() - tonumber(stamp) <= 15 then
        loop:wrap(function()
            cqueues.sleep(0.5) -- let the new config's outputs and Snowcap settle
            M.open_on(section)
        end)
    end
end

return M
