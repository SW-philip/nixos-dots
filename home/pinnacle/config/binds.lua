-- Keybinds, with niri's (home/niri/config.kdl.nix binds{}) as the reference:
-- same keys for the same jobs, translated to tags where niri's columns and
-- workspaces have no twin. Mod+Slash lists them all.
local Pinnacle = require("pinnacle")
local Input = require("pinnacle.input")
local Process = require("pinnacle.process")
local Output = require("pinnacle.output")
local Tag = require("pinnacle.tag")
local Window = require("pinnacle.window")
local Snowcap = require("pinnacle.snowcap")
local util = require("pinnacle.util")
local cqueues = require("cqueues")
local layouts = require("layouts")

local M = {}

-- Set after a keyboard move: a relayout can slide a window under a still
-- pointer, and focus-follows-mouse must not take focus back for that.
M.quiet_until = 0
function M.pointer_may_focus() return cqueues.monotime() >= M.quiet_until end
local function hush() M.quiet_until = cqueues.monotime() + 0.4 end

local function sh(cmd) return function() Process.spawn("sh", "-c", cmd) end end
local function run(...) local argv = { ... }; return function() Process.spawn(table.unpack(argv)) end end
local function notify(title, body)
    Process.spawn("notify-send", "-a", "pinnacle", "-u", "low", title, body or "")
end

local function focused_tag()
    local out = Output.get_focused()
    return out and out:active_tags()[1], out
end

-- Tiled windows on the focused output's active tag, in Pinnacle's tiling order.
local function columns(tag)
    local wins = Window.get_all()
    local req = {}
    for i, w in ipairs(wins) do
        req[2 * i - 1] = function() return w:tags() end
        req[2 * i] = function() return w:tiled() end
    end
    local res = util.batch(req)
    local list = {}
    for i, w in ipairs(wins) do
        local on = false
        for _, t in ipairs(res[2 * i - 1] or {}) do
            if t.id == tag.id then on = true end
        end
        if on and res[2 * i] then list[#list + 1] = w end
    end
    return list
end

local function index_of(list, w)
    for i, x in ipairs(list) do if x.id == w.id then return i - 1 end end
end

-- After focus or order changed in a scroll tag, bring the focused column into view.
local function follow(requester)
    local tag = focused_tag()
    if not tag or layouts.kind(tag) ~= "scroll" then return end
    local w = Window.get_focused()
    local at = w and index_of(columns(tag), w)
    if at then
        layouts.set_view(tag, at)
        hush()
        requester:request_layout()
    end
end

local function focus_dir(requester, dir)
    return function()
        local w = Window.get_focused()
        local target = w and w:in_direction(dir)[1]
        if not target then
            -- nothing visible that way: hop to the next monitor, as niri's focus-column-or-monitor
            local out = Output.get_focused()
            local next_out = out and out:in_direction(dir)[1]
            if next_out then next_out:focus() end
            return
        end
        hush()
        target:set_focused(true)
        target:raise()
        follow(requester)
    end
end

-- Along the strip by window, not direction: the columns out of view are slivers
local function step_column(requester, tag, by)
    local list = columns(tag)
    local w = Window.get_focused()
    local at = w and index_of(list, w) or layouts.view(tag)
    local target = list[at + 1 + by]
    if not target then return end
    hush()
    target:set_focused(true)
    target:raise()
    follow(requester)
end

local function swap_dir(requester, dir)
    return function()
        local w = Window.get_focused()
        local target = w and w:in_direction(dir)[1]
        if not target then return end
        hush()
        w:swap(target)
        w:set_focused(true)
        follow(requester)
    end
end

-- Mod+Tab: niri's workspace up/down over tags, wrapping
local function step_tag(names, by, carry)
    return function()
        local tag = focused_tag()
        if not tag then return end
        local here = tonumber(tag:name()) or 1
        local name = names[((here - 1 + by) % #names) + 1]
        local dest = Tag.get(name)
        if not dest then return end
        if carry then
            local w = Window.get_focused()
            if w then w:move_to_tag(dest) end
        end
        dest:switch_to()
    end
end

local function on_focused(f)
    return function()
        local w = Window.get_focused()
        if w then f(w) end
    end
end

-- ~/Pictures is a link into desktop's NFS share on surface, dangling while it is
-- unmounted: save locally then, so a screenshot never fails silently.
local function shoot(grim_args)
    return 'dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"; '
        .. 'mkdir -p "$dir" 2>/dev/null || { dir="$HOME/.local/share/screenshots"; mkdir -p "$dir"; }; '
        .. 'f="$dir/$(date +%Y%m%d-%H%M%S).png"; grim ' .. grim_args
        .. ' "$f" && wl-copy < "$f" && { shutter-sound & } && notify-send -a pinnacle -u low Screenshot "$f"'
end

-- The browser this account has: prepko's default first
local function browser()
    for _, id in ipairs({ "floorp", "firefox" }) do
        local cmd = require("apps").command(id)
        if cmd then return id, cmd end
    end
end

-- To this app's window, on whatever tag it is; false if it has none
function M.to_window(id)
    for _, w in ipairs(Window.get_all()) do
        if (w:app_id() or ""):lower() == id then
            local tag = not w:is_on_active_tag() and (w:tags() or {})[1]
            if tag and tag:name() == "parked" then require("tablet").show(w.id); return true end
            if tag then tag:switch_to() end
            hush()
            w:set_focused(true)
            w:raise()
            return true
        end
    end
    return false
end

-- To this app's window, or open one
local function go_to(id, cmd)
    if M.to_window(id) then return end
    Process.spawn("sh", "-c", cmd)
end

local function to_browser()
    local id, cmd = browser()
    if id then go_to(id, cmd) end
end

-- Not every account has every app; a bind to a missing one would sit dead in the list
local function installed(bin)
    local f = io.open("/etc/profiles/per-user/" .. (os.getenv("USER") or "") .. "/bin/" .. bin)
    if f then f:close() end
    return f ~= nil
end

function M.setup(opts)
    local mod, requester, rail, panel = opts.mod, opts.requester, opts.rail, opts.panel
    local key = Input.key
    local function bind(mods, k, group, desc, f)
        Input.keybind(mods, k, f, { group = group, description = desc })
    end

    -- Horizon is the launcher, on whichever output has focus
    local function launcher()
        local output = require("pinnacle.output").get_focused()
        if output then require("horizon").toggle(output) end
    end

    -- Apps (niri's set; Mod+Space launcher replaces Mod+D)
    local can = require("account").can
    -- A pad's PS button, from a feed that prints a line per press (home/kid/pad-home.nix)
    if rail then
        require("rail.feed").on_change(function(name) if name == "padhome" then launcher() end end)
    end
    if can("terminal") then bind({ mod }, key.Return, "Apps", "Terminal", run("ghostty")) end
    bind({ mod }, key.space, "Apps", "Launcher", launcher)
    if can("files") then bind({ mod }, "e", "Apps", "Files", run("nemo")) end
    if can("clipboard") then
        bind({ mod }, "v", "Apps", "Clipboard history", sh("cliphist list | menu --dmenu | cliphist decode | wl-copy"))
    end
    if can("news") then bind({ mod }, "n", "Apps", "Search the news", function() require("centre").search() end) end
    if installed("vespr") then
        bind({ mod }, "w", "Apps", "Write", function() go_to("io.github.sw_philip.vespr", "exec vespr") end)
    end
    bind({ mod }, "b", "Apps", "Notifications", function() if rail then rail.toggle("notification") end end)
    bind({ mod }, "s", "Apps", "Control panel", function() if panel then panel.toggle() end end)

    -- Windows
    bind({ mod }, "q", "Window", "Close", on_focused(function(w) w:close() end))
    bind({ mod, "shift" }, "q", "Window", "Force quit (a stuck app)", on_focused(function(w)
        local cmd = require("apps").force_quit_cmd(w:app_id() or "")
        if cmd then Process.spawn("sh", "-c", cmd) end
    end))
    bind({ mod }, "f", "Window", "Fullscreen", on_focused(function(w) w:toggle_fullscreen(); w:raise() end))
    bind({ mod }, "m", "Window", "Maximize", on_focused(function(w) w:toggle_maximized(); w:raise() end))
    bind({ mod, "shift" }, "f", "Window", "Toggle floating", on_focused(function(w) w:toggle_floating(); w:raise() end))
    bind({ mod, "ctrl" }, "f", "Window", "Focus between floating and tiled", on_focused(function(w)
        local want_floating = not w:floating()
        for _, o in ipairs(w:output() and w:output():keyboard_focus_stack_visible() or {}) do
            if o.id ~= w.id and o:floating() == want_floating then
                o:set_focused(true); o:raise(); return
            end
        end
    end))

    -- Focus and move: hjkl or arrows; at an edge, focus crosses to the next monitor
    for _, d in ipairs({ { "h", key.Left, "left" }, { "l", key.Right, "right" },
                         { "j", key.Down, "down" }, { "k", key.Up, "up" } }) do
        bind({ mod }, d[1], "Focus", "Focus " .. d[3], focus_dir(requester, d[3]))
        bind({ mod }, d[2], "Focus", "Focus " .. d[3], focus_dir(requester, d[3]))
        bind({ mod, "shift" }, d[1], "Focus", "Swap " .. d[3], swap_dir(requester, d[3]))
    end

    -- Layout and size
    bind({ mod }, "r", "Layout", "Switch tag layout: dwindle / scroll", function()
        local tag = focused_tag()
        if not tag then return end
        notify("Layout", layouts.cycle(tag))
        requester:request_layout()
    end)
    local function size(dx, dy)
        return function()
            local tag, out = focused_tag()
            if not tag then return end
            if dx ~= 0 and layouts.kind(tag) == "scroll" then
                layouts.grow(tag, dx * layouts.WIDTH.step)
                requester:request_layout()
                return
            end
            local w = Window.get_focused()
            local s = out and out:logical_size()
            if not (w and s) then return end
            local px = math.floor(0.05 * (dx ~= 0 and s.width or s.height))
            w:resize_tile(dx ~= 0 and { right = dx * px } or { bottom = dy * px })
        end
    end
    bind({ mod }, key.minus, "Layout", "Narrower", size(-1, 0))
    bind({ mod }, key.equal, "Layout", "Wider", size(1, 0))
    bind({ mod, "shift" }, key.minus, "Layout", "Shorter", size(0, -1))
    bind({ mod, "shift" }, key.equal, "Layout", "Taller", size(0, 1))

    -- Tags (niri's workspaces), from tags.lua
    local names = opts.tag_names
    for _, spec in ipairs(require("tags")) do
        local name, label = spec.name, spec.label
        bind({ mod }, name, "Tag", "View tag " .. name .. " (" .. label .. ")", function()
            local t = Tag.get(name); if t then t:switch_to() end
        end)
        bind({ mod, "shift" }, name, "Tag", "Move window to tag " .. name .. " (" .. label .. ")", on_focused(function(w)
            local t = Tag.get(name); if t then w:move_to_tag(t) end
        end))
    end
    bind({ mod }, key.Tab, "Tag", "Next tag", step_tag(names, 1))
    bind({ mod, "shift" }, key.Tab, "Tag", "Previous tag", step_tag(names, -1))
    bind({ mod, "ctrl" }, key.Tab, "Tag", "Take window to next tag", step_tag(names, 1, true))
    bind({ mod, "ctrl", "shift" }, key.Tab, "Tag", "Take window to previous tag", step_tag(names, -1, true))

    -- Monitors
    for _, d in ipairs({ { key.comma, "left" }, { key.period, "right" } }) do
        bind({ mod }, d[1], "Monitor", "Focus monitor " .. d[2], function()
            local out = Output.get_focused()
            local o = out and out:in_direction(d[2])[1]
            if o then o:focus() end
        end)
        bind({ mod, "shift" }, d[1], "Monitor", "Move window to monitor " .. d[2], on_focused(function(w)
            local out = Output.get_focused()
            local o = out and out:in_direction(d[2])[1]
            if o then w:move_to_output(o); o:focus(); w:set_focused(true) end
        end))
    end
    bind({ mod, "shift" }, "p", "Monitor", "Monitors off / on", function()
        for _, o in ipairs(Output.get_all_enabled()) do o:toggle_powered() end
    end)

    -- Theme
    bind({ mod, "ctrl", "shift" }, key.comma, "Theme", "Previous theme", run("drmis", "prev"))
    bind({ mod, "ctrl", "shift" }, key.period, "Theme", "Next theme", run("drmis", "next"))
    bind({ mod, "ctrl", "shift" }, "m", "Theme", "Toggle light/dark", run("drmis", "mode", "toggle"))

    -- Screenshots (niri: region / screen / window; Mod+ annotate and record)
    bind({}, key.Print, "Screenshot", "Region", sh(shoot('-g "$(slurp)"')))
    bind({ "ctrl" }, key.Print, "Screenshot", "Screen", function()
        local out = Output.get_focused()
        if out then Process.spawn("sh", "-c", shoot("-o " .. out.name)) end
    end)
    bind({ "alt" }, key.Print, "Screenshot", "Window", on_focused(function(w)
        local l, s = w:loc(), w:size()
        if l and s then
            Process.spawn("sh", "-c", shoot(string.format('-g "%d,%d %dx%d"', l.x, l.y, s.width, s.height)))
        end
    end))
    bind({ mod }, key.Print, "Screenshot", "Screenshot + annotate", run("shoot-annotate"))
    bind({ mod, "shift" }, key.Print, "Screenshot", "Toggle screen recording", run("screen-record-toggle"))

    -- Media: same steps as niri, F4-F6 for keyboards without media keys
    local function media(k, ...)
        local argv = { ... }
        Input.keybind({ mods = {}, key = k, allow_when_locked = true, group = "Media",
            on_press = function() Process.spawn(table.unpack(argv)) end })
    end
    local up = { "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "5%+", "-l", "1.0" }
    local down = { "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "5%-" }
    local mute = { "wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle" }
    media(key.XF86AudioRaiseVolume, table.unpack(up))
    media(key.XF86AudioLowerVolume, table.unpack(down))
    media(key.XF86AudioMute, table.unpack(mute))
    media(key.F6, table.unpack(up))
    media(key.F5, table.unpack(down))
    media(key.F4, table.unpack(mute))
    media(key.XF86AudioPlay, "playerctl", "play-pause")
    media(key.XF86AudioNext, "playerctl", "next")
    media(key.XF86AudioPrev, "playerctl", "previous")
    media(key.XF86MonBrightnessUp, "brightnessctl", "-e4", "-n2%", "set", "+5%")
    media(key.XF86MonBrightnessDown, "brightnessctl", "-e4", "-n2%", "set", "5%-")

    -- The SONiX keyboard's spare keys: custom (Tools), browser (HomePage), and Menu
    bind({}, key.XF86Tools, "Media", "Move sqlch to the other host, or bring it here",
        sh('exec "$HOME/nixos/scripts/sqlch-handoff.sh"'))
    bind({ mod }, key.XF86Tools, "Apps", "Control panel", function() if panel then panel.toggle() end end)
    bind({}, key.XF86HomePage, "Apps", "Go to the browser, or open it", to_browser)
    bind({ mod }, key.XF86HomePage, "Apps", "New browser window", function()
        local _, cmd = browser()
        if cmd then Process.spawn("sh", "-c", cmd .. " --new-window") end
    end)
    bind({}, key.Menu, "Screenshot", "Screenshot + annotate", run("shoot-annotate"))
    bind({ mod }, key.Menu, "Screenshot", "Toggle screen recording", run("screen-record-toggle"))

    -- Session and help
    bind({ mod }, key.slash, "Session", "Show keybinds", function()
        if panel then panel.open_on("keys")
        elseif Snowcap then Snowcap.integration.bind_overlay():show() end
    end)
    bind({ mod }, key.grave, "Tablet", "Recall a parked window", function() require("tablet").recall() end)
    bind({ mod, "shift" }, key.grave, "Tablet", "Desk posture on / off", function() require("tablet").toggle_desk() end)
    bind({ mod }, key.Escape, "Session", "Lock", run("lock-screen"))
    bind({ mod, "shift" }, "e", "Session", "Power menu", function()
        if Snowcap then require("session").toggle() else run("lix-logout-toggle")() end
    end)
    if can("reload") then
        bind({ mod, "ctrl", "shift" }, "e", "Session", "Quit Pinnacle (asks first)", function()
            if Snowcap then Snowcap.integration.quit_prompt():show() else Pinnacle.quit() end
        end)
        Input.keybind({ mods = { mod, "shift" }, key = "r", reload_config = true,
            group = "Session", description = "Reload the config" })
    end

    -- Touch gestures run whatever the Swipes page says when they fire (swipes.lua).
    -- A swipe in from the right while Horizon is open belongs to its disc
    local function pulled(gesture) return gesture == "edge_right" and require("horizon").pull() end
    -- Scroll tags move along the strip; dwindle ones park a window or pull one back out
    local function go(by)
        return function(gesture)
            if pulled(gesture) then return end
            local tag = focused_tag()
            if not tag then return end
            local tablet = require("tablet")
            if layouts.kind(tag) ~= "scroll" then
                if by > 0 then tablet.park() else tablet.recall() end
            elseif tablet.on() then tablet.step(by)
            else step_column(requester, tag, by) end
        end
    end
    local actions = {
        launcher = launcher,
        go_left = go(-1),
        go_right = go(1),
        panel = function() if panel then panel.toggle() end end,
        notifications = function(gesture)
            if pulled(gesture) then return end
            if rail then rail.toggle("notification") end
        end,
        prev_tag = step_tag(names, -1),
        next_tag = step_tag(names, 1),
        recall = function() require("tablet").recall() end,
        lock = run("lock-screen"),
        close = on_focused(function(w) w:close() end),
        fullscreen = on_focused(function(w) w:toggle_fullscreen(); w:raise() end),
        mute = run("wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"),
        none = function() end,
    }
    local function fire(gesture)
        return function()
            local f = actions[require("swipes").get(gesture)]
            if not f then return end
            local ok, err = pcall(f, gesture)
            if not ok then print("swipe " .. gesture .. ": " .. tostring(err)) end
        end
    end
    local function touch(opts, label) opts.group, opts.description = "Touch", label; return opts end

    -- Three-finger swipes
    if Input.swipebind then
        for dir, gesture in pairs({ up = "pad_up", down = "pad_down", left = "pad_left", right = "pad_right" }) do
            Input.swipebind({}, 3, dir, fire(gesture), touch({}, "Swipe " .. dir))
        end
    end

    -- Touchpad pinch and hold. A hold fires when the fingers lift after half a second.
    if Input.pinchbind then
        Input.pinchbind({}, 3, "out", fire("pinch_out"), touch({}, "Pinch out"))
        Input.pinchbind({}, 3, "in", fire("pinch_in"), touch({}, "Pinch in"))
    end
    if Input.holdbind then
        Input.holdbind({}, 4, fire("hold"), touch({}, "Four-finger hold"))
    end

    -- Touchscreen swipes in from an edge
    if Input.edgebind then
        for _, from in ipairs({ "top", "bottom", "left", "right" }) do
            Input.edgebind({}, from, fire("edge_" .. from), touch({}, "Swipe in from the " .. from))
        end
    end

    if Input.set_touch_gestures then
        -- Each one takes touches away from the app, so a game drops what is being dragged.
        local on = can("touch_gestures")
        Input.set_touch_gestures({ long_press_right_click = on, two_finger_scroll = on, tap_drag = on })
    end

    -- Mouse
    Input.mousebind({ mod }, "btn_left", function() Window.begin_move("btn_left") end,
        { group = "Mouse", description = "Move window" })
    -- Binds match modifiers exactly, so mod+drag never fires with shift held.
    -- The snap-group grab reads shift when the drag starts and moves the window alone.
    Input.mousebind({ mod, "shift" }, "btn_left", function() Window.begin_move("btn_left") end,
        { group = "Mouse", description = "Move window alone, out of its snap group" })
    Input.mousebind({ mod }, "btn_right", function() Window.begin_resize("btn_right") end,
        { group = "Mouse", description = "Resize window" })
end

return M
