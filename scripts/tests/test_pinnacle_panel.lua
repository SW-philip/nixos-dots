-- Unit tests for the pure parts of the Pinnacle control panel.
-- Run: nix shell nixpkgs#lua5_4 -c lua scripts/tests/test_pinnacle_panel.lua
local here = arg[0]:match("^(.*)/[^/]+$") or "."
package.path = here .. "/../../home/pinnacle/config/?.lua;" .. package.path

local failures = 0
local function test(name, fn)
    local ok, err = pcall(fn)
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
    if not ok then failures = failures + 1 end
end
local function eq(a, b, msg)
    if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

local keys = require("panel.keys")
local function kb(mods, name, group, desc) return { mods = mods, kind = { key = { xkb_name = name } }, group = group, description = desc } end

test("keys.chip: modifier order and key names", function()
    eq(keys.chip(kb({ "shift", "super" }, "h")), "Mod + Shift + H")
    eq(keys.chip(kb({ "super", "ctrl", "shift" }, "comma")), "Mod + Ctrl + Shift + ,")
    eq(keys.chip(kb({ "super" }, "Return")), "Mod + Enter")
    eq(keys.chip(kb({}, "Print")), "Print")
    eq(keys.chip(kb({ "super" }, "XF86HomePage")), "Mod + Browser key")
    eq(keys.chip({ mods = { "super" }, kind = { mouse = { button = "btn_left" } } }), "Mod + Left drag")
    eq(keys.chip({ mods = {}, kind = { swipe = { fingers = 3, direction = "up" } } }), "3 fingers ↑")
    eq(keys.chip({ mods = {}, kind = { edge = { edge = "left" } } }), "From left edge")
    eq(keys.chip({ mods = {}, kind = { pinch = { fingers = 3, direction = "out" } } }), "3 fingers pinch out")
    eq(keys.chip({ mods = {}, kind = { hold = { fingers = 4 } } }), "4 fingers hold")
end)

test("keys.groups: skips undescribed binds, merges same description", function()
    local g = keys.groups({
        kb({ "super" }, "h", "Focus", "Focus left"),
        kb({ "super" }, "Left", "Focus", "Focus left"),
        kb({}, "XF86AudioMute", "Media", ""),
    })
    eq(#g, 1); eq(g[1].name, "Focus"); eq(#g[1].entries, 1)
    eq(g[1].entries[1].chips[1], "Mod + H"); eq(g[1].entries[1].chips[2], "Mod + ←")
end)

test("keys.groups: numbered binds collapse to a range", function()
    local infos = {}
    for i = 1, 9 do infos[#infos + 1] = kb({ "super" }, tostring(i), "Tag", "View tag " .. i) end
    local e = keys.groups(infos)[1].entries
    eq(#e, 1); eq(e[1].desc, "View tag 1–9"); eq(e[1].chips[1], "Mod + 1…9")
end)

test("keys.groups: known groups first, in order", function()
    local g = keys.groups({ kb({ "super" }, "q", "Window", "Close"), kb({ "super" }, "e", "Apps", "Files"),
        kb({ "super" }, "z", "Zebra", "Z") })
    eq(g[1].name, "Apps"); eq(g[2].name, "Window"); eq(g[3].name, "Zebra")
end)

local read = require("panel.read")
local STATUS = table.concat({
    "Audio",
    " ├─ Devices:",
    " │      43. TU116 High Definition Audio Controller [alsa]",
    " │  ",
    " ├─ Sinks:",
    " │      47. TU116 HDMI 1                          [vol: 0.80]",
    " │  *   48. Built-in Audio Digital Stereo (IEC958) [vol: 0.29]",
    " │  ",
    " ├─ Sources:",
    " │      49. Built-in Audio Analog Stereo        [vol: 1.00]",
    " └─ Streams:",
    "",
    "Video",
    " ├─ Sinks:",
    " │      99. Not audio                            [vol: 1.00]",
}, "\n")

test("read.sinks: audio sinks only, default marked", function()
    local s = read.sinks(STATUS)
    eq(#s, 2)
    eq(s[1].id, 47); eq(s[1].name, "TU116 HDMI 1"); eq(s[1].default, false)
    eq(s[2].id, 48); eq(s[2].default, true); eq(s[2].name, "Built-in Audio Digital Stereo (IEC958)")
end)

test("read.volume: level and mute", function()
    local v, m = read.volume("Volume: 0.29\n"); eq(v, 0.29); eq(m, false)
    v, m = read.volume("Volume: 0.50 [MUTED]\n"); eq(v, 0.5); eq(m, true)
    eq(read.volume("garbage"), nil)
end)

test("read.profile: known names only", function()
    eq(read.profile("balanced\n"), "balanced"); eq(read.profile("weird"), nil)
end)

test("read.theme: slug and its mode from drmis list", function()
    local t = read.theme("moss-violet-dark\n", "  emerald-amber   Dark\n  moss-violet-dark   Dark\n  paper   Light\n")
    eq(t.slug, "moss-violet-dark"); eq(t.mode, "dark")
    eq(read.theme("", "").slug, nil)
    -- drmis marks the active theme with a trailing dot.
    eq(read.theme("moss-violet-dark", "  moss-violet-dark         Dark ●\n").mode, "dark")
end)

local sections = require("panel.sections")
local function find(rows, kind, label)
    for _, r in ipairs(rows) do if r.kind == kind and (not label or r.label == label) then return r end end
end

test("sections: sound lists sinks, the default is on and unclickable", function()
    local rows = sections.rows("sound", { sinks = { { id = 47, name = "HDMI", default = false },
        { id = 48, name = "S/PDIF", default = true } }, volume = 0.29, muted = false }, {})
    local c = find(rows, "choice", "Output")
    eq(c.options[2].on, true); eq(c.options[2].msg, nil); eq(c.options[1].msg.id, 47)
    eq(find(rows, "stepper", "Volume").value, "29%")
end)

test("sections: an error replaces the section's controls", function()
    local rows = sections.rows("sound", { errors = { sound = "Couldn't reach wpctl" } }, {})
    eq(#rows, 1); eq(rows[1].kind, "note")
end)

test("sections: display headings name the monitor by side, not connector", function()
    local rows = sections.rows("display", { outputs = {
        { name = "DP-1", side = "left", enabled = true, scale = 1 },
        { name = "HDMI-A-1", enabled = true, scale = 1 },
    } }, {})
    local headings = {}
    for _, r in ipairs(rows) do if r.kind == "heading" then headings[#headings + 1] = r.text end end
    eq(headings[1], "Left monitor · DP-1")
    eq(headings[2], "HDMI-A-1")
end)

test("sections: display never offers switching off the last monitor", function()
    local one = sections.rows("display", { outputs = { { name = "DP-2", enabled = true, scale = 1 } } }, {})
    local c = find(one, "choice", "Enabled")
    eq(c.options[1].label, "Off"); eq(c.options[1].msg, nil)
end)

test("press: commands, scale clamp, input sanitised", function()
    eq(sections.press({ act = "sink", id = 47 }, {}, {}).sh, "wpctl set-default 47")
    eq(sections.press({ act = "sink", id = "47; rm -rf ~" }, {}, {}), nil)
    eq(sections.press({ act = "vol", by = 5 }, {}, {}).sh, "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+ -l 1.0")
    eq(sections.press({ act = "output", name = "DP-3", on = false }, {}, {}).sh, "wlr-randr --output DP-3 --off")
    eq(sections.press({ act = "output", name = "DP-3; reboot", on = false }, {}, {}), nil)
    eq(sections.press({ act = "scale", name = "DP-3", to = 9 }, {}, {}).to, 3)
    eq(sections.press({ act = "profile", name = "balanced" }, {}, {}).sh, "powerprofilesctl set balanced")
    eq(sections.press({ act = "dnd", on = true }, { cairn = "/x/cairn" }, {}).sh, "/x/cairn dnd on")
    eq(sections.press({ act = "dnd" }, {}, {}), nil)
end)

test("press: reboot needs a second click, anything else disarms it", function()
    local ui = {}
    eq(sections.press({ act = "reboot" }, {}, ui), nil); eq(ui.confirm, "reboot")
    eq(sections.press({ act = "reboot" }, {}, ui).sh, "systemctl reboot"); eq(ui.confirm, nil)
    sections.press({ act = "shutdown" }, {}, ui)
    sections.press({ act = "vol", by = 5 }, {}, ui); eq(ui.confirm, nil)
end)

test("sections: armed reboot says so", function()
    local a = find(sections.rows("power", { power = "balanced" }, { confirm = "reboot" }), "actions")
    local reboot
    for _, it in ipairs(a.items) do if it.msg and it.msg.act == "reboot" then reboot = it end end
    eq(reboot.label, "Click again to reboot"); eq(reboot.warn, true)
end)

local theme = require("rail.theme")
local view = require("panel.view")
local W = {
    length = { Fill = { fill = {} }, Shrink = { shrink = {} }, Fixed = function(n) return { fixed = n } end,
        FillPortion = function(n) return { portion = n } end },
    alignment = { START = 1, CENTER = 2, END = 3 },
    font = { family = { Name = function(n) return { name = n } end }, weight = { NORMAL = 4, SEMIBOLD = 6 } },
    text = function(t) return { text = t } end,
    column = function(c) return { column = c } end,
    row = function(r) return { row = r } end,
    container = function(c) return { container = c } end,
    button = function(b) return { button = b } end,
    scrollable = function(sc) return { scrollable = sc } end,
}
local function walk(t, f)
    if type(t) ~= "table" then return end
    f(t)
    for _, v in pairs(t) do walk(v, f) end
end
local function texts(tree)
    local out = {}
    walk(tree, function(n) if n.text and type(n.text) == "table" and n.text.text then out[#out + 1] = n.text.text end end)
    return table.concat(out, "|")
end
local function presses(tree)
    local out = {}
    walk(tree, function(n) if n.button and n.button.on_press then out[#out + 1] = n.button.on_press end end)
    return out
end
local C, S = theme.colors(nil), theme.sizes

test("view: nav has every section, each click names it", function()
    local tree = view.panel(W, C, S, sections.LIST, "sound", {})
    local ids = {}
    for _, p in ipairs(presses(tree)) do if p.section then ids[#ids + 1] = p.section end end
    eq(#ids, #sections.LIST)
end)

test("view: every row kind renders its text and wires its clicks", function()
    local rows = {
        { kind = "heading", text = "DP-3" },
        { kind = "note", text = "nope" },
        { kind = "stepper", label = "Volume", value = "29%", dec = { act = "vol", by = -5 }, inc = { act = "vol", by = 5 } },
        { kind = "cycle", label = "Theme", value = "moss", prev = { act = "theme", dir = "prev" }, next = { act = "theme", dir = "next" } },
        { kind = "choice", label = "Mode", options = { { label = "Dark", on = true }, { label = "Light", msg = { act = "mode", mode = "light" } } } },
        { kind = "actions", items = { { label = "Click again to reboot", warn = true, msg = { act = "reboot" } } } },
        { kind = "keys", desc = "Focus left", chips = { "Mod + H", "Mod + ←" } },
    }
    local tree = view.panel(W, C, S, sections.LIST, "sound", rows)
    local s = texts(tree)
    for _, want in ipairs({ "DP-3", "nope", "29%", "moss", "Dark", "Light", "Click again to reboot", "Focus left", "Mod + ←" }) do
        if not s:find(want, 1, true) then error("missing " .. want) end
    end
    local acts = {}
    for _, p in ipairs(presses(tree)) do if p.act then acts[#acts + 1] = p.act end end
    eq(#acts, 6) -- vol x2, theme x2, mode, reboot; the lit "Dark" isn't clickable
end)

test("view: unknown row kinds are skipped", function()
    view.panel(W, C, S, sections.LIST, "sound", { { kind = "bogus" } })
end)

test("press: notification toggles send the target state, never toggle", function()
    eq(sections.press({ act = "dnd", on = true }, { cairn = "/x/cairn" }, {}).sh, "/x/cairn dnd on")
    eq(sections.press({ act = "quiet", on = false }, { cairn = "/x/cairn" }, {}).sh, "/x/cairn quiet off")
    local rows = sections.rows("notify", { notify = { dnd = false, quiet = true } }, {})
    eq(find(rows, "choice", "Do not disturb").options[2].msg.on, true)
    eq(find(rows, "choice", "Quiet").options[1].msg.on, false)
end)

test("sections: a failed click shows above that section's controls", function()
    local rows = sections.rows("power", { power = "balanced" }, { failed = { section = "power", text = "That didn't work (exit 1)" } })
    eq(rows[1].kind, "note"); eq(rows[1].text, "That didn't work (exit 1)")
    eq(sections.rows("sound", { sinks = {} }, { failed = { section = "power", text = "x" } })[1].kind, "heading")
    local ui = { failed = { section = "power", text = "x" } }
    sections.press({ act = "lock" }, {}, ui); eq(ui.failed, nil)
end)

test("press: mute sends the target state", function()
    eq(sections.press({ act = "mute", on = true }, {}, {}).sh, "wpctl set-mute @DEFAULT_AUDIO_SINK@ 1")
    eq(sections.press({ act = "mute", on = false }, {}, {}).sh, "wpctl set-mute @DEFAULT_AUDIO_SINK@ 0")
    eq(sections.press({ act = "mute" }, {}, {}), nil)
    local rows = sections.rows("sound", { sinks = {}, volume = 0.4, muted = true }, {})
    eq(find(rows, "choice", "Mute").options[1].msg.on, false)
    eq(find(rows, "stepper", "Volume").meter_dim, true)
end)

test("view: headings become card titles, the meter splits by level", function()
    local rows = sections.rows("sound", { sinks = { { id = 1, name = "S/PDIF", default = true } }, volume = 0.3, muted = false }, {})
    local tree = view.panel(W, C, S, sections.LIST, "sound", rows)
    local s = texts(tree)
    for _, want in ipairs({ "OUTPUT DEVICE", "PLAYBACK", "S/PDIF", "30%", "Sound", "SYSTEM" }) do
        if not s:find(want, 1, true) then error("missing " .. want) end
    end
    local portions = {}
    walk(tree, function(n) if n.portion then portions[#portions + 1] = n.portion end end)
    table.sort(portions); eq(portions[1], 30); eq(portions[2], 70)
end)

test("view: a failed click is an alert line above the cards", function()
    local rows = sections.rows("power", { power = "balanced" }, { failed = { section = "power", text = "boom" } })
    eq(rows[1].alert, true)
    local s = texts(view.panel(W, C, S, sections.LIST, "power", rows))
    if not s:find("boom", 1, true) then error("missing failure line") end
end)

local read2 = require("panel.read")
local sec2 = require("panel.sections")

test("read.nmcli_fields: escaped colons and backslashes", function()
    local f = read2.nmcli_fields([[yes:Cafe\:Guest:72:WPA2]])
    eq(f[1], "yes"); eq(f[2], "Cafe:Guest"); eq(f[3], "72"); eq(f[4], "WPA2")
    eq(read2.nmcli_fields([[no:a\\b::]])[2], [[a\b]])
end)

test("read.wifi: one per SSID, joined first, hidden dropped", function()
    local l = read2.wifi("no:Home:40:WPA2\nno:Cafe:90:\nyes:Home:60:WPA2\nno::80:WPA2\n")
    eq(#l, 2); eq(l[1].ssid, "Home"); eq(l[1].active, true); eq(l[1].signal, 60)
    eq(l[2].ssid, "Cafe"); eq(l[2].secure, false)
end)

test("read.vpn: labels, on, disconnect", function()
    local v = read2.vpn("    Brisbane, AU\n󰖂  Canada  [on]\n󰖪  Disconnect\n")
    eq(#v, 3); eq(v[1].label, "Brisbane, AU"); eq(v[1].on, false)
    eq(v[2].label, "Canada"); eq(v[2].on, true); eq(v[3].disconnect, true)
end)

test("read: bluetooth, ports, tunnels, batteries, brightness", function()
    local d = read2.bt_devices("Device AA:BB:CC:DD:EE:FF JBL Go 4\nDevice 11:22:33:44:55:66\njunk\n")
    eq(#d, 2); eq(d[1].name, "JBL Go 4"); eq(d[2].name, "11:22:33:44:55:66")
    eq(read2.bt_powered("Controller X\n\tPowered: yes\n"), true)
    eq(read2.bt_powered("No default controller available\n"), nil)
    local p = read2.ports("3080   tcp  adguardhome            0.0.0.0\n53     udp  -                      [::]\n")
    eq(#p, 2); eq(p[1].port, 3080); eq(p[2].proc, "-")
    local t = read2.tunnels("pi-3080\nmy-host-8096\n")
    eq(t[2].host, "my-host"); eq(t[2].port, 8096)
    eq(read2.batteries("47 Discharging\n")[1].pct, 47)
    eq(read2.brightness("intel_backlight,backlight,512,43%,1200"), 43)
end)

test("sections.list: tunnels only with the cap", function()
    local function has(l) for _, s in ipairs(l) do if s.id == "tunnels" then return true end end return false end
    eq(has(sec2.list({})), false); eq(has(sec2.list({ tunnels = true })), true)
end)

test("sections.q: quotes a shell word", function()
    eq(sec2.q("it's"), [['it'\''s']])
end)

test("press: wifi ssid is quoted, bt mac validated, forget needs two clicks", function()
    local ui = {}
    local a = sec2.press({ act = "wifi", ssid = "x'; rm -rf ~" }, {}, ui)
    if not a.sh:find([['x'\''; rm -rf ~']], 1, true) then error("ssid not quoted: " .. a.sh) end
    eq(ui.joining, "x'; rm -rf ~")
    eq(sec2.press({ act = "bt_connect", mac = "AA:BB:CC:DD:EE:FF; reboot" }, {}, {}), nil)
    ui = {}
    eq(sec2.press({ act = "bt_forget", mac = "AA:BB:CC:DD:EE:FF" }, {}, ui).redraw, true)
    eq(sec2.press({ act = "bt_forget", mac = "AA:BB:CC:DD:EE:FF" }, {}, ui).sh, "bluetoothctl remove AA:BB:CC:DD:EE:FF")
end)

test("wifi forget: one row per SSID, two clicks, only a saved one", function()
    local st = { wifi_radio = false,
        wifi_saved = read2.wifi_saved("aa-1:Cafe: Guest\nbb-2:Home\ncc-3:Home\n") }
    eq(#st.wifi_saved, 2); eq(st.wifi_saved[1].ssid, "Cafe: Guest")
    local ui = {}
    eq(sec2.press({ act = "wifi_forget", ssid = "evil" }, st, ui), nil)
    eq(sec2.press({ act = "wifi_forget", ssid = "Home" }, st, ui).redraw, true)
    eq(sec2.press({ act = "wifi_forget", ssid = "Home" }, st, ui).sh, "nmcli con delete uuid bb-2 uuid cc-3")
end)

test("press: vpn only picks a listed row", function()
    local st = { vpn_script = "/v.sh", vpn = read2.vpn("    Canada\n") }
    eq(sec2.press({ act = "vpn", row = "evil" }, st, {}), nil)
    eq(sec2.press({ act = "vpn", row = "    Canada" }, st, {}).sh, "bash '/v.sh' --pick '    Canada'")
end)

test("tunnels: form defaults, cycles and opens", function()
    local st = { hosts = { "pi", "desktop" }, named = { { name = "adguard-ui", port = 3080 }, { name = "jellyfin", port = 8096 } } }
    local ui = {}
    local f = sec2.tunnel_form(st, ui)
    eq(f.host, "pi"); eq(f.svc, "adguard-ui"); eq(f.port, 3080)
    sec2.press({ act = "t_svc", dir = 1 }, st, ui); eq(ui.tunnel.port, 8096)
    sec2.press({ act = "t_host", dir = -1 }, st, ui); eq(ui.tunnel.host, "desktop")
    sec2.press({ act = "t_port", by = 1 }, st, ui); eq(ui.tunnel.port, 8097)
    local a = sec2.press({ act = "tunnel_open" }, st, ui)
    eq(a.sh, "ssh-tunnel open 'desktop' 8097"); eq(a.close, true)
    eq(sec2.press({ act = "tunnel_close", name = "pi-3080; x" }, st, ui), nil)
end)

test("sections: every new section builds rows", function()
    local st = { wifi_radio = true, wifi = read2.wifi("yes:Home:60:WPA2\n"), vpn = read2.vpn("󰖪  Disconnect\n"),
        bt_powered = true, bt_paired = read2.bt_devices("Device AA:BB:CC:DD:EE:FF Pad\n"), bt_connected = {},
        hosts = { "pi" }, named = {}, tunnels = read2.tunnels("pi-3080\n"), ports = {},
        batteries = { { pct = 10, status = "Discharging" } }, power = "balanced", awake = false, idle = true }
    for _, id in ipairs({ "network", "bluetooth", "tunnels", "power" }) do
        local rows = sec2.rows(id, st, {})
        if #rows < 2 then error(id .. " built " .. #rows .. " rows") end
    end
    eq(sec2.rows("power", st, {})[2].alert, true)
end)

test("view: new sections draw (level, stacked lists, tunnel form)", function()
    local st = { wifi_radio = true, wifi = read2.wifi("yes:Home:60:WPA2\nno:Cafe:30:\n"), vpn = read2.vpn("    Canada\n󰖪  Disconnect\n"),
        bt_powered = true, bt_paired = read2.bt_devices("Device AA:BB:CC:DD:EE:FF Pad\n"), bt_connected = {},
        hosts = { "pi" }, named = { { name = "adguard-ui", port = 3080 } }, tunnels = {},
        ports = read2.ports("3080   tcp  adguardhome   0.0.0.0\n"),
        batteries = { { pct = 47, status = "Discharging" } }, power = "balanced" }
    local want = { network = "Cafe", bluetooth = "Pad", tunnels = "adguard-ui", power = "47%" }
    for id, needle in pairs(want) do
        local s = texts(view.panel(W, C, S, sec2.list({ tunnels = true }), id, sec2.rows(id, st, {})))
        if not s:find(needle, 1, true) then error(id .. ": missing " .. needle) end
    end
end)

test("view: theme, windows and bar pages draw their cards", function()
    local st = { theme = { slug = "a", mode = "dark" }, wall = { wanted = "sun", mode = "theme", reason = "No weather location chosen" },
        look = require("look").clean(nil), icons = { { name = "weather", on = false }, { name = "power", on = true } },
        swatches = read2.swatches("a Dark #000000 #111111 #222222 #333333 #444444 #555555 ●\n") }
    local pages = {
        theme = { "a", "No weather location chosen" },
        windows = { "Flipped", "Gaps" },
        bar = { "Weather", "Power", "Compact", "Clock face", "Binary", "24-hour" },
    }
    for id, needles in pairs(pages) do
        local s = texts(view.panel(W, C, S, sec2.list({}), id, sec2.rows(id, st, {})))
        for _, needle in ipairs(needles) do
            if not s:find(needle, 1, true) then error(id .. ": missing " .. needle) end
        end
    end
end)

test("view: the theme dropdown lists palettes only while open", function()
    local st = { theme = { slug = "a", mode = "dark" }, wall = {},
        swatches = read2.swatches("a Dark #000000 #111111 #222222 #333333 #444444 #555555 ●\n"
            .. "other Dark #000000 #111111 #222222 #333333 #444444 #555555\n") }
    local function page(ui) return texts(view.panel(W, C, S, sec2.list({}), "theme", sec2.rows("theme", st, ui))) end
    eq(page({}):find("other", 1, true), nil)
    if not page({ drop = "palettes" }):find("other", 1, true) then error("open list is missing a theme") end
end)

local picker = require("rail.picker")
local rail_sizes = require("rail.theme").sizes
local function popup(name, st, ui, tab)
    return texts(picker.view(W, C, rail_sizes, name, st, ui or {}, tab, { action = 1 }))
end

test("picker: bluetooth lists only paired and trusted devices", function()
    local a, b, c = { mac = "AA", name = "Pad" }, { mac = "BB", name = "Stranger" }, { mac = "CC", name = "Unpaired" }
    local st = { errors = {}, bt_powered = true, bt_paired = { a, b }, bt_trusted = { a, c }, bt_connected = { a } }
    local list = picker.devices(st)
    assert(#list == 1 and list[1].mac == "AA" and list[1].on, "paired and trusted only")
    local s = popup("bluetooth", st)
    assert(s:find("Pad", 1, true) and not s:find("Stranger", 1, true) and not s:find("Unpaired", 1, true))
    assert(not s:find("Scan", 1, true) and not s:find("Forget", 1, true))
end)

test("picker: network splits Wi-Fi and VPN into tabs", function()
    local st = { errors = {}, wifi_radio = true, wifi = { { ssid = "home", signal = 80, active = true } },
        vpn = { { label = "Sweden", row = "r1", on = false }, { label = "Disconnect", row = "r2", disconnect = true } } }
    local wifi, vpn = popup("network", st, {}, 1), popup("network", st, {}, 2)
    assert(wifi:find("home", 1, true) and wifi:find("Rescan", 1, true) and not wifi:find("Sweden", 1, true))
    assert(vpn:find("Sweden", 1, true) and vpn:find("Disconnect all", 1, true) and not vpn:find("home", 1, true))
end)

test("picker: before the first read, and after a failure", function()
    assert(popup("network", nil):find("Looking", 1, true))
    assert(popup("bluetooth", { errors = { bluetooth = "No adapter" } }):find("No adapter", 1, true))
    assert(popup("network", { errors = {} }, { failed = "exit 1" }):find("exit 1", 1, true))
end)

local attach = require("attach")

test("attach: only over vespr in tablet mode, and not after Leave", function()
    local app = "io.github.sw_philip.vespr"
    eq(attach.wants(true, app, 7, nil), true)
    eq(attach.wants(false, app, 7, nil), false)
    eq(attach.wants(nil, app, 7, nil), false)
    eq(attach.wants(true, "floorp", 7, nil), false)
    eq(attach.wants(true, app, 7, 7), false)
    eq(attach.wants(true, app, 8, 7), true, "a new window asks again")
end)

test("desk posture: a switch in Display, only while the cover is off", function()
    local function has(posture)
        for _, r in ipairs(sections.rows("display", { errors = {}, outputs = {}, posture = posture }, {})) do
            if r.label == "At a desk" then return true end
        end
        return false
    end
    eq(has({ choice = true, desk = false }), true)
    eq(has({ choice = false, desk = false }), false)
    eq(has(nil), false)
    eq(sections.press({ act = "desk", on = true }, {}, {}).desk, true)
    eq(sections.press({ act = "desk" }, {}, {}), nil)
end)

test("attach: says what to do, and fades every colour", function()
    local said = texts(attach.view(W, C, rail_sizes, 1))
    assert(said:find("Attach keyboard to continue", 1, true) and said:find("Leave", 1, true)
        and said:find("Use at a desk", 1, true))
    local half = attach.faded({ a = { red = 1, green = 1, blue = 1, alpha = 0.5 }, n = 3 }, 0.5)
    eq(half.a.alpha, 0.25); eq(half.n, 3)
end)

local session = require("session")

test("session: lock and suspend run at once, the rest ask twice", function()
    local state = {}
    assert(session.press("lock", state) and session.press("suspend", state))
    assert(session.press("reboot", state) == nil and state.armed == "reboot")
    assert(session.press("shutdown", state) == nil and state.armed == "shutdown", "another tile re-arms")
    assert(session.press("shutdown", state) == "systemctl poweroff" and state.armed == nil)
    assert(session.press("logout", state) == nil)
    assert(session.press("lock", state) and state.armed == nil, "an instant tile disarms")
end)

test("session: five tiles, and the hint names the armed one", function()
    local idle = texts(session.view(W, C, rail_sizes, nil))
    for _, t in ipairs(session.TILES) do assert(idle:find(t.label, 1, true), t.label) end
    assert(idle:find("Esc to close", 1, true))
    assert(texts(session.view(W, C, rail_sizes, "reboot")):find("Press Reboot again", 1, true))
end)

test("frame: every popout starts with the same icon and title row", function()
    local cairn = require("rail.cairn")
    local rail = require("rail.view")
    local modules = require("rail.modules")
    local function head(card)
        local row = card.container.child.container.child.column.children[1].row.children
        return row[2].text.text, row[1].text.style.font.family.name, row[2].text.style.pixels
    end
    local cards = {
        Network = picker.view(W, C, rail_sizes, "network", nil, {}, nil, { action = 1 }),
        Bluetooth = picker.view(W, C, rail_sizes, "bluetooth", nil, {}, nil, { action = 1 }),
        Session = session.view(W, C, rail_sizes, nil),
        Notifications = cairn.center(W, C, rail_sizes, { items = {} }, { expanded = {}, max_height = 400 }, 0),
        Volume = rail.popover(W, C, rail_sizes, {}, {}, modules.head("volume")),
        Fleet = rail.panel(W, C, rail_sizes, { tabs = { { name = "Fleet", blocks = {} } } }, 1, {}, nil, nil,
            modules.head("fleet")),
    }
    for title, card in pairs(cards) do
        local got, family, px = head(card)
        eq(got, title); eq(family, "JetBrainsMono Nerd Font", title); eq(px, 15, title)
    end
end)

test("swipes section is listed after keys", function()
    local list = sections.list({})
    eq(list[#list].id, "swipes")
end)

test("swipes rows: headings, then a cycle per gesture showing its action", function()
    local rows = sections.rows("swipes", { swipes = require("swipes").clean({ pad_up = "mute" }), errors = {} }, {})
    local cycles, headings = {}, {}
    for _, r in ipairs(rows) do
        if r.kind == "cycle" then cycles[#cycles + 1] = r elseif r.kind == "heading" then headings[#headings + 1] = r.text end
    end
    eq(#cycles, 11)
    eq(#headings, 3)
    eq(headings[1], "Touchpad · three fingers")
    eq(cycles[1].label, "Swipe up")
    eq(cycles[1].value, "Mute")
    eq(cycles[1].next.act, "swipe"); eq(cycles[1].next.gesture, "pad_up"); eq(cycles[1].next.dir, 1)
    eq(cycles[1].prev.dir, -1)
end)

test("swipes press: steps the action, wrapping, and rejects junk", function()
    local st = { swipes = require("swipes").clean({ pad_up = "none" }) }
    local act = sections.press({ act = "swipe", gesture = "pad_up", dir = 1 }, st, {})
    eq(act.swipe.gesture, "pad_up"); eq(act.swipe.action, "launcher")
    eq(sections.press({ act = "swipe", gesture = "bogus", dir = 1 }, st, {}), nil)
    eq(sections.press({ act = "swipe", gesture = "pad_up", dir = 7 }, st, {}), nil)
end)

test("clock: face and format write what the bar reads; unknown faces don't", function()
    local press = require("panel.sections").press
    assert(press({ act = "face", value = "rings" }, {}, {}).sh:find("echo rings > ", 1, true))
    eq(press({ act = "face", value = "x; reboot" }, {}, {}), nil)
    assert(press({ act = "h24", on = true }, {}, {}).sh:find("echo 1 > ", 1, true))
end)

test("idle times: the next offered one, from any current value, wrapping", function()
    local press = require("panel.sections").press
    local function to(now, dir)
        return press({ act = "idle_time", key = "dim", dir = dir }, { times = { dim = now } }, {}).sh
    end
    eq(to(240, 1), "desktop-prefs set dim 480")
    eq(to(200, -1), "desktop-prefs set dim 120")
    eq(to(900, 1), "desktop-prefs set dim 60")
    eq(to(60, -1), "desktop-prefs set dim 900")
    eq(press({ act = "idle_time", key = "lock", dir = 1 }, { times = { dim = 60 } }, {}), nil)
end)

test("apps: default app steps through the offered ones; clipboard asks twice", function()
    local sec = require("panel.sections")
    local st = { defaults = { web = { { id = "a.desktop", name = "A", on = true }, { id = "b.desktop", name = "B" } } } }
    eq(sec.press({ act = "default_app", kind = "web", dir = 1 }, st, {}).sh, "settings-data set-app 'web' 'b.desktop'")
    eq(sec.press({ act = "default_app", kind = "pdf", dir = 1 }, st, {}), nil)
    local ui = {}
    eq(sec.press({ act = "forget_clip" }, st, ui).redraw, true)
    eq(sec.press({ act = "forget_clip" }, st, ui).sh, "cliphist wipe && wl-copy --clear")
end)

test("view: the new pages draw, and every section's heading fits the sidebar", function()
    local sec = require("panel.sections")
    local st = { muted_apps = { "Spam" }, seen_apps = { "Mail", "Spam" }, health = { { "On for", "2 days" } },
        times = { dim = 240 }, defaults = {}, notify = {} }
    for id, needle in pairs({ notify = "Mail", power = "4 minutes", health = "2 days", apps = "DEFAULT APPS", keys = "Welcome" }) do
        local s = texts(view.panel(W, C, S, sec.LIST, id, sec.rows(id, st, {})))
        for _, want in ipairs({ needle, "CONNECT", "APPEARANCE", "SYSTEM" }) do
            if not s:find(want, 1, true) then error(id .. ": missing " .. want) end
        end
    end
end)

os.exit(failures == 0 and 0 or 1)
