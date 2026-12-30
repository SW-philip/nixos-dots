-- Command output → plain values. Pure.
local M = {}

M.PROFILES = { "performance", "balanced", "power-saver" }

local function trim(s) return ((s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- wpctl status: one node list (Sinks or Sources) inside the Audio block; "*" marks the default.
function M.nodes(status, heading)
    local list, audio, sinks = {}, false, false
    for line in ((status or "") .. "\n"):gmatch("(.-)\n") do
        if line:match("^%S") then
            audio, sinks = line:match("^Audio") ~= nil, false
        elseif audio then
            if line:find(heading .. ":", 1, true) then
                sinks = true
            elseif line:find("├─", 1, true) or line:find("└─", 1, true) then
                sinks = false
            elseif sinks then
                local star, id, name = line:match("(%*?)%s*(%d+)%.%s+(.-)%s*%[vol:")
                if id then list[#list + 1] = { id = tonumber(id), name = name, default = star == "*" } end
            end
        end
    end
    return list
end
function M.sinks(status) return M.nodes(status, "Sinks") end
function M.sources(status) return M.nodes(status, "Sources") end

local function lines(s)
    local out = {}
    for line in ((s or "") .. "\n"):gmatch("(.-)\n") do
        if line ~= "" then out[#out + 1] = line end
    end
    return out
end

-- nmcli -t splits on ':' and escapes a literal one (and '\') with '\'.
function M.nmcli_fields(line)
    local fields, cur, i = {}, {}, 1
    while i <= #line do
        local c = line:sub(i, i)
        if c == "\\" and i < #line then
            cur[#cur + 1] = line:sub(i + 1, i + 1); i = i + 2
        else
            if c == ":" then fields[#fields + 1] = table.concat(cur); cur = {}
            else cur[#cur + 1] = c end
            i = i + 1
        end
    end
    fields[#fields + 1] = table.concat(cur)
    return fields
end

-- "<uuid>:<ssid>" per saved Wi-Fi profile. One entry per SSID, holding every
-- profile that names it, so forgetting leaves none behind.
function M.wifi_saved(s)
    local by, list = {}, {}
    for _, line in ipairs(lines(s)) do
        local uuid, ssid = line:match("^([%x%-]+):(.+)$")
        if uuid then
            if not by[ssid] then
                by[ssid] = { ssid = ssid, uuids = {} }; list[#list + 1] = by[ssid]
            end
            table.insert(by[ssid].uuids, uuid)
        end
    end
    table.sort(list, function(a, b) return a.ssid < b.ssid end)
    return list
end

-- `nmcli -t -f ACTIVE,SSID,SIGNAL,SECURITY dev wifi list`: one entry per SSID
-- (the strongest access point), hidden networks dropped; the joined one first,
-- then by signal.
function M.wifi(s)
    local by, list = {}, {}
    for _, line in ipairs(lines(s)) do
        local f = M.nmcli_fields(line)
        local ssid = f[2] or ""
        if ssid ~= "" then
            local net = { ssid = ssid, active = f[1] == "yes", signal = tonumber(f[3]) or 0,
                secure = (f[4] or "") ~= "" and f[4] ~= "--" }
            local had = by[ssid]
            if not had then
                by[ssid] = net; list[#list + 1] = net
            else
                had.active = had.active or net.active
                if net.signal > had.signal then had.signal = net.signal end
            end
        end
    end
    table.sort(list, function(a, b)
        if a.active ~= b.active then return a.active end
        if a.signal ~= b.signal then return a.signal > b.signal end
        return a.ssid < b.ssid
    end)
    return list
end

-- vpn-toggle.sh --rows: "<glyph>  <label>[  [on]]"; Disconnect is an action, not a choice.
function M.vpn(s)
    local list = {}
    for _, line in ipairs(lines(s)) do
        local label = line:gsub("^[^%w]*", ""):gsub("%s+$", "")
        local on = label:find("  [on]", 1, true) ~= nil
        label = label:gsub("%s+%[%a+%]$", "")
        if label ~= "" then
            list[#list + 1] = { row = line, label = label, on = on, disconnect = label == "Disconnect" }
        end
    end
    return list
end

local MAC = "%x%x:%x%x:%x%x:%x%x:%x%x:%x%x"
M.MAC = "^" .. MAC .. "$"

-- `bluetoothctl devices [Paired|Connected]`: "Device <mac> <name>".
function M.bt_devices(s)
    local list = {}
    for _, line in ipairs(lines(s)) do
        local mac, name = line:match("^Device (" .. MAC .. ") ?(.*)$")
        if mac then list[#list + 1] = { mac = mac, name = (name ~= "" and name) or mac } end
    end
    return list
end

-- `bluetoothctl show`: nil with no controller, else whether it's powered.
function M.bt_powered(s)
    if not s or not s:find("Controller", 1, true) then return nil end
    return s:match("Powered:%s*yes") ~= nil
end

-- `ssh-tunnel ports`: "port  proto  process  address" rows.
function M.ports(s)
    local list = {}
    for _, line in ipairs(lines(s)) do
        local port, proto, proc, addr = line:match("^(%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
        if port then list[#list + 1] = { port = tonumber(port), proto = proto, proc = proc, addr = addr } end
    end
    return list
end

-- `ssh-tunnel active`: "<host>-<port>" per tunnel.
function M.tunnels(s)
    local list = {}
    for _, line in ipairs(lines(s)) do
        local host, port = line:match("^(.+)-(%d+)$")
        if host then list[#list + 1] = { name = line, host = host, port = tonumber(port) } end
    end
    return list
end

-- "<capacity> <status>" per battery (/sys/class/power_supply/BAT*).
function M.batteries(s)
    local list = {}
    for _, line in ipairs(lines(s)) do
        local pct, status = line:match("^(%d+)%s+(.+)$")
        if pct then list[#list + 1] = { pct = tonumber(pct), status = status } end
    end
    return list
end

-- `brightnessctl -m`: "device,class,current,47%,max".
function M.brightness(s)
    local pct = (s or ""):match("^[^,]*,[^,]*,[^,]*,(%d+)%%")
    return pct and tonumber(pct) or nil
end

function M.volume(s)
    local v = (s or ""):match("Volume:%s*([%d%.]+)")
    if not v then return nil end
    return tonumber(v), (s:find("[MUTED]", 1, true) ~= nil)
end

function M.profile(s)
    s = trim(s)
    for _, p in ipairs(M.PROFILES) do if p == s then return p end end
    return nil
end

M.SWATCH = { "PIT", "FADE", "SUN", "METEOR", "FLARE", "LIGHT", "MOON", "STAR" }
local SWATCH_MIN = 6 -- a drmis from before MOON and STAR prints only the first six

-- `drmis list --swatch`: "slug Family #PIT #FADE #SUN #METEOR #FLARE #LIGHT [#MOON #STAR] [●]"
function M.swatches(s)
    local list = {}
    for _, line in ipairs(lines(s)) do
        local w = {}
        for word in line:gmatch("%S+") do w[#w + 1] = word end
        local current = w[#w] == "●"
        if current then w[#w] = nil end
        if #w >= 2 + SWATCH_MIN and w[1]:match("^[%w%-]+$") then
            local colors = {}
            for i, k in ipairs(M.SWATCH) do
                local hex = w[2 + i]
                colors[k] = hex and hex:match("^#%x%x%x%x%x%x$") and hex or nil
            end
            list[#list + 1] = { slug = w[1], mode = w[2]:lower(), colors = colors, current = current }
        end
    end
    return list
end

-- current: ~/.local/state/theme; list: `drmis list` (the active line ends in " ●").
function M.theme(current, list)
    local slug = trim(current)
    if slug == "" then return {} end
    for line in ((list or "") .. "\n"):gmatch("(.-)\n") do
        local s, family = line:match("^%s*(%S+)%s+(%a+)")
        if s == slug then return { slug = slug, mode = family:lower() } end
    end
    return { slug = slug }
end

M.lines = lines

return M
