-- A small YAML reader for the files Pinnacle's config keeps (apps.yaml): nested
-- mappings by indent, `key: scalar`, `key: [a, b]`, comments. Nothing else.
-- A mapping comes back as { _keys = { in file order }, key = value }, a list as an
-- array, a scalar as a string.

local M = {}

local function unquote(s)
    local q = s:match('^"(.*)"$') or s:match("^'(.*)'$")
    return q or s
end

local function strip(line)
    -- a # starts a comment unless it is inside quotes
    local out, quote = {}, nil
    for c in line:gmatch(".") do
        if quote then
            if c == quote then quote = nil end
        elseif c == '"' or c == "'" then quote = c
        elseif c == "#" then break end
        out[#out + 1] = c
    end
    return (table.concat(out):gsub("%s+$", ""))
end

local function list(text)
    local items = {}
    for piece in text:gmatch("[^,]+") do
        local item = piece:match("^%s*(.-)%s*$")
        if item ~= "" then items[#items + 1] = unquote(item) end
    end
    return items
end

function M.parse(text)
    local root = { _keys = {} }
    local stack = { { indent = -1, node = root } }
    for raw in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do
        local line = strip(raw)
        local indent, body = line:match("^( *)(.-)$")
        if body ~= "" then
            local key, rest = body:match('^"([^"]+)"%s*:%s*(.*)$')
            if not key then key, rest = body:match("^([^:]+):%s*(.*)$") end
            if not key then error("yaml: not a `key: value` line: " .. raw) end
            key = key:match("^%s*(.-)%s*$")
            while #stack > 1 and stack[#stack].indent >= #indent do stack[#stack] = nil end
            local parent = stack[#stack].node
            local value
            if rest == "" then
                value = { _keys = {} }
                stack[#stack + 1] = { indent = #indent, node = value }
            elseif rest:sub(1, 1) == "[" and rest:sub(-1) == "]" then
                value = list(rest:sub(2, -2))
            else
                value = unquote(rest)
            end
            parent._keys[#parent._keys + 1] = key
            parent[key] = value
        end
    end
    return root
end

return M
