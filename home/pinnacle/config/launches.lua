-- How often Horizon has launched each app, by desktop id, in
-- ~/.local/state/pinnacle/launches.yaml: a flat `id: count`. Horizon reads it
-- each time it opens (search.lua ranks by it, apps.lua orders the tiles) and adds one per launch.

local M = {}

M.PATH = (os.getenv("HOME") or "") .. "/.local/state/pinnacle/launches.yaml"

-- an id YAML would read as something else (a bool, a number, a comment) is quoted
local PLAIN = "^[%a_][%w%._%-]*$"
local RESERVED = { y = true, n = true, yes = true, no = true, on = true, off = true,
    ["true"] = true, ["false"] = true, null = true }

-- Pure: counts as YAML, keys sorted so the file diffs cleanly. An id with a quote
-- or backslash in it is left out; desktop ids never have one.
function M.encode(counts)
    local ids = {}
    for id, n in pairs(counts) do
        if not id:find('["\\\n]') and n > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids)
    local lines = { "# Horizon launches per app, by desktop id" }
    for _, id in ipairs(ids) do
        local key = (id:match(PLAIN) and not RESERVED[id:lower()]) and id or '"' .. id .. '"'
        lines[#lines + 1] = string.format("%s: %d", key, counts[id])
    end
    return table.concat(lines, "\n") .. "\n"
end

-- Pure: counts from the YAML text; comments and anything that isn't `id: number`
-- are ignored.
function M.decode(text)
    local counts = {}
    for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do
        local id, n = line:match('^"([^"\\]+)"%s*:%s*(%d+)%s*$')
        if not id then id, n = line:match("^([%a_][%w%._%-]*)%s*:%s*(%d+)%s*$") end
        if id then counts[id] = tonumber(n) end
    end
    return counts
end

function M.load()
    local f = io.open(M.PATH)
    if not f then return {} end
    local text = f:read("a")
    f:close()
    return M.decode(text)
end

-- Reads the file again, so two sessions never overwrite each other's counts.
function M.bump(id)
    local counts = M.load()
    counts[id] = (counts[id] or 0) + 1
    local dir = M.PATH:match("^(.*)/[^/]+$")
    os.execute("mkdir -p '" .. dir .. "'")
    local tmp = M.PATH .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return counts end
    f:write(M.encode(counts))
    f:close()
    os.rename(tmp, M.PATH)
    return counts
end

return M
