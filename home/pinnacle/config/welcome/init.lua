-- The horizn welcome card, as its own `pinnacle client` process (`horizn-welcome`,
-- home/horizn-welcome.nix): choosing a theme reloads Pinnacle's config, which
-- would take a card drawn from inside the config down with it.
local config_dir = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/pinnacle"
package.path = config_dir .. "/?.lua;" .. config_dir .. "/?/init.lua;" .. package.path

local Snowcap = require("pinnacle.snowcap")
if not Snowcap then
    io.stderr:write("horizn-welcome: Snowcap isn't available\n")
    os.exit(1)
end
require("snowcap_compat")

local Layer = require("snowcap.layer")
local W = require("snowcap.widget")
local Window = require("pinnacle.window")
local Tag = require("pinnacle.tag")
local Output = require("pinnacle.output")
local Process = require("pinnacle.process")
local cqueues = require("cqueues")
local theme = require("rail.theme")
local view = require("welcome.view")

local signal = require("posix.signal")
local unistd = require("posix.unistd")

local ESCAPE = 0xff1b
local TICK = 0.9
local HOME = os.getenv("HOME") or ""
local CLOCK = (os.getenv("XDG_CACHE_HOME") or HOME .. "/.cache") .. "/quantum_clock"
local STATE = os.getenv("XDG_STATE_HOME") or HOME .. "/.local/state"

-- home/pinnacle/config/init.lua looks for this after a reload
local OPEN = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/horizn-welcome"

local themes = {}
for slug in (os.getenv("SETTINGS_THEMES") or ""):gmatch("%S+") do themes[#themes + 1] = slug end

local st = { page = "welcome", index = 0, name = os.getenv("HORIZN_NAME") }
local sizes = setmetatable({ popover_width = 440 }, { __index = theme.sizes })
local colors, handle, focused, busy
local loop, place, capture -- set in setup: they hold the loop Pinnacle makes there
local drawn = 0 -- the layer wanted now; an older one that arrives late is closed

local function read_file(path)
    local f = io.open(path)
    if not f then return "" end
    local s = f:read("a") or ""
    f:close()
    return (s:gsub("%s+$", ""))
end

local function write_file(path, s)
    local f = io.open(path, "w")
    if not f then return print("welcome: can't write " .. path) end
    f:write(s, "\n")
    f:close()
end

local function paint()
    local palette = theme.load_palette()
    colors = theme.colors(palette)
    local r, g, b = tostring(palette and palette.NIGHT):match("^#(%x%x)(%x%x)(%x%x)$")
    local light = r and 0.2126 * tonumber(r, 16) + 0.7152 * tonumber(g, 16) + 0.0722 * tonumber(b, 16) > 128
    local logo = os.getenv(light and "HORIZN_LOGO_LIGHT" or "HORIZN_LOGO_DARK")
    st.logo = require("ui").image_ok(logo) and logo or nil
end

local function redraw()
    if handle then pcall(handle.send_message, handle, { redraw = true }) end
end

local function close_layer()
    drawn = drawn + 1
    if handle then pcall(handle.close, handle) end
    handle = nil
end

local function quit()
    close_layer()
    os.remove(OPEN)
    os.execute("mkdir -p '" .. STATE .. "/horizn' && touch '" .. STATE .. "/horizn/welcomed'")
    os.exit(0)
end

local show, act

local function program()
    local p = {}
    function p:update(msg)
        if type(msg) ~= "table" or msg.redraw then return end
        local ok, err = pcall(act, msg)
        if not ok then print("welcome: " .. tostring(err)) end
    end
    function p:view()
        local ok, def = pcall(view.card, W, colors, sizes, st)
        if ok then return def end
        print("welcome view: " .. tostring(def))
        return W.text({ text = "" })
    end
    return p
end

-- A layer's anchor and keyboard mode are fixed when it is made, so each page
-- gets a new one. Lessons sit at the bottom and leave the keyboard alone.
function show()
    close_layer()
    write_file(OPEN, view.save(unistd.getpid(), st.page, st.index))
    local mine = drawn
    local out = Output.get_focused()
    if not out then return print("welcome: no output") end
    local lesson = st.page == "lesson"
    place({
        program = program(),
        output = out.name,
        anchor = lesson and Layer.anchor.BOTTOM or nil,
        exclusive_zone = "respect",
        keyboard_interactivity = lesson and Layer.keyboard_interactivity.NONE
            or Layer.keyboard_interactivity.ON_DEMAND,
        layer = lesson and Layer.zlayer.OVERLAY or Layer.zlayer.TOP,
    }, function(h)
        if mine ~= drawn then
            if h then h:close() end
            return
        end
        if not h then os.exit(1) end
        handle = h
        redraw()
        h:on_key_press(function(_, key)
            if key == ESCAPE then quit() end
        end)
    end)
end

local function read_values()
    st.theme = read_file(STATE .. "/theme")
    local face = read_file(CLOCK .. "/face")
    st.face = face ~= "" and face or "glance"
    st.h24 = read_file(CLOCK .. "/24h") == "1"
end

local function read_network()
    loop:wrap(function()
        local ssid = capture("nmcli -t -f ACTIVE,SSID dev wifi list --rescan no 2>/dev/null | grep '^yes:' | cut -d: -f2-")
        st.network = ssid and ("Connected to " .. ssid:gsub("%s+$", "")) or "Not on Wi-Fi"
        redraw()
    end)
end

local function setup_page()
    st.page = "setup"
    read_values()
    show()
    read_network()
end

local function next_lesson()
    st.index, st.ticked = st.index + 1, false
    if st.index > #view.LESSONS then return setup_page() end
    st.page = "lesson"
    local w = Window.get_focused()
    focused = w and w.id
    show()
end

local function set_theme(by)
    local slug = view.step(themes, st.theme, by)
    if not slug or busy then return end
    busy, st.theme = true, slug
    redraw()
    loop:wrap(function()
        -- drmis ends by reloading Pinnacle, and that replaces this card
        local ok, err = pcall(capture, "drmis set '" .. slug .. "' >/dev/null 2>&1; echo done")
        busy = false
        if not ok then print("welcome theme: " .. tostring(err)) end
    end)
end

-- One card at a time. A second launch leaves the first alone, since killing it
-- would strand its layer on screen. After a reload the layer is already gone
-- (`resume`), so the old process is replaced.
local function take_over()
    local pid, page, index = view.resume(read_file(OPEN))
    local resume = os.getenv("HORIZN_RESUME") == "1"
    local running = pid and read_file("/proc/" .. pid .. "/cmdline"):find("welcome/init.lua", 1, true)
    if running and not resume then os.exit(0) end
    if running then signal.kill(pid, signal.SIGTERM) end
    if resume then
        if not page then os.exit(0) end
        st.page, st.index = page, index
    end
end

function act(msg)
    local a = msg.act
    if a == "close" then
        quit()
    elseif a == "lessons" then
        st.index = 0
        next_lesson()
    elseif a == "setup" then
        setup_page()
    elseif a == "next" then
        next_lesson()
    elseif a == "theme" then
        set_theme(msg.by)
    elseif a == "face" or a == "h24" then
        os.execute("mkdir -p '" .. CLOCK .. "'")
        if a == "face" then
            write_file(CLOCK .. "/face", msg.value)
        else
            write_file(CLOCK .. "/24h", msg.value and "1" or "0")
            Process.spawn({ "systemctl", "--user", "kill", "-s", "USR2", "notif-history.service" })
        end
        read_values()
        redraw()
    elseif a == "wifi" then
        Process.spawn({ "quantum-wifimenu" })
    end
end

local function happened(event, id)
    local lesson = st.page == "lesson" and view.LESSONS[st.index]
    if lesson and not st.ticked and view.done(lesson, event, id, focused) then
        st.ticked = true
        redraw()
        local at = st.index
        loop:wrap(function()
            cqueues.sleep(TICK)
            if st.page == "lesson" and st.index == at then
                local ok, err = pcall(next_lesson)
                if not ok then print("welcome: " .. tostring(err)) end
            end
        end)
    end
    if event == "focused" then focused = id end
end

require("pinnacle").setup(function()
    loop = require("pinnacle.grpc.client").client.loop
    place = require("place")
    capture = require("panel.net").capture
    Window.connect_signal({
        created = function(w) happened("opened", w.id) end,
        destroyed = function(w) happened("closed", w.id) end,
        focused = function(w) happened("focused", w.id) end,
        layout_mode_changed = function(w, mode)
            if mode == "floating" then happened("floated", w.id) end
        end,
    })
    Tag.connect_signal({ active = function(t, active)
        if active then happened("tag", t.id) end
    end })
    take_over()
    paint()
    if st.page == "setup" then
        setup_page()
    else
        local w = Window.get_focused()
        focused = w and w.id
        show()
    end
end)
