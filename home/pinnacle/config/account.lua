-- What this account may do, from ~/.local/share/pinnacle/account.lua (written by
-- home/pinnacle/default.nix from pinnacle.account). No file, or a capability it
-- doesn't name: allowed. A kid account turns things off here.
local M = {}

local ok, data = pcall(dofile, (os.getenv("HOME") or "") .. "/.local/share/pinnacle/account.lua")
M.data = ok and type(data) == "table" and data or {}

function M.can(cap) return M.data[cap] ~= false end

-- Whether Horizon may list and launch this desktop id: any, unless the account names its apps.
function M.allows(id)
    local list = M.data.apps
    if type(list) ~= "table" then return true end
    for _, a in ipairs(list) do if a == id then return true end end
    return false
end

return M
