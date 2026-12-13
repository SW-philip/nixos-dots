-- The network and Bluetooth popups: pick among what's already set up. Pure,
-- like rail/view.lua; rail/popover.lua reads the state and runs the clicks
-- (panel/sections.press, so the commands are the control panel's own).
local ui_kit = require("ui")
local modules = require("rail.modules")
local panel_view = require("panel.view")
local sections = require("panel.sections")

local M = {}
M.names = { network = true, bluetooth = true }
local SHOWN, ROW = 8, 31 -- a longer list scrolls; ROW is one list line with its gap

local function note(text, alert) return { kind = "note", text = text, alert = alert } end

local function list(W, C, S, options)
    local rows = panel_view.row(W, C, S, { kind = "choice", stack = true, options = options })
    if #options <= SHOWN then return rows end
    return W.scrollable({
        width = W.length.Fill,
        height = W.length.Fixed(SHOWN * ROW),
        direction = { vertical = { width_pixels = 2, scroller_width_pixels = 2 } },
        child = W.column({ width = W.length.Fill, padding = { top = 0, right = 8, bottom = 0, left = 0 },
            children = { rows } }),
    })
end

-- Paired and trusted only: pairing and forgetting stay in the control panel.
function M.devices(st)
    local trusted, connected, out = {}, {}, {}
    for _, d in ipairs(st.bt_trusted or {}) do trusted[d.mac] = true end
    for _, d in ipairs(st.bt_connected or {}) do connected[d.mac] = true end
    for _, d in ipairs(st.bt_paired or {}) do
        if trusted[d.mac] then out[#out + 1] = { mac = d.mac, name = d.name, on = connected[d.mac] == true } end
    end
    return out
end

function M.tabs(st)
    local tabs = {}
    if st.wifi_radio ~= nil then tabs[#tabs + 1] = { name = "Wi-Fi", id = "wifi" } end
    if st.vpn and #st.vpn > 0 then tabs[#tabs + 1] = { name = "VPN", id = "vpn" } end
    return tabs
end

-- → rows (panel row specs or {list = options}), footer chips {label, msg}
local build = {}
function build.network(st, ui, id)
    local rows, foot = {}, {}
    if id == "wifi" then
        rows[1] = sections.onoff("Wi-Fi", st.wifi_radio, { act = "radio", on = not st.wifi_radio })
        if st.wifi_radio then
            local options = {}
            for i, n in ipairs(st.wifi or {}) do
                local label = sections.bars(n.signal) .. "  " .. n.ssid .. (n.secure and "  󰌾" or "")
                if ui.joining == n.ssid then label = label .. "  · connecting…" end
                options[i] = { label = label, on = n.active, msg = (not n.active) and { act = "wifi", ssid = n.ssid } or nil }
            end
            rows[2] = { list = options }
            foot[1] = { label = ui.rescanning and "Scanning…" or "Rescan", msg = (not ui.rescanning) and { act = "rescan" } or nil }
        end
    elseif id == "vpn" then
        local options = {}
        for _, v in ipairs(st.vpn) do
            if v.disconnect then foot[1] = { label = "Disconnect all", msg = { act = "vpn", row = v.row } }
            else options[#options + 1] = { label = v.label, on = v.on, msg = { act = "vpn", row = v.row } } end
        end
        rows[1] = { list = options }
    else
        rows[1] = note("No Wi-Fi or VPN here")
    end
    return rows, foot
end

function build.bluetooth(st, ui)
    local on = st.bt_powered == true
    local rows = { sections.onoff("Bluetooth", on, { act = "bt_power", on = not on }) }
    if not on then return rows, {} end
    local options = {}
    for i, d in ipairs(M.devices(st)) do
        local label = d.name .. (ui.busy == d.mac and (d.on and "  · disconnecting…" or "  · connecting…") or "")
        options[i] = { label = label, on = d.on, msg = { act = d.on and "bt_disconnect" or "bt_connect", mac = d.mac } }
    end
    rows[2] = #options > 0 and { list = options } or note("No paired, trusted devices")
    return rows, {}
end

-- st: nil until the first read lands. settings: the {action} message for the
-- Settings button.
function M.view(W, C, S, name, st, ui, tab, settings, head, overlay)
    head = head or modules.head(name)
    local tabs = name == "network" and st and M.tabs(st) or {}
    tab = tabs[tab] and tab or 1
    local specs, foot
    if not st then specs, foot = { note("Looking…") }, {}
    elseif st.errors[name] then specs, foot = { note(st.errors[name], true) }, {}
    else specs, foot = build[name](st, ui, tabs[tab] and tabs[tab].id) end
    if ui.failed then specs[#specs + 1] = note(ui.failed, true) end

    local rows = {}
    for i, r in ipairs(specs) do
        if i > 1 then rows[#rows + 1] = ui_kit.spacer(W, 8) end
        rows[#rows + 1] = r.list and list(W, C, S, r.list) or panel_view.row(W, C, S, r)
    end

    local chips = {}
    for _, f in ipairs(foot) do chips[#chips + 1] = ui_kit.chip(W, C, S, f.label, f.msg) end
    chips[#chips + 1] = ui_kit.chip(W, C, S, "Settings", settings)
    local options = {}
    for i, t in ipairs(tabs) do options[i] = { label = t.name, on = i == tab, msg = { tab = i } } end
    return ui_kit.card(W, C, S, { glyph = head.glyph, title = head.title, rows = rows,
        tabs = #tabs > 1 and ui_kit.segmented(W, C, S, options, true) or nil,
        footer = W.row({ spacing = 6, children = chips }),
        over = overlay and function(box) return ui_kit.veil(W, box, overlay, 6) end or nil })
end

return M
