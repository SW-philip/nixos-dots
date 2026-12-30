-- Network and Bluetooth reads, shared by the control panel and the rail's
-- picker popups. Yields: call from a loop coroutine.
local spawn = require("rail.spawn")
local read = require("panel.read")
local sections = require("panel.sections")

local M = {}
local VPN = (os.getenv("HOME") or "") .. "/.config/waybar/scripts/vpn-toggle.sh"

function M.exists(path)
    local f = io.open(path)
    if f then f:close() end
    return f ~= nil
end

-- stdout of `sh -c cmd`, or nil when it printed nothing
function M.capture(cmd)
    local pid, out = spawn.spawn(cmd)
    if not pid then return nil end
    local ok, s = pcall(out.read, out, "*a")
    pcall(out.close, out)
    spawn.reap(pid)
    if ok and s and s ~= "" then return s end
    return nil
end

function M.network(st)
    local devs = M.capture("nmcli -t -f TYPE dev 2>/dev/null")
    if devs and devs:find("wifi", 1, true) then
        st.wifi_radio = M.capture("nmcli radio wifi 2>/dev/null") == "enabled\n"
        st.wifi = st.wifi_radio and read.wifi(M.capture("nmcli -t -f ACTIVE,SSID,SIGNAL,SECURITY dev wifi list --rescan no 2>/dev/null")) or {}
    end
    if M.exists(VPN) then
        st.vpn_script = VPN
        st.vpn = read.vpn(M.capture("bash " .. sections.q(VPN) .. " --rows 2>/dev/null"))
    end
    if not devs and not st.vpn then st.errors.network = "Couldn't reach NetworkManager" end
end

-- Only the control panel forgets, so the popup doesn't pay for this.
function M.wifi_saved(st)
    if st.wifi_radio == nil or not require("account").can("terminal") then return end
    st.wifi_saved = read.wifi_saved(M.capture("nmcli -t -f UUID,TYPE connection show 2>/dev/null | "
        .. "while IFS=: read -r u t; do [ \"$t\" = 802-11-wireless ] && "
        .. "printf '%s:%s\\n' \"$u\" \"$(nmcli --escape no -g 802-11-wireless.ssid connection show uuid \"$u\")\"; done"))
end

-- ui.scanned: the panel has run a scan, so also list what it found
function M.bluetooth(st, ui)
    local powered = read.bt_powered(M.capture("bluetoothctl show 2>/dev/null"))
    if powered == nil then st.errors.bluetooth = "No Bluetooth adapter found"; return end
    st.bt_powered = powered
    if not powered then return end
    st.bt_paired = read.bt_devices(M.capture("bluetoothctl devices Paired 2>/dev/null"))
    st.bt_trusted = read.bt_devices(M.capture("bluetoothctl devices Trusted 2>/dev/null"))
    st.bt_connected = read.bt_devices(M.capture("bluetoothctl devices Connected 2>/dev/null"))
    if ui.scanned then st.bt_all = read.bt_devices(M.capture("bluetoothctl devices 2>/dev/null")) end
end

return M
